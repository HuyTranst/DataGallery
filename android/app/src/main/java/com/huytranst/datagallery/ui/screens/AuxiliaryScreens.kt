package com.huytranst.datagallery.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowBack
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.FindInPage
import androidx.compose.material.icons.filled.Wifi
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.huytranst.datagallery.data.VaultManager
import com.huytranst.datagallery.models.MediaItem
import com.huytranst.datagallery.server.WiFiTransferServer
import com.huytranst.datagallery.ui.components.MediaThumbnailImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.FileInputStream
import java.security.MessageDigest

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun WiFiTransferScreen(
    vaultManager: VaultManager,
    onBack: () -> Unit
) {
    val context = LocalContext.current
    val server = remember { WiFiTransferServer(context, vaultManager) }
    var serverUrl by remember { mutableStateOf("") }
    var isRunning by remember { mutableStateOf(false) }

    DisposableEffect(Unit) {
        serverUrl = server.start()
        isRunning = true
        onDispose { server.stop() }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.Default.ArrowBack, contentDescription = "Đóng", tint = Color.White)
                    }
                },
                title = { Text("Wi-Fi Transfer", fontWeight = FontWeight.Bold) },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Black, titleContentColor = Color.White)
            )
        },
        containerColor = Color.Black
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .padding(24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center
        ) {
            Icon(Icons.Default.Wifi, contentDescription = null, tint = Color.Cyan, modifier = Modifier.size(64.dp))
            Spacer(modifier = Modifier.height(16.dp))
            Text(
                text = if (isRunning) "Server Wi-Fi đang hoạt động" else "Đã tắt Server",
                color = Color.White,
                fontSize = 18.sp,
                fontWeight = FontWeight.Bold
            )
            Spacer(modifier = Modifier.height(10.dp))
            Text(
                text = "Mở trình duyệt trên máy tính cùng mạng Wi-Fi và truy cập:",
                color = Color.Gray,
                fontSize = 13.sp
            )
            Spacer(modifier = Modifier.height(12.dp))
            Text(
                text = serverUrl,
                color = Color(0xFF38BDF8),
                fontSize = 20.sp,
                fontWeight = FontWeight.Bold,
                modifier = Modifier
                    .clip(RoundedCornerShape(12.dp))
                    .background(Color(0xFF1A1A1A))
                    .padding(horizontal = 18.dp, vertical = 12.dp)
            )
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DuplicateFinderScreen(
    vaultManager: VaultManager,
    onBack: () -> Unit
) {
    val allItems by vaultManager.allItems.collectAsState()
    var isScanning by remember { mutableStateOf(false) }
    var groups by remember { mutableStateOf<List<List<MediaItem>>>(emptyList()) }
    val scope = rememberCoroutineScope()

    fun scanDuplicates() {
        isScanning = true
        scope.launch {
            val found = withContext(Dispatchers.IO) {
                val bySize = allItems.groupBy { it.file.length() }.filter { it.value.size > 1 }
                val res = mutableListOf<List<MediaItem>>()
                for ((_, sameSize) in bySize) {
                    val byHash = sameSize.groupBy { sha256(it.file) }
                    byHash.values.filter { it.size > 1 }.forEach { res.add(it) }
                }
                res
            }
            groups = found
            isScanning = false
        }
    }

    LaunchedEffect(Unit) { scanDuplicates() }

    Scaffold(
        topBar = {
            TopAppBar(
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.Default.ArrowBack, contentDescription = "Đóng", tint = Color.White)
                    }
                },
                title = { Text("Tìm file trùng lặp", fontWeight = FontWeight.Bold) },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Black, titleContentColor = Color.White),
                actions = {
                    TextButton(onClick = { scanDuplicates() }) {
                        Text("Quét lại", color = Color.Cyan)
                    }
                }
            )
        },
        containerColor = Color.Black
    ) { padding ->
        Box(modifier = Modifier.fillMaxSize().padding(padding)) {
            if (isScanning) {
                CircularProgressIndicator(modifier = Modifier.align(Alignment.Center), color = Color.Cyan)
            } else if (groups.isEmpty()) {
                Column(modifier = Modifier.align(Alignment.Center), horizontalAlignment = Alignment.CenterHorizontally) {
                    Icon(Icons.Default.FindInPage, contentDescription = null, tint = Color.Gray, modifier = Modifier.size(56.dp))
                    Spacer(modifier = Modifier.height(8.dp))
                    Text("Không phát hiện file trùng lặp nào.", color = Color.Gray)
                }
            } else {
                LazyColumn(
                    contentPadding = PaddingValues(14.dp),
                    verticalArrangement = Arrangement.spacedBy(14.dp)
                ) {
                    items(groups) { group ->
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(12.dp))
                                .background(Color(0xFF1A1A1A))
                                .padding(12.dp)
                        ) {
                            Text("${group.size} bản giống nhau (${group.first().file.length() / 1024} KB)", color = Color(0xFFFF9F0A), fontWeight = FontWeight.Bold, fontSize = 13.sp)
                            Spacer(modifier = Modifier.height(8.dp))
                            group.forEachIndexed { idx, item ->
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    modifier = Modifier.padding(vertical = 4.dp)
                                ) {
                                    MediaThumbnailImage(item = item, modifier = Modifier.size(56.dp).clip(RoundedCornerShape(8.dp)))
                                    Spacer(modifier = Modifier.width(10.dp))
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(item.name, color = Color.White, fontSize = 13.sp, maxLines = 1)
                                        Text(item.albumName ?: "Thư mục gốc", color = Color.Gray, fontSize = 11.sp)
                                    }
                                    if (idx > 0) {
                                        IconButton(onClick = {
                                            vaultManager.deleteItems(listOf(item))
                                            scanDuplicates()
                                        }) {
                                            Icon(Icons.Default.Delete, contentDescription = "Xóa", tint = Color.Red)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

private fun sha256(file: java.io.File): String {
    val md = MessageDigest.getInstance("SHA-256")
    val buf = ByteArray(16384)
    FileInputStream(file).use { fis ->
        while (true) {
            val n = fis.read(buf)
            if (n <= 0) break
            md.update(buf, 0, n)
        }
    }
    return md.digest().joinToString("") { "%02x".format(it) }
}
