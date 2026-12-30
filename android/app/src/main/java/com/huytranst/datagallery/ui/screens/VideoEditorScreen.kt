package com.huytranst.datagallery.ui.screens

import android.graphics.*
import android.media.*
import android.opengl.*
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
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
import com.huytranst.datagallery.data.ThumbnailCache
import com.huytranst.datagallery.data.VaultManager
import com.huytranst.datagallery.models.AlbumItem
import com.huytranst.datagallery.models.MediaItem
import com.huytranst.datagallery.models.MediaType
import com.huytranst.datagallery.ui.components.MediaThumbnailImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.nio.ByteBuffer
import java.util.UUID

@Serializable
data class VideoClipModel(
    val id: String = UUID.randomUUID().toString(),
    val path: String,
    val name: String,
    val isImage: Boolean,
    var durationSec: Float = 3.0f,
    var speed: Float = 1.0f,
    var isReversed: Boolean = false,
    var volume: Float = 1.0f,
    var transitionName: String = "Crossfade"
)

@Serializable
data class VideoTextOverlay(
    val id: String = UUID.randomUUID().toString(),
    var text: String = "Tiêu đề tiếng Việt",
    var startSec: Float = 0f,
    var endSec: Float = 3f,
    var colorHex: Long = 0xFFFFFFFF
)

@Serializable
data class VideoVfxOverlay(
    val id: String = UUID.randomUUID().toString(),
    var name: String = "Tuyết rơi",
    var startSec: Float = 0f,
    var endSec: Float = 5f,
    var intensity: Float = 0.5f
)

