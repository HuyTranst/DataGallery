package com.huytranst.datagallery.ui.screens

import android.graphics.Bitmap
import android.media.MediaPlayer
import android.opengl.GLSurfaceView
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import com.huytranst.datagallery.data.AppSettings
import com.huytranst.datagallery.data.ThumbnailCache
import com.huytranst.datagallery.data.VaultManager
import com.huytranst.datagallery.models.MediaItem
import com.huytranst.datagallery.motion.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.math.abs
import kotlin.math.hypot

@Composable
fun SavedPhotoMotionPlayer(
    file: File,
    isActive: Boolean,
    isFullScreenFill: Boolean,
    vaultManager: VaultManager,
    settings: AppSettings,
    reloadToken: Int,
    onSingleTap: () -> Unit
) {
    val context = LocalContext.current
    var bmp by remember(file.absolutePath, reloadToken) { mutableStateOf<Bitmap?>(null) }
    var renderer by remember { mutableStateOf<MotionGlRenderer?>(null) }
    val motionMusicEnabled by settings.motionMusicEnabled.collectAsState()
    val motionMusicSingle by settings.selectedMotionMusicFilename.collectAsState()
    val motionMusicList by settings.selectedMotionMusicList.collectAsState()

    LaunchedEffect(file.absolutePath, reloadToken) {
        bmp = withContext(Dispatchers.IO) { ThumbnailCache.decodeSampledBitmap(file, 1500) }
    }

    // Nhạc nền Motion (hỗ trợ phát ngẫu nhiên tối đa 10 bài)
    var musicPlayer by remember { mutableStateOf<MediaPlayer?>(null) }
    var voicePlayer by remember { mutableStateOf<MediaPlayer?>(null) }

    fun playRandomTrack(tracks: List<String>, lastTrack: String? = null) {
        val valid = tracks.map { File(vaultManager.musicDirectory, it) }.filter { it.exists() }
        if (valid.isEmpty()) return
        val pool = if (valid.size > 1 && lastTrack != null) valid.filter { it.name != lastTrack } else valid
        val pick = (if (pool.isEmpty()) valid else pool).random()
        runCatching {
            musicPlayer?.stop(); musicPlayer?.release()
            musicPlayer = MediaPlayer().apply {
                setDataSource(pick.absolutePath)
                setOnCompletionListener {
                    if (valid.size == 1) {
                        seekTo(0); start()
                    } else {
                        playRandomTrack(tracks, pick.name)
                    }
                }
                prepare()
                start()
            }
        }
    }

    DisposableEffect(isActive, motionMusicEnabled, motionMusicSingle, motionMusicList, bmp) {
        val r = renderer
        if (isActive && r != null) {
            r.isPlaying = true
            r.startSensors()
            if (motionMusicEnabled) {
                val tracks = if (motionMusicList.isNotEmpty()) motionMusicList else if (motionMusicSingle.isNotBlank()) listOf(motionMusicSingle) else emptyList()
                if (tracks.isNotEmpty()) playRandomTrack(tracks)
            }
            val voiceName = r.settings.voiceFilename
            if (r.settings.enableLipSync && !voiceName.isNullOrBlank()) {
                val vf = File(vaultManager.voicesDirectory, voiceName)
                if (vf.exists()) {
                    runCatching {
                        voicePlayer = MediaPlayer().apply {
                            setDataSource(vf.absolutePath)
                            isLooping = true
                            prepare()
                            start()
                        }
                    }
                }
            }
        } else {
            r?.isPlaying = false
            r?.stopSensors()
            runCatching { musicPlayer?.stop(); musicPlayer?.release() }
            runCatching { voicePlayer?.stop(); voicePlayer?.release() }
            musicPlayer = null
            voicePlayer = null
        }
        onDispose {
            r?.isPlaying = false
            r?.stopSensors()
            runCatching { musicPlayer?.stop(); musicPlayer?.release() }
            runCatching { voicePlayer?.stop(); voicePlayer?.release() }
            musicPlayer = null
            voicePlayer = null
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Color.Black)
            .pointerInput(Unit) {
                detectTapGestures(onTap = { onSingleTap() })
            },
        contentAlignment = Alignment.Center
    ) {
        val b = bmp
        if (b != null) {
            val loadedPreset = remember(file.absolutePath, reloadToken) {
                MotionPresetStore.load(vaultManager, file)
            }
            val glRenderer = remember(b, loadedPreset) {
                MotionGlRenderer(context, b).apply {
                    if (loadedPreset != null) {
                        this.regions = loadedPreset.regions
                        this.settings = loadedPreset.settings
                        this.face = loadedPreset.face
                    }
                    isPlaying = isActive
                    renderer = this
                }
            }
            AndroidView(
                factory = { ctx ->
                    GLSurfaceView(ctx).apply {
                        setEGLContextClientVersion(3)
                        setRenderer(glRenderer)
                        renderMode = GLSurfaceView.RENDERMODE_CONTINUOUSLY
                    }
                },
                modifier = Modifier.fillMaxSize()
            )
        } else {
            CircularProgressIndicator(color = Color.White)
        }
    }
}

