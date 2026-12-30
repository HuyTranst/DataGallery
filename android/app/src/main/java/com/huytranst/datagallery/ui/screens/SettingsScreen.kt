package com.huytranst.datagallery.ui.screens

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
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
import com.huytranst.datagallery.data.AppSettings
import com.huytranst.datagallery.data.VaultManager
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(
    vaultManager: VaultManager,
    settings: AppSettings,
    onBack: () -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    val passcode by settings.customPasscode.collectAsState()
    val autoLock by settings.autoLockTimeoutSeconds.collectAsState()
    val defaultFull by settings.defaultImageFullMode.collectAsState()
    val musicFiles by vaultManager.musicFiles.collectAsState()
    val voiceFiles by vaultManager.voiceFiles.collectAsState()
    val selectedMusic by settings.selectedMusicFilename.collectAsState()
    val selectedMotionMusic by settings.selectedMotionMusicFilename.collectAsState()
    val selectedMotionList by settings.selectedMotionMusicList.collectAsState()
    val selectedSlideshowMusic by settings.selectedSlideshowMusicFilename.collectAsState()
    val geminiKey by settings.geminiApiKey.collectAsState()
    val openaiKey by settings.openaiApiKey.collectAsState()
    val duckVol by settings.videoDuckOriginalVolume.collectAsState()

    var passcodeInput by remember(passcode) { mutableStateOf(passcode) }
    var geminiInput by remember(geminiKey) { mutableStateOf(geminiKey) }
    var openaiInput by remember(openaiKey) { mutableStateOf(openaiKey) }
    var ttsText by remember { mutableStateOf("") }
    var showMotionRandomDialog by remember { mutableStateOf(false) }
    var statusMessage by remember { mutableStateOf<String?>(null) }

    val musicPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        if (uris.isNotEmpty()) {
            val count = vaultManager.importMusicFiles(uris)
            statusMessage = "Đã chép $count file nhạc vào kho bảo mật."
        }
    }

    val voicePicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        if (uris.isNotEmpty()) {
            val count = vaultManager.importVoiceFiles(uris)
            statusMessage = "Đã chép $count file giọng nói vào kho bảo mật."
        }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.Default.ArrowBack, contentDescription = "Đóng", tint = Color.White)
                    }
                },
                title = { Text("Cài đặt", fontWeight = FontWeight.Bold) },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Black, titleContentColor = Color.White)
            )
        },
        containerColor = Color.Black
    ) { padding ->
        LazyColumn(
            modifier = Modifier.fillMaxSize().padding(padding),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            item {
                SettingsSection("Bảo mật & Mặt nạ Máy tính") {
                    OutlinedTextField(
                        value = passcodeInput,
                        onValueChange = { passcodeInput = it },
                        label = { Text("Mã bảo vệ (kết quả phép tính)") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    Spacer(modifier = Modifier.height(6.dp))
                    Button(onClick = {
                        settings.setCustomPasscode(passcodeInput.trim())
                        statusMessage = "Đã lưu mã bảo vệ."
                    }) { Text("Lưu mã bảo vệ") }

                    Spacer(modifier = Modifier.height(8.dp))
                    Text("Tự khóa ứng dụng khi thu nhỏ / chuyển app:", color = Color.Gray, fontSize = 12.sp)
                    val timeouts = listOf(0 to "Ngay lập tức", 5 to "5 giây", 10 to "10 giây", 30 to "30 giây", 60 to "1 phút", 300 to "5 phút")
                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        timeouts.take(3).forEach { (sec, label) ->
                            FilterChip(selected = autoLock == sec, onClick = { settings.setAutoLockTimeoutSeconds(sec) }, label = { Text(label, fontSize = 11.sp) })
                        }
                    }
                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        timeouts.drop(3).forEach { (sec, label) ->
                            FilterChip(selected = autoLock == sec, onClick = { settings.setAutoLockTimeoutSeconds(sec) }, label = { Text(label, fontSize = 11.sp) })
                        }
                    }
                }
            }

            item {
                SettingsSection("Hiển thị & Video") {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Mặc định xem ảnh Full màn hình", color = Color.White)
                        Switch(checked = defaultFull, onCheckedChange = { settings.setDefaultImageFullMode(it) })
                    }
                    Text("Âm thanh gốc video khi phát kèm giọng nói/nhạc: ${(duckVol * 100).toInt()}%", color = Color.Gray, fontSize = 12.sp)
                    Slider(value = duckVol, onValueChange = { settings.setVideoDuckOriginalVolume(it) }, valueRange = 0f..1f)
                }
            }

            item {
                SettingsSection("Nhạc nền (Video / Slideshow / Motion)") {
                    Button(onClick = { musicPicker.launch(arrayOf("audio/*")) }, modifier = Modifier.fillMaxWidth()) {
                        Icon(Icons.Default.LibraryMusic, contentDescription = null)
                        Spacer(modifier = Modifier.width(6.dp))
                        Text("Thêm file nhạc từ thiết bị (${musicFiles.size})")
                    }
                    Spacer(modifier = Modifier.height(6.dp))
                    Button(
                        onClick = { showMotionRandomDialog = true },
                        colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF00C2FF), contentColor = Color.Black),
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Text("Nhạc Motion phát ngẫu nhiên (${selectedMotionList.size}/10 bài)", fontWeight = FontWeight.Bold)
                    }
                    if (musicFiles.isNotEmpty()) {
                        Spacer(modifier = Modifier.height(6.dp))
                        Text("Chọn nhạc mặc định (Video / Slideshow / Motion):", color = Color.Gray, fontSize = 12.sp)
                        musicFiles.forEach { mf ->
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text(mf.name, color = Color.White, modifier = Modifier.weight(1f), maxLines = 1)
                                TextButton(onClick = {
                                    settings.setSelectedMusicFilename(mf.name)
                                    settings.setSelectedSlideshowMusicFilename(mf.name)
                                    settings.setSelectedMotionMusicFilename(mf.name)
                                    statusMessage = "Đã đặt \"${mf.name}\" làm nhạc mặc định."
                                }) {
                                    Text(if (selectedMusic == mf.name) "Đang chọn" else "Chọn", color = Color.Cyan)
                                }
                                IconButton(onClick = { vaultManager.deleteMusicFile(mf) }) {
                                    Icon(Icons.Default.Delete, contentDescription = null, tint = Color.Red, modifier = Modifier.size(18.dp))
                                }
                            }
                        }
                    }
                }
            }

            item {
                SettingsSection("Giọng nói AI (TTS) & API Keys") {
                    OutlinedTextField(
                        value = ttsText,
                        onValueChange = { ttsText = it },
                        label = { Text("Văn bản tạo file giọng nói AI") },
                        modifier = Modifier.fillMaxWidth()
                    )
                    Spacer(modifier = Modifier.height(6.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Button(onClick = {
                            if (ttsText.isNotBlank()) {
                                scope.launch {
                                    val out = synthesizeTtsToFile(context, ttsText, vaultManager.voicesDirectory)
                                    vaultManager.reloadData()
                                    statusMessage = if (out != null) "Đã tạo giọng nói: ${out.name}" else "Không thể tạo file TTS."
                                }
                            }
                        }) { Text("Tạo file TTS") }
                        OutlinedButton(onClick = { voicePicker.launch(arrayOf("audio/*")) }) {
                            Text("Nhập từ Tệp (${voiceFiles.size})")
                        }
                    }
                    Spacer(modifier = Modifier.height(8.dp))
                    OutlinedTextField(
                        value = geminiInput,
                        onValueChange = { geminiInput = it },
                        label = { Text("Gemini API Key") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    Spacer(modifier = Modifier.height(6.dp))
                    OutlinedTextField(
                        value = openaiInput,
                        onValueChange = { openaiInput = it },
                        label = { Text("OpenAI API Key") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    Spacer(modifier = Modifier.height(6.dp))
                    Button(onClick = {
                        settings.setGeminiApiKey(geminiInput.trim())
                        settings.setOpenaiApiKey(openaiInput.trim())
                        statusMessage = "Đã lưu API Keys."
                    }) { Text("Lưu API Keys") }
                }
            }

            item {
                SettingsSection("Tối ưu dung lượng") {
                    Button(
                        onClick = {
                            scope.launch {
                                val (ok, fail) = vaultManager.convertAllPNGToJPG(null)
                                statusMessage = "Đã quét toàn bộ Album và chuyển $ok ảnh PNG → JPG (lỗi: $fail)."
                            }
                        },
                        colors = ButtonDefaults.buttonColors(containerColor = Color(0xFFFF9F0A), contentColor = Color.Black),
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Text("Quét toàn bộ Album: Chuyển PNG → JPG", fontWeight = FontWeight.Bold)
                    }
                }
            }
        }
    }

    if (showMotionRandomDialog) {
        AlertDialog(
            onDismissRequest = { showMotionRandomDialog = false },
            title = { Text("Chọn tối đa 10 bài nhạc Motion") },
            text = {
                Column {
                    if (musicFiles.isEmpty()) {
                        Text("Chưa có file nhạc nào trong kho bảo mật.")
                    } else {
                        musicFiles.forEach { mf ->
                            val checked = selectedMotionList.contains(mf.name)
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable {
                                        val next = selectedMotionList.toMutableList()
                                        if (checked) next.remove(mf.name)
                                        else if (next.size < 10) next.add(mf.name)
                                        settings.setSelectedMotionMusicList(next)
                                    }
                                    .padding(vertical = 6.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Checkbox(checked = checked, onCheckedChange = null)
                                Spacer(modifier = Modifier.width(8.dp))
                                Text(mf.name, maxLines = 1)
                            }
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { showMotionRandomDialog = false }) { Text("Xong") }
            }
        )
    }

    statusMessage?.let { msg ->
        AlertDialog(
            onDismissRequest = { statusMessage = null },
            title = { Text("Thông báo") },
            text = { Text(msg) },
            confirmButton = { TextButton(onClick = { statusMessage = null }) { Text("OK") } }
        )
    }
}

@Composable
private fun SettingsSection(title: String, content: @Composable ColumnScope.() -> Unit) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(Color(0xFF171717))
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        Text(title, color = Color(0xFF38BDF8), fontWeight = FontWeight.Bold, fontSize = 14.sp)
        content()
    }
}