@Serializable
data class VideoProjectModel(
    val id: String = UUID.randomUUID().toString(),
    var title: String = "Dự án mới",
    var aspectRatio: String = "9:16",
    var muteOriginalAudio: Boolean = false,
    var bgMusicPath: String? = null,
    var clips: List<VideoClipModel> = emptyList(),
    var texts: List<VideoTextOverlay> = emptyList(),
    var vfxs: List<VideoVfxOverlay> = emptyList()
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun VideoEditorScreen(
    preselectedItems: List<MediaItem>,
    targetAlbum: AlbumItem?,
    vaultManager: VaultManager,
    isEmbeddedTab: Boolean = false,
    onBack: (() -> Unit)? = null
) {
    val json = remember { Json { ignoreUnknownKeys = true; prettyPrint = true } }
    val scope = rememberCoroutineScope()
    val allItems by vaultManager.allItems.collectAsState()
    val musicFiles by vaultManager.musicFiles.collectAsState()

    var project by remember(preselectedItems) {
        mutableStateOf(
            VideoProjectModel(
                title = "Dự án ${System.currentTimeMillis() % 10000}",
                clips = preselectedItems.map {
                    VideoClipModel(
                        path = it.path,
                        name = it.name,
                        isImage = it.type == MediaType.IMAGE,
                        durationSec = if (it.type == MediaType.IMAGE) 3.0f else 5.0f
                    )
                }
            )
        )
    }

    var selectedClipIdx by remember { mutableIntStateOf(0) }
    var playheadSec by remember { mutableFloatStateOf(0f) }
    var isPlaying by remember { mutableStateOf(false) }
    var isExporting by remember { mutableStateOf(false) }
    var exportProgress by remember { mutableFloatStateOf(0f) }
    var exportResHeight by remember { mutableIntStateOf(720) }
    var showExportSheet by remember { mutableStateOf(false) }
    var showAddMediaSheet by remember { mutableStateOf(false) }
    var showTextDialog by remember { mutableStateOf(false) }
    var newTextInput by remember { mutableStateOf("") }
    var showVfxDialog by remember { mutableStateOf(false) }
    var showTransitionDialog by remember { mutableStateOf(false) }
    var showProjectsDialog by remember { mutableStateOf(false) }
    var statusMessage by remember { mutableStateOf<String?>(null) }

    val totalDurationSec = remember(project.clips) {
        project.clips.sumOf { (it.durationSec / it.speed.coerceAtLeast(0.25f)).toDouble() }.toFloat().coerceAtLeast(1f)
    }

    LaunchedEffect(isPlaying, totalDurationSec) {
        while (isPlaying) {
            delay(50L)
            playheadSec += 0.05f
            if (playheadSec >= totalDurationSec) {
                playheadSec = 0f
                isPlaying = false
            }
        }
    }

    fun saveProject() {
        val f = File(vaultManager.videoProjectsDirectory, "${project.id}.json")
        runCatching { f.writeText(json.encodeToString(project)) }
        statusMessage = "Đã lưu dự án \"${project.title}\"."
    }

    Scaffold(
        topBar = {
            TopAppBar(
                navigationIcon = {
                    if (onBack != null && !isEmbeddedTab) {
                        IconButton(onClick = onBack) {
                            Icon(Icons.Default.ArrowBack, contentDescription = "Đóng", tint = Color.White)
                        }
                    }
                },
                title = { Text(project.title, fontWeight = FontWeight.Bold, fontSize = 16.sp) },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Black, titleContentColor = Color.White),
                actions = {
                    IconButton(onClick = { showProjectsDialog = true }) {
                        Icon(Icons.Default.FolderOpen, contentDescription = "Dự án", tint = Color.White)
                    }
                    IconButton(onClick = { saveProject() }) {
                        Icon(Icons.Default.Save, contentDescription = "Lưu dự án", tint = Color.Cyan)
                    }
                    Button(
                        onClick = { showExportSheet = true },
                        colors = ButtonDefaults.buttonColors(containerColor = Color(0xFFFF2D55), contentColor = Color.White)
                    ) {
                        Text("Xuất", fontWeight = FontWeight.Bold)
                    }
                }
            )
        },
        containerColor = Color.Black
    ) { padding ->
        Column(modifier = Modifier.fillMaxSize().padding(padding)) {
            // Khu vực A: Khung Preview
            Box(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .background(Color(0xFF0A0A0A)),
                contentAlignment = Alignment.Center
            ) {
                val activeClip = project.clips.getOrNull(selectedClipIdx) ?: project.clips.firstOrNull()
                if (activeClip != null) {
                    val item = allItems.firstOrNull { it.path == activeClip.path }
                    if (item != null) {
                        MediaThumbnailImage(
                            item = item,
                            maxSize = 900,
                            modifier = Modifier
                                .fillMaxHeight(0.88f)
                                .aspectRatio(
                                    when (project.aspectRatio) {
                                        "16:9" -> 16f / 9f
                                        "1:1" -> 1f
                                        else -> 9f / 16f
                                    }
                                )
                                .clip(RoundedCornerShape(10.dp))
                        )
                    }
                } else {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Text("Chưa có ảnh hoặc video trong Timeline", color = Color.Gray)
                        Spacer(modifier = Modifier.height(8.dp))
                        Button(onClick = { showAddMediaSheet = true }) {
                            Text("Chọn từ Album / Thư viện")
                        }
                    }
                }

                // Hiển thị Text Overlay đang active tại playhead
                project.texts.filter { playheadSec in it.startSec..it.endSec }.forEach { txt ->
                    Text(
                        text = txt.text,
                        color = Color(txt.colorHex),
                        fontSize = 18.sp,
                        fontWeight = FontWeight.Bold,
                        modifier = Modifier
                            .align(Alignment.BottomCenter)
                            .padding(bottom = 24.dp)
                            .background(Color.Black.copy(alpha = 0.45f), RoundedCornerShape(6.dp))
                            .padding(horizontal = 10.dp, vertical = 4.dp)
                    )
                }
            }

            // Thanh điều khiển Preview
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(Color(0xFF141414))
                    .padding(horizontal = 12.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                Text("%.1fs / %.1fs".format(playheadSec, totalDurationSec), color = Color.Gray, fontSize = 12.sp)
                IconButton(onClick = { isPlaying = !isPlaying }) {
                    Icon(if (isPlaying) Icons.Default.Pause else Icons.Default.PlayArrow, contentDescription = null, tint = Color.White)
                }
                TextButton(onClick = {
                    val ratios = listOf("9:16", "16:9", "1:1")
                    val next = ratios[(ratios.indexOf(project.aspectRatio) + 1) % ratios.size]
                    project = project.copy(aspectRatio = next)
                }) {
                    Text(project.aspectRatio, color = Color.Cyan, fontWeight = FontWeight.Bold)
                }
            }

            // Khu vực B: Multi-track Timeline
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(Color(0xFF101010))
                    .padding(8.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                Slider(
                    value = playheadSec.coerceIn(0f, totalDurationSec),
                    onValueChange = { playheadSec = it },
                    valueRange = 0f..totalDurationSec
                )

                // Track 1: Video / Ảnh
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(4.dp)
                ) {
                    project.clips.forEachIndexed { idx, clip ->
                        val isSel = idx == selectedClipIdx
                        Box(
                            modifier = Modifier
                                .width(84.dp)
                                .height(48.dp)
                                .clip(RoundedCornerShape(6.dp))
                                .background(Color(0xFF252525))
                                .border(2.dp, if (isSel) Color.Cyan else Color.Transparent, RoundedCornerShape(6.dp))
                                .clickable { selectedClipIdx = idx },
                            contentAlignment = Alignment.Center
                        ) {
                            Text(
                                "${clip.name.take(8)}\n${clip.speed}x",
                                color = Color.White,
                                fontSize = 10.sp,
                                lineHeight = 12.sp
                            )
                        }
                        if (idx < project.clips.lastIndex) {
                            IconButton(onClick = { selectedClipIdx = idx; showTransitionDialog = true }, modifier = Modifier.size(28.dp)) {
                                Icon(Icons.Default.CompareArrows, contentDescription = "Chuyển cảnh", tint = Color.White, modifier = Modifier.size(16.dp))
                            }
                        }
                    }
                    IconButton(onClick = { showAddMediaSheet = true }) {
                        Icon(Icons.Default.AddBox, contentDescription = "Thêm clip", tint = Color.Cyan)
                    }
                }

                // Track 2: Âm thanh + Tắt âm thanh gốc
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(6.dp))
                        .background(Color(0xFF1D3557))
                        .padding(horizontal = 10.dp, vertical = 6.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = project.bgMusicPath?.let { File(it).name } ?: "Track Âm thanh (Chạm để tắt/bật âm gốc)",
                        color = Color.White,
                        fontSize = 11.sp,
                        modifier = Modifier.weight(1f)
                    )
                    TextButton(onClick = { project = project.copy(muteOriginalAudio = !project.muteOriginalAudio) }) {
                        Text(
                            if (project.muteOriginalAudio) "Đang tắt âm gốc" else "Âm gốc: Bật",
                            color = if (project.muteOriginalAudio) Color.Red else Color.Cyan,
                            fontSize = 11.sp
                        )
                    }
                }

                // Track 3 & 4: VFX + Text
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        "VFX (${project.vfxs.size})",
                        color = Color(0xFFFF9F0A),
                        fontSize = 11.sp,
                        modifier = Modifier
                            .clip(RoundedCornerShape(6.dp))
                            .background(Color(0xFF2D2212))
                            .padding(horizontal = 10.dp, vertical = 5.dp)
                    )
                    Text(
                        "Chữ (${project.texts.size})",
                        color = Color(0xFF4ADE80),
                        fontSize = 11.sp,
                        modifier = Modifier
                            .clip(RoundedCornerShape(6.dp))
                            .background(Color(0xFF142B1D))
                            .padding(horizontal = 10.dp, vertical = 5.dp)
                    )
                }
            }

            // Thanh công cụ chỉnh sửa phía dưới (giống CapCut)
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState())
                    .background(Color(0xFF181818))
                    .padding(horizontal = 8.dp, vertical = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                EditorBottomBtn("Phân chia", Icons.Default.ContentCut) {
                    val c = project.clips.getOrNull(selectedClipIdx) ?: return@EditorBottomBtn
                    if (c.durationSec > 1.0f) {
                        val half = c.durationSec / 2f
                        val list = project.clips.toMutableList()
                        list[selectedClipIdx] = c.copy(durationSec = half)
                        list.add(selectedClipIdx + 1, c.copy(id = UUID.randomUUID().toString(), durationSec = half))
                        project = project.copy(clips = list)
                    }
                }
                EditorBottomBtn("Tốc độ", Icons.Default.Speed) {
                    val c = project.clips.getOrNull(selectedClipIdx) ?: return@EditorBottomBtn
                    val speeds = listOf(0.5f, 1.0f, 1.5f, 2.0f, 3.0f, 4.0f)
                    val next = speeds[(speeds.indexOf(c.speed) + 1) % speeds.size]
                    val list = project.clips.toMutableList()
                    list[selectedClipIdx] = c.copy(speed = next)
                    project = project.copy(clips = list)
                }
                EditorBottomBtn("Đảo ngược", Icons.Default.FastRewind) {
                    val c = project.clips.getOrNull(selectedClipIdx) ?: return@EditorBottomBtn
                    val list = project.clips.toMutableList()
                    list[selectedClipIdx] = c.copy(isReversed = !c.isReversed)
                    project = project.copy(clips = list)
                }
                EditorBottomBtn("Văn bản", Icons.Default.TextFields) { showTextDialog = true }
                EditorBottomBtn("Hiệu ứng", Icons.Default.AutoAwesome) { showVfxDialog = true }
                EditorBottomBtn("Chuyển cảnh", Icons.Default.CompareArrows) { showTransitionDialog = true }
                EditorBottomBtn("Nhân bản", Icons.Default.ContentCopy) {
                    val c = project.clips.getOrNull(selectedClipIdx) ?: return@EditorBottomBtn
                    val list = project.clips.toMutableList()
                    list.add(selectedClipIdx + 1, c.copy(id = UUID.randomUUID().toString()))
                    project = project.copy(clips = list)
                }
                EditorBottomBtn("Xóa đoạn", Icons.Default.Delete) {
                    if (selectedClipIdx in project.clips.indices) {
                        val list = project.clips.toMutableList()
                        list.removeAt(selectedClipIdx)
                        project = project.copy(clips = list)
                        selectedClipIdx = (selectedClipIdx - 1).coerceAtLeast(0)
                    }
                }
            }
        }

        if (isExporting) {
            Box(
                modifier = Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.75f)),
                contentAlignment = Alignment.Center
            ) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    CircularProgressIndicator(progress = { exportProgress }, color = Color.Cyan)
                    Spacer(modifier = Modifier.height(10.dp))
                    Text("Đang xuất MP4 (${(exportProgress * 100).toInt()}%)...", color = Color.White, fontWeight = FontWeight.Bold)
                }
            }
        }
    }

    if (showAddMediaSheet) {
        AlertDialog(
            onDismissRequest = { showAddMediaSheet = false },
            title = { Text("Chọn ảnh / video từ Kho") },
            text = {
                LazyColumn(modifier = Modifier.heightIn(max = 320.dp)) {
                    items(allItems, key = { it.path }) { it ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable {
                                    project = project.copy(
                                        clips = project.clips + VideoClipModel(
                                            path = it.path,
                                            name = it.name,
                                            isImage = it.type == MediaType.IMAGE,
                                            durationSec = if (it.type == MediaType.IMAGE) 3f else 5f
                                        )
                                    )
                                    showAddMediaSheet = false
                                }
                                .padding(vertical = 6.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            MediaThumbnailImage(item = it, modifier = Modifier.size(48.dp).clip(RoundedCornerShape(6.dp)))
                            Spacer(modifier = Modifier.width(10.dp))
                            Text(it.name, maxLines = 1)
                        }
                    }
                }
            },
            confirmButton = {},
            dismissButton = { TextButton(onClick = { showAddMediaSheet = false }) { Text("Đóng") } }
        )
    }

    if (showTextDialog) {
        AlertDialog(
            onDismissRequest = { showTextDialog = false },
            title = { Text("Chèn chữ tiếng Việt") },
            text = {
                OutlinedTextField(value = newTextInput, onValueChange = { newTextInput = it }, label = { Text("Nội dung chữ") })
            },
            confirmButton = {
                Button(onClick = {
                    if (newTextInput.isNotBlank()) {
                        project = project.copy(
                            texts = project.texts + VideoTextOverlay(
                                text = newTextInput,
                                startSec = playheadSec,
                                endSec = (playheadSec + 3f).coerceAtMost(totalDurationSec)
                            )
                        )
                        newTextInput = ""
                    }
                    showTextDialog = false
                }) { Text("Thêm") }
            },
            dismissButton = { TextButton(onClick = { showTextDialog = false }) { Text("Hủy") } }
        )
    }

    if (showVfxDialog) {
        val vfxNames = listOf("Tuyết rơi", "Mưa rơi", "Lá cây rơi", "Cánh hoa bay", "Đom đóm", "Light Leak", "Pháo hoa giấy")
        AlertDialog(
            onDismissRequest = { showVfxDialog = false },
            title = { Text("Thêm hiệu ứng VFX") },
            text = {
                Column {
                    vfxNames.forEach { name ->
                        TextButton(onClick = {
                            project = project.copy(
                                vfxs = project.vfxs + VideoVfxOverlay(name = name, startSec = playheadSec, endSec = totalDurationSec)
                            )
                            showVfxDialog = false
                        }) { Text(name) }
                    }
                }
            },
            confirmButton = {},
            dismissButton = { TextButton(onClick = { showVfxDialog = false }) { Text("Đóng") } }
        )
    }

    if (showTransitionDialog) {
        val trans = listOf("Crossfade", "Blur", "Zoom In", "Slide Left", "Slide Right", "Wipe", "Flash", "Liền cảnh")
        AlertDialog(
            onDismissRequest = { showTransitionDialog = false },
            title = { Text("Chọn chuyển cảnh") },
            text = {
                Column {
                    trans.forEach { tr ->
                        TextButton(onClick = {
                            if (selectedClipIdx in project.clips.indices) {
                                val list = project.clips.toMutableList()
                                list[selectedClipIdx] = list[selectedClipIdx].copy(transitionName = tr)
                                project = project.copy(clips = list)
                            }
                            showTransitionDialog = false
                        }) { Text(tr) }
                    }
                }
            },
            confirmButton = {},
            dismissButton = { TextButton(onClick = { showTransitionDialog = false }) { Text("Đóng") } }
        )
    }

    if (showExportSheet) {
        AlertDialog(
            onDismissRequest = { showExportSheet = false },
            title = { Text("Xuất Video MP4") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Độ phân giải:")
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        FilterChip(selected = exportResHeight == 720, onClick = { exportResHeight = 720 }, label = { Text("720p") })
                        FilterChip(selected = exportResHeight == 1080, onClick = { exportResHeight = 1080 }, label = { Text("1080p") })
                    }
                }
            },
            confirmButton = {
                Button(onClick = {
                    showExportSheet = false
                    if (project.clips.isEmpty()) return@Button
                    isExporting = true
                    scope.launch {
                        val out = exportVideoProjectMp4(project, targetAlbum, vaultManager, exportResHeight) { p ->
                            exportProgress = p
                        }
                        isExporting = false
                        statusMessage = if (out != null) "Đã xuất MP4 thành công: ${out.name}" else "Xuất video thất bại."
                    }
                }) { Text("Bắt đầu xuất") }
            },
            dismissButton = { TextButton(onClick = { showExportSheet = false }) { Text("Hủy") } }
        )
    }

    if (showProjectsDialog) {
        val savedFiles = remember {
            (vaultManager.videoProjectsDirectory.listFiles() ?: emptyArray()).filter { it.extension == "json" }
        }
        AlertDialog(
            onDismissRequest = { showProjectsDialog = false },
            title = { Text("Dự án đã lưu") },
            text = {
                Column {
                    if (savedFiles.isEmpty()) Text("Chưa có dự án nào được lưu.")
                    savedFiles.forEach { pf ->
                        TextButton(onClick = {
                            runCatching { json.decodeFromString<VideoProjectModel>(pf.readText()) }.getOrNull()?.let {
                                project = it
                            }
                            showProjectsDialog = false
                        }) { Text(pf.nameWithoutExtension) }
                    }
                }
            },
            confirmButton = {},
            dismissButton = { TextButton(onClick = { showProjectsDialog = false }) { Text("Đóng") } }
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
private fun EditorBottomBtn(title: String, icon: androidx.compose.ui.graphics.vector.ImageVector, onClick: () -> Unit) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        modifier = Modifier
            .clip(RoundedCornerShape(8.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 8.dp, vertical = 4.dp)
    ) {
        Icon(icon, contentDescription = title, tint = Color.White, modifier = Modifier.size(20.dp))
        Text(title, color = Color.White, fontSize = 10.sp)
    }
}

private suspend fun exportVideoProjectMp4(
    project: VideoProjectModel,
    targetAlbum: AlbumItem?,
    vaultManager: VaultManager,
    height: Int,
    onProgress: (Float) -> Unit
): File? = withContext(Dispatchers.IO) {
    val width = when (project.aspectRatio) {
        "16:9" -> ((height * 16f / 9f).toInt() / 2) * 2
        "1:1" -> height
        else -> ((height * 9f / 16f).toInt() / 2) * 2
    }
    val outDir = targetAlbum?.directory ?: vaultManager.vaultDirectory
    if (!outDir.exists()) outDir.mkdirs()
    val outFile = vaultManager.uniqueDestinationFile(outDir, "edited_${System.currentTimeMillis()}.mp4")

    return@withContext runCatching {
        val fps = 24
        val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, if (height >= 1080) 6_000_000 else 3_200_000)
            setInteger(MediaFormat.KEY_FRAME_RATE, fps)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
        }
        val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        val inputSurface = codec.createInputSurface()
        codec.start()

        val muxer = MediaMuxer(outFile.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        var trackIndex = -1
        var muxerStarted = false
        val info = MediaCodec.BufferInfo()

        val totalFrames = project.clips.sumOf { ((it.durationSec / it.speed.coerceAtLeast(0.25f)) * fps).toInt() }.coerceAtLeast(1)
        var frameCounter = 0

        val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = android.graphics.Color.WHITE
            textSize = height * 0.042f
            textAlign = Paint.Align.CENTER
            typeface = Typeface.DEFAULT_BOLD
        }

        for (clip in project.clips) {
            val clipFrames = ((clip.durationSec / clip.speed.coerceAtLeast(0.25f)) * fps).toInt().coerceAtLeast(1)
            val srcFile = File(clip.path)
            val staticBmp = if (clip.isImage) ThumbnailCache.decodeSampledBitmap(srcFile, maxOf(width, height)) else null
            val retriever = if (!clip.isImage) MediaMetadataRetriever().apply { runCatching { setDataSource(srcFile.absolutePath) } } else null

            for (f in 0 until clipFrames) {
                val tSec = frameCounter.toFloat() / fps
                val bmp = staticBmp ?: retriever?.getFrameAtTime(((f.toFloat() / fps) * clip.speed * 1_000_000L).toLong(), MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                val canvas = inputSurface.lockCanvas(null)
                canvas.drawColor(android.graphics.Color.BLACK)
                if (bmp != null) {
                    val scale = minOf(width.toFloat() / bmp.width, height.toFloat() / bmp.height)
                    val dw = bmp.width * scale
                    val dh = bmp.height * scale
                    val left = (width - dw) / 2f
                    val top = (height - dh) / 2f
                    canvas.drawBitmap(bmp, null, RectF(left, top, left + dw, top + dh), null)
                }
                project.texts.filter { tSec in it.startSec..it.endSec }.forEach { txt ->
                    canvas.drawText(txt.text, width * 0.5f, height * 0.85f, textPaint)
                }
                inputSurface.unlockCanvasAndPost(canvas)

                drainEncoder(codec, muxer, info, false) { idx, started ->
                    trackIndex = idx
                    muxerStarted = started
                }
                frameCounter++
                if (frameCounter % 6 == 0) onProgress(frameCounter.toFloat() / totalFrames)
            }
            staticBmp?.recycle()
            runCatching { retriever?.release() }
        }

        codec.signalEndOfInputStream()
        drainEncoder(codec, muxer, info, true) { idx, started ->
            trackIndex = idx
            muxerStarted = started
        }
        codec.stop()
        codec.release()
        if (muxerStarted) muxer.stop()
        muxer.release()
        vaultManager.reloadData()
        outFile
    }.getOrNull()
}

private fun drainEncoder(
    codec: MediaCodec,
    muxer: MediaMuxer,
    info: MediaCodec.BufferInfo,
    endOfStream: Boolean,
    onTrackReady: (Int, Boolean) -> Unit
) {
    var trackIdx = -1
    var started = false
    while (true) {
        val status = codec.dequeueOutputBuffer(info, if (endOfStream) 10_000L else 0L)
        if (status == MediaCodec.INFO_TRY_AGAIN_LATER) {
            if (!endOfStream) break
        } else if (status == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
            trackIdx = muxer.addTrack(codec.outputFormat)
            muxer.start()
            started = true
            onTrackReady(trackIdx, true)
        } else if (status >= 0) {
            val data: ByteBuffer = codec.getOutputBuffer(status) ?: continue
            if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0) info.size = 0
            if (info.size > 0 && started) {
                data.position(info.offset)
                data.limit(info.offset + info.size)
                muxer.writeSampleData(trackIdx, data, info)
            }
            codec.releaseOutputBuffer(status, false)
            if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
        }
    }
}
