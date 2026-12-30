package com.huytranst.datagallery.ui.screens

import android.graphics.Bitmap
import android.media.*
import android.net.Uri
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.common.MediaItem as ExoMediaItem
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import com.huytranst.datagallery.data.AppSettings
import com.huytranst.datagallery.data.VaultManager
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.util.Locale

@Composable
fun VideoPlayerScreen(
    file: File,
    albumName: String?,
    isActive: Boolean,
    isFullScreenFill: Boolean,
    showControls: Boolean,
    vaultManager: VaultManager,
    settings: AppSettings,
    onToggleControls: () -> Unit,
    onToggleFull: () -> Unit,
    onVideoFinished: () -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    val duckOriginalVol by settings.videoDuckOriginalVolume.collectAsState()
    val overlayVolSetting by settings.videoOverlayVolume.collectAsState()
    val designatedMusic by settings.selectedMusicFilename.collectAsState()

    var isPlaying by remember { mutableStateOf(false) }
    var isLooping by remember { mutableStateOf(false) }
    var isReverseMode by remember { mutableStateOf(false) }
    var playbackSpeed by remember { mutableFloatStateOf(1.0f) }
    var currentPosMs by remember { mutableLongStateOf(0L) }
    var durationMs by remember { mutableLongStateOf(1L) }

    // Zoom & pan giữ cố định kể cả khi tua ngược
    var scale by remember { mutableFloatStateOf(1f) }
    var offsetX by remember { mutableFloatStateOf(0f) }
    var offsetY by remember { mutableFloatStateOf(0f) }

    // Âm lượng 2 thanh trượt
    var showVolumeSheet by remember { mutableStateOf(false) }
    var originalVolume by remember { mutableFloatStateOf(1.0f) }
    var overlayVolume by remember(overlayVolSetting) { mutableFloatStateOf(overlayVolSetting) }

    // Giọng nói / Nhạc kèm
    var showVoiceDialog by remember { mutableStateOf(false) }
    var voiceText by remember { mutableStateOf("") }
    var activeVoiceFile by remember { mutableStateOf<File?>(null) }
    var voicePlayer by remember { mutableStateOf<MediaPlayer?>(null) }
    var reverseFrameBmp by remember { mutableStateOf<Bitmap?>(null) }
    var statusMessage by remember { mutableStateOf<String?>(null) }

    val exoPlayer = remember(file.absolutePath) {
        ExoPlayer.Builder(context).build().apply {
            setMediaItem(ExoMediaItem.fromUri(Uri.fromFile(file)))
            prepare()
        }
    }

    // Đồng bộ âm lượng gốc (60% khi phát kèm giọng nói/nhạc, 100% khi không phát kèm)
    LaunchedEffect(activeVoiceFile, isReverseMode, originalVolume, overlayVolume, isPlaying, isActive) {
        val hasOverlay = activeVoiceFile != null || (isReverseMode && designatedMusic.isNotBlank())
        val effectiveOrig = if (isReverseMode) 0f else if (hasOverlay) duckOriginalVol * originalVolume else originalVolume
        exoPlayer.volume = effectiveOrig.coerceIn(0f, 1f)
        voicePlayer?.setVolume(overlayVolume, overlayVolume)
        if (!isActive || !isPlaying) {
            runCatching { if (voicePlayer?.isPlaying == true) voicePlayer?.pause() }
        } else if (hasOverlay) {
            val targetAudio = when {
                isReverseMode && designatedMusic.isNotBlank() -> File(vaultManager.musicDirectory, designatedMusic)
                activeVoiceFile != null -> activeVoiceFile
                else -> null
            }
            if (targetAudio != null && targetAudio.exists()) {
                if (voicePlayer == null) {
                    runCatching {
                        voicePlayer = MediaPlayer().apply {
                            setDataSource(targetAudio.absolutePath)
                            isLooping = true
                            setVolume(overlayVolume, overlayVolume)
                            prepare()
                            start()
                        }
                    }
                } else {
                    runCatching { if (voicePlayer?.isPlaying == false) voicePlayer?.start() }
                }
            }
        }
    }

    DisposableEffect(exoPlayer) {
        val listener = object : Player.Listener {
            override fun onPlaybackStateChanged(playbackState: Int) {
                if (playbackState == Player.STATE_READY) {
                    durationMs = exoPlayer.duration.coerceAtLeast(1L)
                } else if (playbackState == Player.STATE_ENDED) {
                    if (isReverseMode) {
                        // Bắt đầu tua ngược mượt
                        isPlaying = true
                    } else if (isLooping) {
                        exoPlayer.seekTo(0)
                        exoPlayer.play()
                    } else {
                        isPlaying = false
                        onVideoFinished()
                    }
                }
            }
        }
        exoPlayer.addListener(listener)
        onDispose {
            exoPlayer.removeListener(listener)
            exoPlayer.release()
            runCatching { voicePlayer?.stop(); voicePlayer?.release() }
            voicePlayer = null
        }
    }

    LaunchedEffect(isActive) {
        if (isActive) {
            exoPlayer.playWhenReady = true
            exoPlayer.play()
            isPlaying = true
        } else {
            exoPlayer.pause()
            isPlaying = false
            runCatching { if (voicePlayer?.isPlaying == true) voicePlayer?.pause() }
        }
    }

    LaunchedEffect(playbackSpeed) {
        exoPlayer.playbackParameters = PlaybackParameters(playbackSpeed)
    }

    // Cập nhật vị trí hoặc chạy tua ngược frame-by-frame
    LaunchedEffect(isActive, isPlaying, isReverseMode, playbackSpeed) {
        val retriever = if (isReverseMode) MediaMetadataRetriever().apply {
            runCatching { setDataSource(file.absolutePath) }
        } else null

        try {
            while (isActive && isPlaying) {
                if (isReverseMode && retriever != null) {
                    val stepMs = (55 * playbackSpeed).toLong().coerceAtLeast(25L)
                    currentPosMs = (currentPosMs - stepMs).coerceAtLeast(0L)
                    val frame = withContext(Dispatchers.IO) {
                        runCatching {
                            retriever.getFrameAtTime(currentPosMs * 1000L, MediaMetadataRetriever.OPTION_CLOSEST)
                        }.getOrNull()
                    }
                    if (frame != null) reverseFrameBmp = frame
                    if (currentPosMs <= 0L) {
                        // Hết tua ngược -> chuyển sang phát xuôi lại để tạo vòng lặp mượt
                        isReverseMode = false
                        exoPlayer.seekTo(0)
                        exoPlayer.play()
                    }
                    delay(45L)
                } else {
                    reverseFrameBmp = null
                    currentPosMs = exoPlayer.currentPosition.coerceAtLeast(0L)
                    delay(120L)
                }
            }
        } finally {
            runCatching { retriever?.release() }
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Color.Black)
            .pointerInput(Unit) {
                detectTapGestures(onTap = { onToggleControls() })
            }
            .pointerInput(Unit) {
                detectTransformGestures { _, pan, zoom, _ ->
                    val newScale = (scale * zoom).coerceIn(1f, 5f)
                    scale = newScale
                    if (newScale > 1f) {
                        offsetX += pan.x
                        offsetY += pan.y
                    } else {
                        offsetX = 0f; offsetY = 0f
                    }
                }
            }
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .graphicsLayer(
                    scaleX = scale,
                    scaleY = scale,
                    translationX = offsetX,
                    translationY = offsetY
                ),
            contentAlignment = Alignment.Center
        ) {
            if (isReverseMode && reverseFrameBmp != null) {
                Image(
                    bitmap = reverseFrameBmp!!.asImageBitmap(),
                    contentDescription = null,
                    modifier = Modifier.fillMaxSize()
                )
            } else {
                AndroidView(
                    factory = { ctx ->
                        PlayerView(ctx).apply {
                            player = exoPlayer
                            useController = false
                            resizeMode = if (isFullScreenFill) {
                                AspectRatioFrameLayout.RESIZE_MODE_ZOOM
                            } else {
                                AspectRatioFrameLayout.RESIZE_MODE_FIT
                            }
                        }
                    },
                    update = { pv ->
                        pv.resizeMode = if (isFullScreenFill) {
                            AspectRatioFrameLayout.RESIZE_MODE_ZOOM
                        } else {
                            AspectRatioFrameLayout.RESIZE_MODE_FIT
                        }
                    },
                    modifier = Modifier.fillMaxSize()
                )
            }
        }

        // Nút tải Frame (Extract Picture) nhỏ gọn dưới dấu ... bên phải khi tạm dừng
        if (!isPlaying && showControls) {
            IconButton(
                onClick = {
                    scope.launch {
                        val saved = extractCurrentFrameToAlbum(file, albumName, currentPosMs, vaultManager)
                        statusMessage = if (saved != null) "Đã lưu ảnh: ${saved.name}" else "Không thể trích xuất khung hình."
                    }
                },
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .statusBarsPadding()
                    .padding(top = 56.dp, end = 12.dp)
                    .size(40.dp)
                    .clip(CircleShape)
                    .background(Color.Black.copy(alpha = 0.65f))
            ) {
                Icon(Icons.Default.Download, contentDescription = "Lưu Picture", tint = Color.Cyan)
            }
        }

        if (showControls) {
            Column(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .background(Color.Black.copy(alpha = 0.72f))
                    .padding(horizontal = 12.dp, vertical = 10.dp)
            ) {
                Slider(
                    value = currentPosMs.toFloat().coerceIn(0f, durationMs.toFloat()),
                    onValueChange = { pos ->
                        currentPosMs = pos.toLong()
                        exoPlayer.seekTo(currentPosMs)
                    },
                    valueRange = 0f..durationMs.toFloat().coerceAtLeast(1f)
                )

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    IconButton(onClick = {
                        if (isPlaying) {
                            exoPlayer.pause()
                            isPlaying = false
                        } else {
                            exoPlayer.play()
                            isPlaying = true
                        }
                    }) {
                        Icon(
                            if (isPlaying) Icons.Default.Pause else Icons.Default.PlayArrow,
                            contentDescription = "Play/Pause",
                            tint = Color.White
                        )
                    }

                    TextButton(onClick = {
                        val speeds = listOf(0.5f, 1.0f, 1.25f, 1.5f, 2.0f, 3.0f)
                        val nextIdx = (speeds.indexOf(playbackSpeed) + 1) % speeds.size
                        playbackSpeed = speeds[nextIdx]
                    }) {
                        Text("${playbackSpeed}x", color = Color.Cyan, fontWeight = FontWeight.Bold)
                    }

                    IconButton(onClick = { isLooping = !isLooping }) {
                        Icon(Icons.Default.Repeat, contentDescription = "Loop", tint = if (isLooping) Color.Cyan else Color.White)
                    }

                    IconButton(onClick = {
                        isReverseMode = !isReverseMode
                        if (isReverseMode) {
                            exoPlayer.pause()
                            isPlaying = true
                        }
                    }) {
                        Icon(Icons.Default.FastRewind, contentDescription = "Tua ngược", tint = if (isReverseMode) Color(0xFFFF9F0A) else Color.White)
                    }

                    IconButton(onClick = { showVolumeSheet = true }) {
                        Icon(Icons.Default.VolumeUp, contentDescription = "Âm lượng", tint = Color.White)
                    }

                    IconButton(onClick = { showVoiceDialog = true }) {
                        Icon(Icons.Default.RecordVoiceOver, contentDescription = "Giọng nói", tint = if (activeVoiceFile != null) Color.Cyan else Color.White)
                    }

                    IconButton(onClick = {
                        scope.launch {
                            val extracted = extractMusicFromVideo(file, vaultManager)
                            statusMessage = if (extracted != null) "Đã tách nhạc: ${extracted.name}" else "Video không có track âm thanh."
                        }
                    }) {
                        Icon(Icons.Default.LibraryMusic, contentDescription = "Extract Music", tint = Color(0xFFFF9F0A))
                    }

                    IconButton(onClick = onToggleFull) {
                        Icon(Icons.Default.FitScreen, contentDescription = "Full", tint = if (isFullScreenFill) Color.Cyan else Color.White)
                    }
                }
            }
        }
    }

    if (showVolumeSheet) {
        AlertDialog(
            onDismissRequest = { showVolumeSheet = false },
            title = { Text("Điều chỉnh âm lượng") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("Âm thanh gốc video: ${(originalVolume * 100).toInt()}%")
                    Slider(value = originalVolume, onValueChange = { originalVolume = it }, valueRange = 0f..1f)
                    Text("Âm thanh Giọng nói AI / Nhạc kèm: ${(overlayVolume * 100).toInt()}%")
                    Slider(value = overlayVolume, onValueChange = { overlayVolume = it }, valueRange = 0f..1f)
                }
            },
            confirmButton = {
                TextButton(onClick = { showVolumeSheet = false }) { Text("Đóng") }
            }
        )
    }

    if (showVoiceDialog) {
        val voiceFiles by vaultManager.voiceFiles.collectAsState()
        AlertDialog(
            onDismissRequest = { showVoiceDialog = false },
            title = { Text("Thêm giọng nói cho Video") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(
                        value = voiceText,
                        onValueChange = { voiceText = it },
                        label = { Text("Nhập văn bản chuyển thành giọng nói") },
                        maxLines = 3
                    )
                    Button(
                        onClick = {
                            if (voiceText.isNotBlank()) {
                                scope.launch {
                                    val out = synthesizeTtsToFile(context, voiceText, vaultManager.voicesDirectory)
                                    if (out != null) {
                                        vaultManager.reloadData()
                                        runCatching { voicePlayer?.stop(); voicePlayer?.release() }
                                        voicePlayer = null
                                        activeVoiceFile = out
                                        showVoiceDialog = false
                                    }
                                }
                            }
                        },
                        modifier = Modifier.fillMaxWidth()
                    ) { Text("Tạo giọng nói & Phát kèm") }

                    if (voiceFiles.isNotEmpty()) {
                        Text("Hoặc chọn giọng AI đã lưu:", fontSize = 12.sp, color = Color.Gray)
                        voiceFiles.take(4).forEach { vf ->
                            TextButton(onClick = {
                                runCatching { voicePlayer?.stop(); voicePlayer?.release() }
                                voicePlayer = null
                                activeVoiceFile = vf
                                showVoiceDialog = false
                            }) {
                                Text(vf.name, maxLines = 1)
                            }
                        }
                    }
                    if (activeVoiceFile != null) {
                        TextButton(onClick = {
                            runCatching { voicePlayer?.stop(); voicePlayer?.release() }
                            voicePlayer = null
                            activeVoiceFile = null
                            showVoiceDialog = false
                        }) {
                            Text("Tắt giọng nói kèm", color = Color.Red)
                        }
                    }
                }
            },
            confirmButton = {},
            dismissButton = { TextButton(onClick = { showVoiceDialog = false }) { Text("Đóng") } }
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

private suspend fun extractCurrentFrameToAlbum(
    videoFile: File,
    albumName: String?,
    posMs: Long,
    vaultManager: VaultManager
): File? = withContext(Dispatchers.IO) {
    val retriever = MediaMetadataRetriever()
    return@withContext try {
        retriever.setDataSource(videoFile.absolutePath)
        val bmp = retriever.getFrameAtTime(posMs * 1000L, MediaMetadataRetriever.OPTION_CLOSEST)
            ?: return@withContext null
        val dir = if (!albumName.isNullOrBlank()) File(vaultManager.vaultDirectory, albumName) else vaultManager.vaultDirectory
        if (!dir.exists()) dir.mkdirs()
        var idx = 1
        var dest: File
        do {
            dest = File(dir, "${videoFile.nameWithoutExtension}_extract_%04d.jpg".format(idx))
            idx++
        } while (dest.exists())
        FileOutputStream(dest).use { fos -> bmp.compress(Bitmap.CompressFormat.JPEG, 94, fos) }
        bmp.recycle()
        vaultManager.reloadData()
        dest
    } catch (_: Throwable) {
        null
    } finally {
        runCatching { retriever.release() }
    }
}

private suspend fun extractMusicFromVideo(videoFile: File, vaultManager: VaultManager): File? = withContext(Dispatchers.IO) {
    val extractor = MediaExtractor()
    return@withContext try {
        extractor.setDataSource(videoFile.absolutePath)
        var audioTrackIdx = -1
        var audioFormat: MediaFormat? = null
        for (i in 0 until extractor.trackCount) {
            val fmt = extractor.getTrackFormat(i)
            val mime = fmt.getString(MediaFormat.KEY_MIME) ?: ""
            if (mime.startsWith("audio/")) {
                audioTrackIdx = i
                audioFormat = fmt
                break
            }
        }
        if (audioTrackIdx < 0 || audioFormat == null) return@withContext null

        val dest = vaultManager.uniqueDestinationFile(vaultManager.musicDirectory, "${videoFile.nameWithoutExtension}_music.m4a")
        val muxer = MediaMuxer(dest.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        val outTrack = muxer.addTrack(audioFormat)
        muxer.start()

        extractor.selectTrack(audioTrackIdx)
        val buf = ByteBuffer.allocate(512 * 1024)
        val info = MediaCodec.BufferInfo()
        while (true) {
            val sampleSize = extractor.readSampleData(buf, 0)
            if (sampleSize < 0) break
            info.offset = 0
            info.size = sampleSize
            info.presentationTimeUs = extractor.sampleTime
            info.flags = extractor.sampleFlags
            muxer.writeSampleData(outTrack, buf, info)
            extractor.advance()
        }
        muxer.stop()
        muxer.release()
        vaultManager.reloadData()
        dest
    } catch (_: Throwable) {
        null
    } finally {
        runCatching { extractor.release() }
    }
}

suspend fun synthesizeTtsToFile(
    context: android.content.Context,
    text: String,
    outputDir: File
): File? = kotlinx.coroutines.suspendCancellableCoroutine { cont ->
    if (!outputDir.exists()) outputDir.mkdirs()
    val dest = File(outputDir, "voice_${System.currentTimeMillis()}.wav")
    var tts: TextToSpeech? = null
    tts = TextToSpeech(context) { status ->
        if (status == TextToSpeech.SUCCESS) {
            tts?.language = Locale("vi", "VN")
            tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                override fun onStart(utteranceId: String?) {}
                override fun onDone(utteranceId: String?) {
                    runCatching { tts?.shutdown() }
                    if (cont.isActive) cont.resume(if (dest.exists()) dest else null) {}
                }
                override fun onError(utteranceId: String?) {
                    runCatching { tts?.shutdown() }
                    if (cont.isActive) cont.resume(null) {}
                }
            })
            tts?.synthesizeToFile(text, null, dest, "tts_gen")
        } else {
            runCatching { tts?.shutdown() }
            if (cont.isActive) cont.resume(null) {}
        }
    }
}