private enum class MotionTab(val title: String) {
    REGIONS("Vùng"),
    MOTION("Chuyển động"),
    FACE("Mặt & Tóc"),
    VFX("VFX")
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PhotoMotionScreen(
    item: MediaItem,
    vaultManager: VaultManager,
    appSettings: AppSettings,
    onSavedMotion: () -> Unit,
    onBack: () -> Unit
) {
    val context = LocalContext.current
    var bmp by remember { mutableStateOf<Bitmap?>(null) }
    var activeTab by remember { mutableStateOf(MotionTab.REGIONS) }
    var showOverlay by remember { mutableStateOf(true) }
    var renderer by remember { mutableStateOf<MotionGlRenderer?>(null) }

    var regions by remember {
        mutableStateOf(
            listOf(
                MotionRegionData(centerX = 0.36f, centerY = 0.50f),
                MotionRegionData(centerX = 0.64f, centerY = 0.50f)
            )
        )
    }
    var motionSettings by remember { mutableStateOf(MotionSettingsData()) }
    var faceData by remember { mutableStateOf(FaceFeatureData()) }
    var selectedRegionIdx by remember { mutableIntStateOf(0) }
    var showVoiceDialog by remember { mutableStateOf(false) }
    var toastMsg by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(item.path) {
        val loaded = withContext(Dispatchers.IO) { ThumbnailCache.decodeSampledBitmap(item.file, 1500) }
        bmp = loaded
        MotionPresetStore.load(vaultManager, item.file)?.let { preset ->
            regions = preset.regions
            motionSettings = preset.settings
            faceData = preset.face
        }
    }

    LaunchedEffect(regions, motionSettings, faceData, renderer) {
        renderer?.let { r ->
            r.regions = regions
            r.settings = motionSettings
            r.face = faceData
        }
    }

    DisposableEffect(renderer) {
        renderer?.startSensors()
        onDispose { renderer?.stopSensors() }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.Default.Close, contentDescription = "Đóng", tint = Color.White)
                    }
                },
                title = { Text("Motion Studio", fontWeight = FontWeight.Bold) },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Black, titleContentColor = Color.White),
                actions = {
                    IconButton(onClick = { showOverlay = !showOverlay }) {
                        Icon(if (showOverlay) Icons.Default.Visibility else Icons.Default.VisibilityOff, contentDescription = "Ẩn/Hiện khung", tint = Color.White)
                    }
                    Button(
                        onClick = {
                            MotionPresetStore.save(
                                vaultManager,
                                item.file,
                                MotionPresetPayload(regions, motionSettings, faceData)
                            )
                            onSavedMotion()
                            toastMsg = "Đã lưu cấu hình Motion cho ảnh này."
                        },
                        colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF00C2FF), contentColor = Color.Black)
                    ) {
                        Text("Save", fontWeight = FontWeight.Bold)
                    }
                }
            )
        },
        containerColor = Color.Black
    ) { padding ->
        Column(modifier = Modifier.fillMaxSize().padding(padding)) {
            // Canvas + Overlay
            Box(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .pointerInput(Unit) {
                        detectDragGestures { change, drag ->
                            change.consume()
                            val nx = (change.position.x / size.width.coerceAtLeast(1)).coerceIn(0f, 1f)
                            val ny = (change.position.y / size.height.coerceAtLeast(1)).coerceIn(0f, 1f)
                            val dx = drag.x / size.width.coerceAtLeast(1)
                            val dy = drag.y / size.height.coerceAtLeast(1)

                            // Kiểm tra kéo Vùng thở trước nếu đang bật
                            if (motionSettings.enableBreathing && !motionSettings.breathingDeleted &&
                                hypot(nx - motionSettings.breathingCenterX, ny - motionSettings.breathingCenterY) < 0.14f
                            ) {
                                motionSettings = motionSettings.copy(
                                    breathingCenterX = (motionSettings.breathingCenterX + dx).coerceIn(0.05f, 0.95f),
                                    breathingCenterY = (motionSettings.breathingCenterY + dy).coerceIn(0.05f, 0.95f)
                                )
                                return@detectDragGestures
                            }

                            // Kiểm tra kéo 4 góc vùng thở
                            if (motionSettings.enableBreathing && !motionSettings.breathingDeleted) {
                                val hw = motionSettings.breathingWidth * 0.5f
                                val hh = motionSettings.breathingHeight * 0.5f
                                val nearCorner = abs(abs(nx - motionSettings.breathingCenterX) - hw) < 0.06f &&
                                    abs(abs(ny - motionSettings.breathingCenterY) - hh) < 0.06f
                                if (nearCorner) {
                                    motionSettings = motionSettings.copy(
                                        breathingWidth = (abs(nx - motionSettings.breathingCenterX) * 2f).coerceIn(0.08f, 0.85f),
                                        breathingHeight = (abs(ny - motionSettings.breathingCenterY) * 2f).coerceIn(0.08f, 0.85f)
                                    )
                                    return@detectDragGestures
                                }
                            }

                            // Kéo vòng tròn Motion
                            val hitIdx = regions.indexOfFirst {
                                hypot(nx - it.centerX, ny - it.centerY) < maxOf(it.radiusX, it.radiusY) * 1.2f
                            }
                            if (hitIdx >= 0) {
                                selectedRegionIdx = hitIdx
                                val list = regions.toMutableList()
                                val r = list[hitIdx]
                                list[hitIdx] = r.copy(
                                    centerX = (r.centerX + dx).coerceIn(0.05f, 0.95f),
                                    centerY = (r.centerY + dy).coerceIn(0.05f, 0.95f)
                                )
                                regions = list
                            }
                        }
                    }
            ) {
                val b = bmp
                if (b != null) {
                    val glRenderer = remember(b) {
                        MotionGlRenderer(context, b).apply {
                            this.regions = regions
                            this.settings = motionSettings
                            this.face = faceData
                            detectFace { detected -> faceData = detected }
                            renderer = this
                        }
                    }
                    AndroidView(
                        factory = { ctx ->
                            GLSurfaceView(ctx).apply {
                                setEGLContextClientVersion(3)
                                setRenderer(glRenderer)
                                renderMode = GLSurfaceView.RENDERMODE_CONTINUOUSLY
                            }
                        },
                        modifier = Modifier.fillMaxSize()
                    )
                }

                if (showOverlay) {
                    Canvas(modifier = Modifier.fillMaxSize()) {
                        regions.forEachIndexed { idx, r ->
                            val isSel = idx == selectedRegionIdx
                            drawOval(
                                color = if (isSel) Color.Cyan else Color.White.copy(alpha = 0.7f),
                                topLeft = Offset((r.centerX - r.radiusX) * size.width, (r.centerY - r.radiusY) * size.height),
                                size = Size(r.radiusX * 2 * size.width, r.radiusY * 2 * size.height),
                                style = Stroke(width = if (isSel) 2.5.dp.toPx() else 1.5.dp.toPx())
                            )
                        }
                        if (motionSettings.enableBreathing && !motionSettings.breathingDeleted) {
                            val bx = motionSettings.breathingCenterX * size.width
                            val by = motionSettings.breathingCenterY * size.height
                            val bw = motionSettings.breathingWidth * size.width
                            val bh = motionSettings.breathingHeight * size.height
                            drawOval(
                                color = Color(0xFF4ADE80),
                                topLeft = Offset(bx - bw * 0.5f, by - bh * 0.5f),
                                size = Size(bw, bh),
                                style = Stroke(
                                    width = 2.dp.toPx(),
                                    pathEffect = PathEffect.dashPathEffect(floatArrayOf(12f, 8f), 0f)
                                )
                            )
                            drawCircle(Color(0xFF4ADE80), radius = 7.dp.toPx(), center = Offset(bx, by))
                        }
                    }
                }
            }

            // Bottom Dock
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(Color(0xFF141414))
                    .padding(10.dp)
            ) {
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    MotionTab.entries.forEach { tab ->
                        FilterChip(
                            selected = activeTab == tab,
                            onClick = { activeTab = tab },
                            label = { Text(tab.title, fontSize = 11.sp) },
                            modifier = Modifier.weight(1f)
                        )
                    }
                }

                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(190.dp)
                        .verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(6.dp)
                ) {
                    when (activeTab) {
                        MotionTab.REGIONS -> {
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                Button(onClick = {
                                    if (regions.size < 8) {
                                        regions = regions + MotionRegionData(centerX = 0.5f, centerY = 0.5f)
                                        selectedRegionIdx = regions.lastIndex
                                    }
                                }) { Text("+ Vòng tròn") }
                                OutlinedButton(
                                    enabled = regions.size > 1,
                                    onClick = {
                                        val list = regions.toMutableList()
                                        if (selectedRegionIdx in list.indices) list.removeAt(selectedRegionIdx)
                                        regions = list
                                        selectedRegionIdx = 0
                                    }
                                ) { Text("Xóa vùng") }
                            }
                            EditorSlider("Độ đàn hồi", motionSettings.elasticity, 0.05f..0.95f) {
                                motionSettings = motionSettings.copy(elasticity = it)
                            }
                            EditorSlider("Độ mượt viền", motionSettings.softness, 0.1f..1.0f) {
                                motionSettings = motionSettings.copy(softness = it)
                            }
                        }
                        MotionTab.MOTION -> {
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                listOf(0 to "Lắc ĐT", 1 to "Tự động", 2 to "Kết hợp").forEach { (mode, label) ->
                                    FilterChip(
                                        selected = motionSettings.driveMode == mode,
                                        onClick = { motionSettings = motionSettings.copy(driveMode = mode) },
                                        label = { Text(label, fontSize = 12.sp) }
                                    )
                                }
                            }
                            EditorSlider("Rung nhiều/ít", motionSettings.intensity, 0.2f..3.0f) {
                                motionSettings = motionSettings.copy(intensity = it)
                            }
                            EditorSlider("Nhanh/chậm", motionSettings.speed, 0.25f..3.0f) {
                                motionSettings = motionSettings.copy(speed = it)
                            }
                        }
                        MotionTab.FACE -> {
                            val allOn = motionSettings.enableBlink && motionSettings.enableSmile && motionSettings.enableBreathing && motionSettings.enableWind
                            Button(
                                onClick = {
                                    val t = !allOn
                                    motionSettings = motionSettings.copy(
                                        enableBlink = t, enableSmile = t, enableBreathing = t, enableWind = t
                                    )
                                },
                                colors = ButtonDefaults.buttonColors(containerColor = if (allOn) Color.Gray else Color.Cyan, contentColor = Color.Black)
                            ) { Text(if (allOn) "Tắt tất cả" else "Bật tất cả (Mắt+Cười+Thở+Tóc)", fontWeight = FontWeight.Bold) }

                            MotionSwitch("Chớp mắt tự nhiên", motionSettings.enableBlink) {
                                motionSettings = motionSettings.copy(enableBlink = it)
                            }
                            MotionSwitch("Mỉm cười nhẹ", motionSettings.enableSmile) {
                                motionSettings = motionSettings.copy(enableSmile = it)
                            }
                            MotionSwitch("Nhịp thở (Cổ → Ngực)", motionSettings.enableBreathing) {
                                motionSettings = motionSettings.copy(enableBreathing = it)
                            }
                            if (motionSettings.enableBreathing) {
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    if (motionSettings.breathingDeleted) {
                                        Button(onClick = { motionSettings = motionSettings.copy(breathingDeleted = false) }) { Text("Tạo lại vòng thở") }
                                    } else {
                                        OutlinedButton(onClick = { motionSettings = motionSettings.copy(breathingDeleted = true) }) { Text("Xóa vùng thở") }
                                    }
                                }
                            }
                            MotionSwitch("Xoay đầu nhẹ theo chu kỳ", motionSettings.enableHeadTurn) {
                                motionSettings = motionSettings.copy(enableHeadTurn = it)
                            }
                            MotionSwitch("Nhép miệng theo giọng nói (TTS)", motionSettings.enableLipSync) {
                                motionSettings = motionSettings.copy(enableLipSync = it)
                            }
                            if (motionSettings.enableLipSync) {
                                TextButton(onClick = { showVoiceDialog = true }) {
                                    Text(motionSettings.voiceFilename ?: "Chọn file giọng nói (TTS)...", color = Color.Cyan)
                                }
                            }
                            MotionSwitch("VFX Tóc con bay nhẹ", motionSettings.enableWind) {
                                motionSettings = motionSettings.copy(enableWind = it)
                            }
                            if (motionSettings.enableWind) {
                                EditorSlider("Độ mạnh gió", motionSettings.windIntensity, 0.1f..3.0f) {
                                    motionSettings = motionSettings.copy(windIntensity = it)
                                }
                            }
                        }
                        MotionTab.VFX -> {
                            MotionSwitch("Khói sương mù sân khấu", motionSettings.vfxFog) {
                                motionSettings = motionSettings.copy(vfxFog = it)
                            }
                            MotionSwitch("Lá rơi (Lá thật)", motionSettings.vfxLeaves) {
                                motionSettings = motionSettings.copy(vfxLeaves = it)
                            }
                            MotionSwitch("Nắng & Mây bay", motionSettings.vfxSunClouds) {
                                motionSettings = motionSettings.copy(vfxSunClouds = it)
                            }
                            MotionSwitch("Flash phóng viên", motionSettings.vfxFlash) {
                                motionSettings = motionSettings.copy(vfxFlash = it)
                            }
                            MotionSwitch("Tuyết rơi", motionSettings.vfxSnow) {
                                motionSettings = motionSettings.copy(vfxSnow = it)
                            }
                            MotionSwitch("Mưa rơi", motionSettings.vfxRain) {
                                motionSettings = motionSettings.copy(vfxRain = it)
                            }
                            MotionSwitch("Pháo hoa giấy sân khấu", motionSettings.vfxFireworks) {
                                motionSettings = motionSettings.copy(vfxFireworks = it)
                            }
                        }
                    }
                }
            }
        }
    }

    if (showVoiceDialog) {
        val voices by vaultManager.voiceFiles.collectAsState()
        AlertDialog(
            onDismissRequest = { showVoiceDialog = false },
            title = { Text("Chọn giọng nói nhép miệng") },
            text = {
                Column {
                    if (voices.isEmpty()) Text("Chưa có file giọng nói. Hãy tạo ở Cài đặt.")
                    voices.forEach { vf ->
                        TextButton(onClick = {
                            motionSettings = motionSettings.copy(voiceFilename = vf.name)
                            showVoiceDialog = false
                        }) { Text(vf.name) }
                    }
                }
            },
            confirmButton = {},
            dismissButton = { TextButton(onClick = { showVoiceDialog = false }) { Text("Đóng") } }
        )
    }

    toastMsg?.let { msg ->
        AlertDialog(
            onDismissRequest = { toastMsg = null },
            title = { Text("Thông báo") },
            text = { Text(msg) },
            confirmButton = { TextButton(onClick = { toastMsg = null }) { Text("OK") } }
        )
    }
}

@Composable
private fun MotionSwitch(title: String, checked: Boolean, onCheckedChange: (Boolean) -> Unit) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(title, color = Color.White, fontSize = 13.sp)
        Switch(checked = checked, onCheckedChange = onCheckedChange)
    }
}
