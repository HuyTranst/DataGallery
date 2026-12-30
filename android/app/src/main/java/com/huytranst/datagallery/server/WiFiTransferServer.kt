package com.huytranst.datagallery.server

import android.content.Context
import android.net.wifi.WifiManager
import com.huytranst.datagallery.data.ThumbnailCache
import com.huytranst.datagallery.data.VaultManager
import kotlinx.coroutines.*
import org.json.JSONArray
import org.json.JSONObject
import java.io.*
import java.net.Inet4Address
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder
import java.nio.ByteBuffer
import java.util.Locale

/**
 * HTTP Server chạy trực tiếp trên thiết bị (cổng 8080) giúp máy tính truy cập qua Wi-Fi
 * để xem thumbnail album, tải lên/tải xuống ZIP, di chuyển album và xóa file.
 */
class WiFiTransferServer(
    private val context: Context,
    private val vaultManager: VaultManager,
    private val port: Int = 8080
) {
    private var serverSocket: ServerSocket? = null
    private var acceptJob: Job? = null
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    fun start(): String {
        stop()
        serverSocket = ServerSocket(port)
        acceptJob = scope.launch {
            while (isActive) {
                val client = runCatching { serverSocket?.accept() }.getOrNull() ?: break
                launch { handleClient(client) }
            }
        }
        return "http://${getLocalIpAddress()}:$port"
    }

    fun stop() {
        acceptJob?.cancel()
        acceptJob = null
        runCatching { serverSocket?.close() }
        serverSocket = null
    }

    fun getLocalIpAddress(): String {
        runCatching {
            val ifaces = NetworkInterface.getNetworkInterfaces()
            for (iface in ifaces) {
                for (addr in iface.inetAddresses) {
                    if (!addr.isLoopbackAddress && addr is Inet4Address) {
                        return addr.hostAddress ?: "127.0.0.1"
                    }
                }
            }
        }
        val wm = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
        val ipInt = wm?.connectionInfo?.ipAddress ?: 0
        if (ipInt != 0) {
            return String.format(
                Locale.US,
                "%d.%d.%d.%d",
                ipInt and 0xff,
                ipInt shr 8 and 0xff,
                ipInt shr 16 and 0xff,
                ipInt shr 24 and 0xff
            )
        }
        return "127.0.0.1"
    }

    private suspend fun handleClient(socket: Socket) {
        socket.use { s ->
            val input = BufferedInputStream(s.getInputStream())
            val output = BufferedOutputStream(s.getOutputStream())
            val requestLine = readLine(input) ?: return
            val parts = requestLine.split(" ")
            if (parts.size < 2) return
            val method = parts[0].uppercase()
            val rawTarget = parts[1]
            val path = rawTarget.substringBefore("?")
            val query = rawTarget.substringAfter("?", "")

            val headers = mutableMapOf<String, String>()
            while (true) {
                val line = readLine(input) ?: break
                if (line.isEmpty()) break
                val colon = line.indexOf(':')
                if (colon > 0) {
                    headers[line.substring(0, colon).trim().lowercase()] = line.substring(colon + 1).trim()
                }
            }
            val contentLength = headers["content-length"]?.toIntOrNull() ?: 0

            when {
                method == "GET" && path == "/" -> {
                    val html = buildWebDashboardHtml()
                    sendResponse(output, 200, "text/html; charset=utf-8", html.toByteArray(Charsets.UTF_8))
                }
                method == "GET" && path == "/api/albums" -> {
                    val arr = JSONArray()
                    vaultManager.albums.value.forEach { alb ->
                        arr.put(JSONObject().apply {
                            put("name", alb.name)
                            put("count", alb.itemCount)
                        })
                    }
                    sendResponse(output, 200, "application/json", arr.toString().toByteArray(Charsets.UTF_8))
                }
                method == "GET" && path == "/api/items" -> {
                    val albumParam = queryParam(query, "album")
                    val items = if (albumParam.isNullOrBlank()) {
                        vaultManager.allItems.value
                    } else {
                        vaultManager.allItems.value.filter { it.albumName == albumParam }
                    }
                    val arr = JSONArray()
                    items.forEach { it ->
                        arr.put(JSONObject().apply {
                            put("name", it.name)
                            put("path", it.path)
                            put("type", it.type.name.lowercase())
                            put("album", it.albumName ?: "")
                        })
                    }
                    sendResponse(output, 200, "application/json", arr.toString().toByteArray(Charsets.UTF_8))
                }
                method == "GET" && path == "/api/thumb" -> {
                    val filePath = queryParam(query, "path")
                    val item = vaultManager.allItems.value.firstOrNull { it.path == filePath }
                    if (item != null) {
                        val bmp = ThumbnailCache.getThumbnail(item, 280)
                        if (bmp != null) {
                            val baos = ByteArrayOutputStream()
                            bmp.compress(android.graphics.Bitmap.CompressFormat.JPEG, 80, baos)
                            sendResponse(output, 200, "image/jpeg", baos.toByteArray())
                            return
                        }
                    }
                    sendResponse(output, 404, "text/plain", ByteArray(0))
                }
                method == "GET" && path == "/api/download" -> {
                    val filePath = queryParam(query, "path")
                    val f = filePath?.let { File(it) }
                    if (f != null && f.exists() && f.canonicalPath.startsWith(vaultManager.vaultDirectory.canonicalPath)) {
                        sendFile(output, f)
                    } else {
                        sendResponse(output, 404, "text/plain", "Not found".toByteArray())
                    }
                }
                method == "POST" && path == "/api/upload" -> {
                    val albumName = queryParam(query, "album")
                    val fileName = queryParam(query, "name") ?: "upload_${System.currentTimeMillis()}.jpg"
                    val dir = if (albumName.isNullOrBlank()) vaultManager.vaultDirectory else File(vaultManager.vaultDirectory, albumName)
                    if (!dir.exists()) dir.mkdirs()
                    val dest = vaultManager.uniqueDestinationFile(dir, fileName)
                    val bodyBytes = readFixedBytes(input, contentLength)
                    FileOutputStream(dest).use { it.write(bodyBytes) }
                    vaultManager.reloadData()
                    sendResponse(output, 200, "application/json", """{"ok":true}""".toByteArray())
                }
                method == "POST" && path == "/api/delete" -> {
                    val body = String(readFixedBytes(input, contentLength), Charsets.UTF_8)
                    val obj = JSONObject(body)
                    val paths = obj.optJSONArray("paths") ?: JSONArray()
                    val toDelete = mutableListOf<com.huytranst.datagallery.models.MediaItem>()
                    for (i in 0 until paths.length()) {
                        val p = paths.getString(i)
                        vaultManager.allItems.value.firstOrNull { it.path == p }?.let { toDelete.add(it) }
                    }
                    vaultManager.deleteItems(toDelete)
                    sendResponse(output, 200, "application/json", """{"deleted":${toDelete.size}}""".toByteArray())
                }
                else -> {
                    sendResponse(output, 404, "text/plain", "Not Found".toByteArray())
                }
            }
        }
    }

    private fun queryParam(query: String, key: String): String? {
        if (query.isBlank()) return null
        return query.split("&").mapNotNull {
            val idx = it.indexOf('=')
            if (idx > 0 && it.substring(0, idx) == key) {
                runCatching { URLDecoder.decode(it.substring(idx + 1), "UTF-8") }.getOrNull()
            } else null
        }.firstOrNull()
    }

    private fun readLine(input: InputStream): String? {
        val baos = ByteArrayOutputStream()
        var b = input.read()
        if (b == -1) return null
        while (b != -1) {
            if (b == '\n'.code) break
            if (b != '\r'.code) baos.write(b)
            b = input.read()
        }
        return baos.toString("UTF-8")
    }

    private fun readFixedBytes(input: InputStream, length: Int): ByteArray {
        val out = ByteArray(length)
        var read = 0
        while (read < length) {
            val n = input.read(out, read, length - read)
            if (n <= 0) break
            read += n
        }
        return out
    }

    private fun sendResponse(out: OutputStream, code: Int, contentType: String, body: ByteArray) {
        val header = "HTTP/1.1 $code OK\r\nContent-Type: $contentType\r\nContent-Length: ${body.size}\r\nConnection: close\r\n\r\n"
        out.write(header.toByteArray(Charsets.UTF_8))
        out.write(body)
        out.flush()
    }

    private fun sendFile(out: OutputStream, file: File) {
        val header = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Disposition: attachment; filename=\"${file.name}\"\r\nContent-Length: ${file.length()}\r\nConnection: close\r\n\r\n"
        out.write(header.toByteArray(Charsets.UTF_8))
        FileInputStream(file).use { it.copyTo(out) }
        out.flush()
    }

    private fun buildWebDashboardHtml(): String = """
        <!DOCTYPE html>
        <html lang="vi">
        <head>
          <meta charset="utf-8" />
          <meta name="viewport" content="width=device-width, initial-scale=1" />
          <title>DataGallery Wi-Fi Transfer</title>
          <style>
            body { background:#111; color:#fff; font-family:system-ui,sans-serif; margin:0; padding:20px; }
            h1 { color:#38bdf8; font-size:22px; }
            .bar { display:flex; gap:10px; flex-wrap:wrap; margin-bottom:16px; align-items:center; }
            select, input, button { padding:8px 12px; border-radius:8px; border:1px solid #333; background:#222; color:#fff; }
            button.primary { background:#38bdf8; color:#000; font-weight:bold; cursor:pointer; }
            button.danger { background:#ef4444; color:#fff; cursor:pointer; }
            .grid { display:grid; grid-template-columns:repeat(auto-fill,minmax(140px,1fr)); gap:10px; }
            .card { background:#1b1b1b; border-radius:10px; overflow:hidden; position:relative; padding-bottom:6px; }
            .card img { width:100%; height:130px; object-fit:cover; display:block; }
            .card .meta { padding:6px; font-size:12px; white-space:nowrap; overflow:hidden; text-overflow:ellipsis; }
            .card input[type=checkbox] { position:absolute; top:8px; left:8px; width:18px; height:18px; }
          </style>
        </head>
        <body>
          <h1>DataGallery Wi-Fi Transfer & Quản lý Album</h1>
          <div class="bar">
            <select id="albumSelect" onchange="loadItems()"></select>
            <input type="file" id="fileInput" multiple accept="image/*,video/*" />
            <button class="primary" onclick="uploadFiles()">Tải lên Album</button>
            <button class="danger" onclick="deleteSelected()">Xóa đã chọn</button>
          </div>
          <div class="grid" id="grid"></div>
          <script>
            async function loadAlbums() {
              const res = await fetch('/api/albums');
              const list = await res.json();
              const sel = document.getElementById('albumSelect');
              sel.innerHTML = '<option value="">Tất cả</option>' + list.map(a => `<option value="${'$'}{a.name}">${'$'}{a.name} (${'$'}{a.count})</option>`).join('');
              loadItems();
            }
            async function loadItems() {
              const alb = document.getElementById('albumSelect').value;
              const res = await fetch('/api/items?album=' + encodeURIComponent(alb));
              const items = await res.json();
              document.getElementById('grid').innerHTML = items.map(it => `
                <div class="card">
                  <input type="checkbox" class="sel" value="${'$'}{it.path}" />
                  <a href="/api/download?path=${'$'}{encodeURIComponent(it.path)}">
                    <img src="/api/thumb?path=${'$'}{encodeURIComponent(it.path)}" />
                  </a>
                  <div class="meta">${'$'}{it.name}</div>
                </div>`).join('');
            }
            async function uploadFiles() {
              const alb = document.getElementById('albumSelect').value;
              const files = document.getElementById('fileInput').files;
              for (const f of files) {
                await fetch('/api/upload?album=' + encodeURIComponent(alb) + '&name=' + encodeURIComponent(f.name), {
                  method: 'POST', body: f
                });
              }
              loadItems();
            }
            async function deleteSelected() {
              const paths = [...document.querySelectorAll('.sel:checked')].map(c => c.value);
              if (!paths.length) return;
              await fetch('/api/delete', { method:'POST', body: JSON.stringify({paths}) });
              loadItems();
            }
            loadAlbums();
          </script>
        </body>
        </html>
    """.trimIndent()
}
