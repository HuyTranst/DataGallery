import Foundation
import Network

/// HTTP Server nội bộ chạy qua Wi-Fi local (giống AirDroid) để nhận ảnh/video từ trình duyệt máy tính vào thẳng Album của ứng dụng
final class WiFiTransferServer: ObservableObject {
    @Published var isRunning: Bool = false
    @Published var serverURLString: String = ""
    @Published var receivedLog: [String] = []
    @Published var errorMessage: String?

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.huytranst.datagallery.wifiserver", qos: .userInitiated)
    private var activePort: UInt16 = 8080

    func start(port: UInt16 = 8080) {
        stop()
        errorMessage = nil

        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            errorMessage = "Cổng mạng không hợp lệ."
            return
        }

        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let newListener = try NWListener(using: params, on: nwPort)
            self.activePort = port

            newListener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                DispatchQueue.main.async {
                    switch state {
                    case .ready:
                        let ip = Self.getWiFiIPAddress() ?? "127.0.0.1"
                        self.isRunning = true
                        self.serverURLString = "http://\(ip):\(self.activePort)"
                    case .failed(let err):
                        self.isRunning = false
                        self.errorMessage = "Lỗi khởi động Server: \(err.localizedDescription)"
                    case .cancelled:
                        self.isRunning = false
                    default:
                        break
                    }
                }
            }

            newListener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }

            newListener.start(queue: queue)
            self.listener = newListener
        } catch {
            DispatchQueue.main.async {
                self.isRunning = false
                self.errorMessage = "Không thể mở cổng \(port): \(error.localizedDescription)"
            }
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        DispatchQueue.main.async {
            self.isRunning = false
            self.serverURLString = ""
        }
    }

    // MARK: - Xử lý HTTP Request & Streaming Upload

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveHeaders(on: connection, buffer: Data())
    }

    private func receiveHeaders(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }

            if let error {
                _ = error
                connection.cancel()
                return
            }

            var currentBuffer = buffer
            if let data, !data.isEmpty {
                currentBuffer.append(data)
            }

            let separator = Data("\r\n\r\n".utf8)
            if let range = currentBuffer.range(of: separator) {
                let headerData = currentBuffer[..<range.lowerBound]
                let remainingBody = Data(currentBuffer[range.upperBound...])
                let headerText = String(data: headerData, encoding: .utf8) ?? ""
                self.routeRequest(headerText: headerText, initialBody: remainingBody, connection: connection)
            } else if isComplete || currentBuffer.count > 65536 {
                connection.cancel()
            } else {
                self.receiveHeaders(on: connection, buffer: currentBuffer)
            }
        }
    }

    private func routeRequest(headerText: String, initialBody: Data, connection: NWConnection) {
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendResponse(connection: connection, status: "400 Bad Request", contentType: "text/plain", body: Data("Bad Request".utf8))
            return
        }

        let parts = requestLine.split(separator: " ", maxSplits: 2)
        guard parts.count >= 2 else {
            sendResponse(connection: connection, status: "400 Bad Request", contentType: "text/plain", body: Data("Bad Request".utf8))
            return
        }

        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colonIdx = line.firstIndex(of: ":") {
                let key = line[..<colonIdx].trimmingCharacters(in: .whitespaces).lowercased()
                let val = line[line.index(after: colonIdx)...].trimmingCharacters(in: .whitespaces)
                headers[key] = val
            }
        }

        let urlComponents = URLComponents(string: "http://localhost\(rawTarget)")
        let path = urlComponents?.path ?? "/"
        let contentLength = Int64(headers["content-length"] ?? "0") ?? 0

        if method == "GET" && path == "/" {
            let html = Self.webInterfaceHTML()
            sendResponse(connection: connection, status: "200 OK", contentType: "text/html; charset=utf-8", body: Data(html.utf8))
        } else if method == "GET" && path == "/albums" {
            Task { @MainActor in
                DataManager.shared.reloadData()
                let names = DataManager.shared.albums.map(\.name)
                let json = (try? JSONSerialization.data(withJSONObject: ["albums": names])) ?? Data("{\"albums\":[]}".utf8)
                self.sendResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: json)
            }
        } else if method == "POST" && path == "/albums" {
            readFullSmallBody(connection: connection, accumulated: initialBody, expectedLength: contentLength) { bodyData in
                let obj = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any]
                let albumName = (obj?["name"] as? String) ?? ""
                Task { @MainActor in
                    DataManager.shared.createAlbum(name: albumName)
                    let names = DataManager.shared.albums.map(\.name)
                    let json = (try? JSONSerialization.data(withJSONObject: ["ok": true, "albums": names])) ?? Data("{\"ok\":true}".utf8)
                    self.sendResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: json)
                }
            }
        } else if method == "POST" && path == "/upload" {
            let albumParam = urlComponents?.queryItems?.first(where: { $0.name == "album" })?.value ?? ""
            let encodedName = headers["x-file-name"] ?? "upload_\(Int(Date().timeIntervalSince1970)).jpg"
            let rawFilename = encodedName.removingPercentEncoding ?? encodedName
            handleStreamingUpload(
                connection: connection,
                albumName: albumParam,
                filename: rawFilename,
                contentLength: contentLength,
                initialBody: initialBody
            )
        } else {
            sendResponse(connection: connection, status: "404 Not Found", contentType: "text/plain", body: Data("Not Found".utf8))
        }
    }

    private func readFullSmallBody(
        connection: NWConnection,
        accumulated: Data,
        expectedLength: Int64,
        completion: @escaping (Data) -> Void
    ) {
        if Int64(accumulated.count) >= expectedLength {
            completion(Data(accumulated.prefix(Int(expectedLength))))
            return
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self, error == nil else {
                connection.cancel()
                return
            }
            var nextData = accumulated
            if let data { nextData.append(data) }
            if Int64(nextData.count) >= expectedLength || isComplete {
                completion(Data(nextData.prefix(Int(expectedLength))))
            } else {
                self.readFullSmallBody(connection: connection, accumulated: nextData, expectedLength: expectedLength, completion: completion)
            }
        }
    }

    private func handleStreamingUpload(
        connection: NWConnection,
        albumName: String,
        filename: String,
        contentLength: Int64,
        initialBody: Data
    ) {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dataDir = docs.appendingPathComponent("data", isDirectory: true)
        let targetDir: URL
        if albumName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            targetDir = dataDir
        } else {
            let safeAlbum = sanitizeFilename(albumName)
            targetDir = dataDir.appendingPathComponent(safeAlbum, isDirectory: true)
            try? fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
        }

        let safeFile = sanitizeFilename(filename)
        let destURL = uniqueFileURL(in: targetDir, preferred: safeFile.isEmpty ? "media.bin" : safeFile, fm: fm)

        fm.createFile(atPath: destURL.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: destURL) else {
            sendResponse(connection: connection, status: "500 Internal Server Error", contentType: "application/json", body: Data("{\"ok\":false}".utf8))
            return
        }

        var receivedBytes: Int64 = 0
        if !initialBody.isEmpty {
            let toWrite = Int64(initialBody.count) > contentLength
                ? Data(initialBody.prefix(Int(contentLength)))
                : initialBody
            try? handle.write(contentsOf: toWrite)
            receivedBytes += Int64(toWrite.count)
        }

        if receivedBytes >= contentLength {
            finishUpload(handle: handle, destURL: destURL, albumName: albumName, connection: connection)
            return
        }

        receiveUploadChunk(
            connection: connection,
            handle: handle,
            destURL: destURL,
            albumName: albumName,
            receivedBytes: receivedBytes,
            contentLength: contentLength
        )
    }

    private func receiveUploadChunk(
        connection: NWConnection,
        handle: FileHandle,
        destURL: URL,
        albumName: String,
        receivedBytes: Int64,
        contentLength: Int64
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else {
                try? handle.close()
                connection.cancel()
                return
            }

            if let error {
                _ = error
                try? handle.close()
                try? FileManager.default.removeItem(at: destURL)
                connection.cancel()
                return
            }

            var updatedReceived = receivedBytes
            if let data, !data.isEmpty {
                let remaining = max(0, contentLength - updatedReceived)
                let slice = Int64(data.count) > remaining ? Data(data.prefix(Int(remaining))) : data
                try? handle.write(contentsOf: slice)
                updatedReceived += Int64(slice.count)
            }

            if updatedReceived >= contentLength || isComplete {
                self.finishUpload(handle: handle, destURL: destURL, albumName: albumName, connection: connection)
            } else {
                self.receiveUploadChunk(
                    connection: connection,
                    handle: handle,
                    destURL: destURL,
                    albumName: albumName,
                    receivedBytes: updatedReceived,
                    contentLength: contentLength
                )
            }
        }
    }

    private func finishUpload(handle: FileHandle, destURL: URL, albumName: String, connection: NWConnection) {
        try? handle.close()
        let savedName = destURL.lastPathComponent
        let targetLabel = albumName.isEmpty ? "Chưa phân loại" : albumName

        DispatchQueue.main.async {
            DataManager.shared.reloadData()
            self.receivedLog.insert("✓ \(savedName) → \(targetLabel)", at: 0)
            if self.receivedLog.count > 50 {
                self.receivedLog.removeLast()
            }
        }

        let json = (try? JSONSerialization.data(withJSONObject: ["ok": true, "file": savedName])) ?? Data("{\"ok\":true}".utf8)
        sendResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: json)
    }

    private func sendResponse(connection: NWConnection, status: String, contentType: String, body: Data) {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nConnection: close\r\nAccess-Control-Allow-Origin: *\r\n\r\n"
        var fullData = Data(header.utf8)
        fullData.append(body)
        connection.send(content: fullData, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func sanitizeFilename(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        return name.components(separatedBy: invalid).joined(separator: "_").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func uniqueFileURL(in dir: URL, preferred: String, fm: FileManager) -> URL {
        var candidate = dir.appendingPathComponent(preferred)
        if !fm.fileExists(atPath: candidate.path) { return candidate }
        let base = (preferred as NSString).deletingPathExtension
        let ext = (preferred as NSString).pathExtension
        var count = 1
        while fm.fileExists(atPath: candidate.path) {
            let next = ext.isEmpty ? "\(base)_\(count)" : "\(base)_\(count).\(ext)"
            candidate = dir.appendingPathComponent(next)
            count += 1
        }
        return candidate
    }

    // MARK: - Lấy địa chỉ IP Wi-Fi (en0)

    static func getWiFiIPAddress() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let interface = ptr.pointee
            let addrFamily = interface.ifa_addr.pointee.sa_family
            if addrFamily == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name == "en0" || name == "en1" {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(
                        interface.ifa_addr,
                        socklen_t(interface.ifa_addr.pointee.sa_len),
                        &hostname,
                        socklen_t(hostname.count),
                        nil,
                        socklen_t(0),
                        NI_NUMERICHOST
                    )
                    address = String(cString: hostname)
                    if name == "en0" { break }
                }
            }
        }
        return address
    }

    // MARK: - Giao diện Web AirDroid-style

    private static func webInterfaceHTML() -> String {
        """
        <!DOCTYPE html>
        <html lang="vi">
        <head>
          <meta charset="UTF-8" />
          <meta name="viewport" content="width=device-width, initial-scale=1.0" />
          <title>Wi-Fi Transfer - Chép Ảnh & Video</title>
          <style>
            * { box-sizing: border-box; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; }
            body { margin: 0; background: #0f172a; color: #f8fafc; min-height: 100vh; display: flex; justify-content: center; padding: 24px; }
            .card { width: 100%; max-width: 640px; background: #1e293b; border-radius: 18px; padding: 24px; box-shadow: 0 20px 45px rgba(0,0,0,0.4); }
            h1 { margin: 0 0 6px; font-size: 22px; }
            p.sub { margin: 0 0 20px; color: #94a3b8; font-size: 14px; }
            label { display: block; font-size: 13px; color: #cbd5e1; margin-bottom: 6px; font-weight: 600; }
            .row { display: flex; gap: 8px; margin-bottom: 18px; }
            select, input[type=text] { flex: 1; padding: 10px 12px; border-radius: 10px; border: 1px solid #334155; background: #0f172a; color: #fff; font-size: 14px; }
            button { padding: 10px 16px; border: none; border-radius: 10px; background: #3b82f6; color: #fff; font-weight: 600; cursor: pointer; font-size: 14px; }
            button:hover { background: #2563eb; }
            .dropzone { border: 2px dashed #475569; border-radius: 14px; padding: 40px 20px; text-align: center; cursor: pointer; background: #0f172a; transition: 0.2s; }
            .dropzone.drag { border-color: #3b82f6; background: #172554; }
            .progress-wrap { margin-top: 18px; display: none; }
            progress { width: 100%; height: 10px; border-radius: 8px; }
            .status { margin-top: 8px; font-size: 13px; color: #38bdf8; }
            .log { margin-top: 16px; max-height: 200px; overflow-y: auto; font-size: 13px; color: #86efac; line-height: 1.6; }
          </style>
        </head>
        <body>
          <div class="card">
            <h1>Wi-Fi Transfer</h1>
            <p class="sub">Chuyển ảnh và video trực tiếp từ máy tính vào Album trên iPhone qua mạng nội bộ.</p>

            <label for="albumSelect">Chọn Album đích:</label>
            <div class="row">
              <select id="albumSelect"></select>
            </div>

            <label>Hoặc tạo Album mới:</label>
            <div class="row">
              <input id="newAlbumName" type="text" placeholder="Nhập tên album mới..." />
              <button onclick="createAlbum()">Tạo Album</button>
            </div>

            <div class="dropzone" id="dropzone" onclick="document.getElementById('fileInput').click()">
              <strong>Kéo thả ảnh / video vào đây</strong><br />
              <span style="color:#94a3b8;font-size:13px;">hoặc bấm để chọn nhiều tệp từ máy tính</span>
              <input id="fileInput" type="file" multiple accept="image/*,video/*" style="display:none" />
            </div>

            <div class="progress-wrap" id="progressWrap">
              <progress id="progressBar" value="0" max="100"></progress>
              <div class="status" id="statusText">Đang chuẩn bị...</div>
            </div>

            <div class="log" id="logBox"></div>
          </div>

          <script>
            async function loadAlbums(selectName) {
              const res = await fetch('/albums');
              const data = await res.json();
              const sel = document.getElementById('albumSelect');
              sel.innerHTML = '<option value="">Chưa phân loại (Thư mục gốc data)</option>';
              (data.albums || []).forEach(name => {
                const opt = document.createElement('option');
                opt.value = name;
                opt.textContent = name;
                if (selectName && selectName === name) opt.selected = true;
                sel.appendChild(opt);
              });
            }

            async function createAlbum() {
              const input = document.getElementById('newAlbumName');
              const name = input.value.trim();
              if (!name) return;
              await fetch('/albums', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ name })
              });
              input.value = '';
              await loadAlbums(name);
            }

            async function uploadFiles(files) {
              if (!files || !files.length) return;
              const album = document.getElementById('albumSelect').value;
              const wrap = document.getElementById('progressWrap');
              const bar = document.getElementById('progressBar');
              const status = document.getElementById('statusText');
              const logBox = document.getElementById('logBox');

              wrap.style.display = 'block';
              for (let i = 0; i < files.length; i++) {
                const file = files[i];
                status.textContent = `Đang gửi (${i + 1}/${files.length}): ${file.name}...`;
                bar.value = Math.round(((i) / files.length) * 100);
                try {
                  const res = await fetch('/upload?album=' + encodeURIComponent(album), {
                    method: 'POST',
                    headers: { 'X-File-Name': encodeURIComponent(file.name) },
                    body: file
                  });
                  const json = await res.json();
                  if (json.ok) {
                    logBox.innerHTML = `<div>✓ Đã chép: <b>${json.file}</b></div>` + logBox.innerHTML;
                  } else {
                    logBox.innerHTML = `<div style="color:#fca5a5">✗ Lỗi: ${file.name}</div>` + logBox.innerHTML;
                  }
                } catch (e) {
                  logBox.innerHTML = `<div style="color:#fca5a5">✗ Mất kết nối khi gửi ${file.name}</div>` + logBox.innerHTML;
                }
                bar.value = Math.round(((i + 1) / files.length) * 100);
              }
              status.textContent = `Hoàn tất ${files.length} tệp!`;
            }

            const dz = document.getElementById('dropzone');
            dz.addEventListener('dragover', e => { e.preventDefault(); dz.classList.add('drag'); });
            dz.addEventListener('dragleave', () => dz.classList.remove('drag'));
            dz.addEventListener('drop', e => {
              e.preventDefault();
              dz.classList.remove('drag');
              uploadFiles(e.dataTransfer.files);
            });
            document.getElementById('fileInput').addEventListener('change', e => uploadFiles(e.target.files));

            loadAlbums();
          </script>
        </body>
        </html>
        """
    }
}
