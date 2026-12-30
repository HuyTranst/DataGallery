package com.huytranst.datagallery.ui.screens

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaPlayer
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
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
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import com.huytranst.datagallery.data.AppSettings
import com.huytranst.datagallery.data.ThumbnailCache
import com.huytranst.datagallery.data.VaultManager
import com.huytranst.datagallery.models.MediaItem
import com.huytranst.datagallery.models.MediaType
import com.huytranst.datagallery.motion.MotionPresetStore
import com.huytranst.datagallery.ui.components.FloatingSocialButton
import com.huytranst.datagallery.ui.components.MoveToAlbumDialog
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.io.File

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun MediaViewerScreen(
    initialItems: List<MediaItem>,
    initialIndex: Int,
    vaultManager: VaultManager,
    settings: AppSettings,
    reloadToken: Int,
    onBack: () -> Unit,
    onOpenImageEditor: (MediaItem) -> Unit,
    onOpenPhotoMotion: (MediaItem) -> Unit
) {
    var items by remember { mutableStateOf(initialItems) }
    val allItems by vaultManager.allItems.collectAsState()
    val albums by vaultManager.albums.collectAsState()
    val defaultFull by settings.defaultImageFullMode.collectAsState()
    val slideshowInterval by settings.slideshowInterval.collectAsState()
    val slideshowMusic by settings.selectedSlideshowMusicFilename.collectAsState()
    val motionMusicEnabled by settings.motionMusicEnabled.collectAsState()
    val motionMusicSingle by settings.selectedMotionMusicFilename.collectAsState()
    val motionMusicList by settings.selectedMotionMusicList.collectAsState()

    val pagerState = rememberPagerState(
        initialPage = initialIndex.coerceIn(0, (items.size - 1).coerceAtLeast(0)),
        pageCount = { items.size }
    )
    var showControls by remember { mutableStateOf(true) }
    var isFullScreenFill by remember(defaultFull) { mutableStateOf(defaultFull) }
    var isSlideshowRunning by remember { mutableStateOf(false) }
    var isMotionPlaybackEnabled by remember { mutableStateOf(true) }
    var showSlideshowSheet by remember { mutableStateOf(false) }
    var showMoveDialog by remember { mutableStateOf(false) }
    var showExportDialog by remember { mutableStateOf(false) }
    var toastMsg by remember { mutableStateOf<String?>(null) }

    val scope = rememberCoroutineScope()
    val context = LocalContext.current

    // Cập nhật danh sách nếu có file mới tạo (extract frame, edit...)
    LaunchedEffect(allItems, reloadToken) {
        val currentPaths = items.map { it.path }.toSet()
        val refreshed = items.mapNotNull { old ->
            allItems.firstOrNull { it.path == old.path } ?: if (old.file.exists()) old else null
        }
        if (refreshed.size != items.size || reloadToken > 0) {
            items = refreshed
        }
        if (items.isEmpty()) onBack()
    }

    val currentItem = items.getOrNull(pagerState.currentPage)

    // Slideshow tự chuyển ảnh + phát nhạc nền
    var slideshowPlayer by remember { mutableStateOf<MediaPlayer?>(null) }
    DisposableEffect(Unit) {
        onDispose {
            runCatching { slideshowPlayer?.stop(); slideshowPlayer?.release() }
            slideshowPlayer = null
        }
    }

    LaunchedEffect(isSlideshowRunning, pagerState.currentPage, items.size, slideshowInterval) {
        if (isSlideshowRunning && currentItem?.type == MediaType.IMAGE && items.size > 1) {
            if (slideshowMusic.isNotBlank() && slideshowPlayer == null) {
                val f = File(vaultManager.musicDirectory, slideshowMusic)
                if (f.exists()) {
                    runCatching {
                        slideshowPlayer = MediaPlayer().apply {
                            setDataSource(f.absolutePath)
                            isLooping = true
                            prepare()
                            start()
                        }
                    }
                }
            }
            delay((slideshowInterval * 1000).toLong().coerceAtLeast(1000L))
            val next = (pagerState.currentPage + 1) % items.size
            pagerState.animateScrollToPage(next)
        } else {
            runCatching { slideshowPlayer?.stop(); slideshowPlayer?.release() }
            slideshowPlayer = null
        }
    }

    Box(modifier = Modifier.fillMaxSize().background(Color.Black)) {
        HorizontalPager(
            state = pagerState,
            modifier = Modifier.fillMaxSize()
        ) { page ->
            val item = items[page]
            val isActive = (page == pagerState.currentPage)
            when (item.type) {
                MediaType.IMAGE -> {
                    val hasMotion = MotionPresetStore.hasPreset(vaultManager, item.file)
                    if (isMotionPlaybackEnabled && hasMotion) {
                        SavedPhotoMotionPlayer(
                            file = item.file,
                            isActive = isActive,
                            isFullScreenFill = isFullScreenFill,
                            vaultManager = vaultManager,
                            settings = settings,
                            reloadToken = reloadToken,
                            onSingleTap = { showControls = !showControls }
                        )
                    } else {
                        ZoomableImageViewer(
                            file = item.file,
                            isFullScreenFill = isFullScreenFill,
                            reloadToken = reloadToken,
                            onSingleTap = { showControls = !showControls }
                        )
                    }
                }
                MediaType.VIDEO -> {
                    VideoPlayerScreen(
                        file = item.file,
                        albumName = item.albumName,
                        isActive = isActive,
                        isFullScreenFill = isFullScreenFill,
                        showControls = showControls,
                        vaultManager = vaultManager,
                        settings = settings,
                        onToggleControls = { showControls = !showControls },
                        onToggleFull = { isFullScreenFill = !isFullScreenFill },
                        onVideoFinished = {
                            if (page + 1 < items.size) {
                                scope.launch { pagerState.animateScrollToPage(page + 1) }
                            }
                        }
                    )
                }
            }
        }

        if (showControls && currentItem != null) {
            // Top bar
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .statusBarsPadding()
                    .background(Color.Black.copy(alpha = 0.55f))
                    .padding(horizontal = 8.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                IconButton(onClick = onBack) {
                    Icon(Icons.Default.ArrowBack, contentDescription = "Đóng", tint = Color.White)
                }
                Text(
                    text = "${pagerState.currentPage + 1} / ${items.size}",
                    color = Color.White,
                    fontWeight = FontWeight.SemiBold,
                    modifier = Modifier.weight(1f)
                )

                IconButton(onClick = { isFullScreenFill = !isFullScreenFill }) {
                    Icon(
                        if (isFullScreenFill) Icons.Default.FullscreenExit else Icons.Default.Fullscreen,
                        contentDescription = "Full",
                        tint = if (isFullScreenFill) Color.Cyan else Color.White
                    )
                }

                if (currentItem.type == MediaType.IMAGE) {
                    if (MotionPresetStore.hasPreset(vaultManager, currentItem.file)) {
                        IconButton(onClick = { isMotionPlaybackEnabled = !isMotionPlaybackEnabled }) {
                            Icon(
                                Icons.Default.AutoAwesome,
                                contentDescription = "Motion On/Off",
                                tint = if (isMotionPlaybackEnabled) Color.Cyan else Color.Gray
                            )
                        }
                        if (motionMusicSingle.isNotBlank() || motionMusicList.isNotEmpty()) {
                            IconButton(onClick = { settings.setMotionMusicEnabled(!motionMusicEnabled) }) {
                                Icon(
                                    if (motionMusicEnabled) Icons.Default.MusicNote else Icons.Default.MusicOff,
                                    contentDescription = "Nhạc Motion",
                                    tint = if (motionMusicEnabled) Color(0xFFFF9F0A) else Color.Gray
                                )
                            }
                        }
                    }
                    IconButton(onClick = { onOpenPhotoMotion(currentItem) }) {
                        Icon(Icons.Default.Animation, contentDescription = "Motion", tint = Color(0xFF38BDF8))
                    }
                    IconButton(onClick = { onOpenImageEditor(currentItem) }) {
                        Icon(Icons.Default.Edit, contentDescription = "Edit", tint = Color.White)
                    }
                }

                IconButton(onClick = { showExportDialog = true }) {
                    Icon(Icons.Default.IosShare, contentDescription = "Export", tint = Color.White)
                }
                IconButton(onClick = { showMoveDialog = true }) {
                    Icon(Icons.Default.DriveFileMove, contentDescription = "Di chuyển", tint = Color.White)
                }
                IconButton(onClick = {
                    vaultManager.deleteItems(listOf(currentItem))
                    items = items.filter { it.path != currentItem.path }
                    if (items.isEmpty()) onBack()
                }) {
                    Icon(Icons.Default.Delete, contentDescription = "Xóa", tint = Color.Red)
                }
            }

            // Nút slideshow gọn chỉ có icon Play/Pause cho ảnh
            if (currentItem.type == MediaType.IMAGE) {
                Row(
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .navigationBarsPadding()
                        .padding(bottom = 18.dp)
                        .clip(RoundedCornerShape(50))
                        .background(Color.Black.copy(alpha = 0.65f))
                        .padding(horizontal = 14.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp)
                ) {
                    IconButton(onClick = { isSlideshowRunning = !isSlideshowRunning }) {
                        Icon(
                            if (isSlideshowRunning) Icons.Default.PauseCircleFilled else Icons.Default.PlayCircleFilled,
                            contentDescription = "Tự chuyển ảnh",
                            tint = Color.Cyan,
                            modifier = Modifier.size(32.dp)
                        )
                    }
                    IconButton(onClick = { showSlideshowSheet = true }) {
                        Icon(Icons.Default.Timer, contentDescription = "Cài đặt slideshow", tint = Color.White)
                    }
                }
            }

            FloatingSocialButton(
                albumName = currentItem.albumName,
                vaultManager = vaultManager,
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .navigationBarsPadding()
                    .padding(end = 16.dp, bottom = 78.dp)
            )
        }
    }

    if (showSlideshowSheet) {
        AlertDialog(
            onDismissRequest = { showSlideshowSheet = false },
            title = { Text("Thời gian chuyển ảnh") },
            text = {
                Column {
                    Text("${slideshowInterval.toInt()} giây / ảnh", fontWeight = FontWeight.Bold)
                    Slider(
                        value = slideshowInterval,
                        onValueChange = { settings.setSlideshowInterval(it) },
                        valueRange = 1f..15f
                    )
                }
            },
            confirmButton = {
                TextButton(onClick = { showSlideshowSheet = false }) { Text("Xong") }
            }
        )
    }

    if (showMoveDialog && currentItem != null) {
        MoveToAlbumDialog(
            albums = albums,
            itemsToMove = listOf(currentItem),
            vaultManager = vaultManager,
            onMoved = {
                items = items.filter { it.path != currentItem.path }
                if (items.isEmpty()) onBack()
            },
            onDismiss = { showMoveDialog = false }
        )
    }

    if (showExportDialog && currentItem != null) {
        AlertDialog(
            onDismissRequest = { showExportDialog = false },
            title = { Text("Export") },
            text = { Text("Bạn muốn lưu vào Bộ sưu tập thiết bị hay chia sẻ file?") },
            confirmButton = {
                Button(onClick = {
                    showExportDialog = false
                    scope.launch {
                        val ok = vaultManager.exportToDeviceGallery(currentItem)
                        toastMsg = if (ok) "Đã lưu vào Bộ sưu tập." else "Không thể lưu vào Bộ sưu tập."
                    }
                }) { Text("Lưu vào Bộ sưu tập") }
            },
            dismissButton = {
                TextButton(onClick = {
                    showExportDialog = false
                    val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", currentItem.file)
                    val share = Intent(Intent.ACTION_SEND).apply {
                        type = if (currentItem.type == MediaType.VIDEO) "video/*" else "image/*"
                        putExtra(Intent.EXTRA_STREAM, uri)
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    }
                    context.startActivity(Intent.createChooser(share, "Chia sẻ"))
                }) { Text("Chia sẻ") }
            }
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
private fun ZoomableImageViewer(
    file: File,
    isFullScreenFill: Boolean,
    reloadToken: Int,
    onSingleTap: () -> Unit
) {
    var bmp by remember(file.absolutePath, file.lastModified(), reloadToken) { mutableStateOf<Bitmap?>(null) }
    LaunchedEffect(file.absolutePath, file.lastModified(), reloadToken) {
        bmp = ThumbnailCache.decodeSampledBitmap(file, 2048)
    }

    var scale by remember { mutableFloatStateOf(1f) }
    var offsetX by remember { mutableFloatStateOf(0f) }
    var offsetY by remember { mutableFloatStateOf(0f) }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Color.Black)
            .pointerInput(Unit) {
                detectTapGestures(
                    onTap = { onSingleTap() },
                    onDoubleTap = {
                        if (scale > 1.1f) {
                            scale = 1f; offsetX = 0f; offsetY = 0f
                        } else {
                            scale = 2.5f
                        }
                    }
                )
            }
            .pointerInput(Unit) {
                detectTransformGestures { _, pan, zoom, _ ->
                    val newScale = (scale * zoom).coerceIn(1f, 5f)
                    scale = newScale
                    if (newScale > 1f) {
                        offsetX += pan.x
                        offsetY += pan.y
                    } else {
                        offsetX = 0f
                        offsetY = 0f
                    }
                }
            },
        contentAlignment = Alignment.Center
    ) {
        if (bmp != null) {
            Image(
                bitmap = bmp!!.asImageBitmap(),
                contentDescription = file.name,
                contentScale = if (isFullScreenFill) ContentScale.Crop else ContentScale.Fit,
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer(
                        scaleX = scale,
                        scaleY = scale,
                        translationX = offsetX,
                        translationY = offsetY
                    )
            )
        } else {
            CircularProgressIndicator(color = Color.White)
        }
    }
}
