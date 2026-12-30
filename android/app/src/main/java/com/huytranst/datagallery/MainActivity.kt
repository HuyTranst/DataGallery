package com.huytranst.datagallery

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.MovieCreation
import androidx.compose.material.icons.filled.PhotoLibrary
import androidx.compose.material.icons.filled.ViewAgenda
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.compose.ui.platform.LocalLifecycleOwner
import com.huytranst.datagallery.data.AppSettings
import com.huytranst.datagallery.data.VaultManager
import com.huytranst.datagallery.models.AlbumItem
import com.huytranst.datagallery.models.MediaItem
import com.huytranst.datagallery.ui.screens.*

sealed class AppRoute {
    data object MainTabs : AppRoute()
    data class AlbumDetail(val album: AlbumItem?, val onlyUncategorized: Boolean) : AppRoute()
    data class Viewer(val items: List<MediaItem>, val initialIndex: Int) : AppRoute()
    data class ImageEditor(val item: MediaItem) : AppRoute()
    data class PhotoMotion(val item: MediaItem) : AppRoute()
    data class VideoEditor(val items: List<MediaItem>, val targetAlbum: AlbumItem?) : AppRoute()
    data object Settings : AppRoute()
    data object WiFiTransfer : AppRoute()
    data object DuplicateFinder : AppRoute()
}

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val vaultManager = VaultManager(applicationContext)
        val settings = AppSettings(applicationContext)

        setContent {
            MaterialTheme(colorScheme = darkColorScheme()) {
                DataGalleryRoot(vaultManager = vaultManager, settings = settings)
            }
        }
    }
}

@Composable
private fun DataGalleryRoot(
    vaultManager: VaultManager,
    settings: AppSettings
) {
    val passcode by settings.customPasscode.collectAsState()
    val autoLockSeconds by settings.autoLockTimeoutSeconds.collectAsState()
    val isImporting by vaultManager.isImporting.collectAsState()
    val importText by vaultManager.importProgressText.collectAsState()

    var isUnlocked by remember { mutableStateOf(false) }
    var lastBackgroundMs by remember { mutableLongStateOf(0L) }

    var selectedTab by remember { mutableIntStateOf(0) } // Mặc định mở tab Album (0)
    val routeStack = remember { mutableStateListOf<AppRoute>(AppRoute.MainTabs) }
    var reloadToken by remember { mutableIntStateOf(0) }

    // Tự khóa theo thời gian khi thu nhỏ / chuyển ứng dụng mà vẫn giữ nguyên trạng thái app chính bên dưới
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner, autoLockSeconds) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_STOP -> {
                    lastBackgroundMs = System.currentTimeMillis()
                    if (autoLockSeconds <= 0) {
                        isUnlocked = false
                    }
                }
                Lifecycle.Event.ON_START -> {
                    if (isUnlocked && autoLockSeconds > 0 && lastBackgroundMs > 0L) {
                        val elapsedSec = (System.currentTimeMillis() - lastBackgroundMs) / 1000L
                        if (elapsedSec >= autoLockSeconds) {
                            isUnlocked = false
                        }
                    }
                }
                else -> {}
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    fun pushRoute(route: AppRoute) {
        routeStack.add(route)
    }

    fun popRoute() {
        if (routeStack.size > 1) {
            routeStack.removeAt(routeStack.lastIndex)
        }
    }

    Box(modifier = Modifier.fillMaxSize().background(Color.Black)) {
        // App chính luôn được giữ nguyên trạng thái (khi khóa chỉ phủ mặt nạ Máy tính lên trên)
        val currentRoute = routeStack.lastOrNull() ?: AppRoute.MainTabs
        when (currentRoute) {
            AppRoute.MainTabs -> {
                Scaffold(
                    bottomBar = {
                        NavigationBar(containerColor = Color(0xFF111111)) {
                            NavigationBarItem(
                                selected = selectedTab == 0,
                                onClick = { selectedTab = 0 },
                                icon = { Icon(Icons.Default.ViewAgenda, contentDescription = null) },
                                label = { Text("Album") }
                            )
                            NavigationBarItem(
                                selected = selectedTab == 1,
                                onClick = { selectedTab = 1 },
                                icon = { Icon(Icons.Default.MovieCreation, contentDescription = null) },
                                label = { Text("Biên tập") }
                            )
                            NavigationBarItem(
                                selected = selectedTab == 2,
                                onClick = { selectedTab = 2 },
                                icon = { Icon(Icons.Default.PhotoLibrary, contentDescription = null) },
                                label = { Text("Thư viện") }
                            )
                        }
                    },
                    containerColor = Color.Black
                ) { innerPadding ->
                    Box(modifier = Modifier.fillMaxSize().padding(innerPadding)) {
                        when (selectedTab) {
                            0 -> AlbumsScreen(
                                vaultManager = vaultManager,
                                settings = settings,
                                onOpenAllMedia = { pushRoute(AppRoute.AlbumDetail(null, false)) },
                                onOpenUncategorized = { pushRoute(AppRoute.AlbumDetail(null, true)) },
                                onOpenAlbum = { alb -> pushRoute(AppRoute.AlbumDetail(alb, false)) },
                                onOpenSettings = { pushRoute(AppRoute.Settings) },
                                onOpenWiFiTransfer = { pushRoute(AppRoute.WiFiTransfer) },
                                onOpenDuplicates = { pushRoute(AppRoute.DuplicateFinder) },
                                onOpenVideoEditor = { pushRoute(AppRoute.VideoEditor(emptyList(), null)) }
                            )
                            1 -> VideoEditorScreen(
                                preselectedItems = emptyList(),
                                targetAlbum = null,
                                vaultManager = vaultManager,
                                isEmbeddedTab = true
                            )
                            else -> GalleryGridScreen(
                                album = null,
                                onlyUncategorized = false,
                                vaultManager = vaultManager,
                                settings = settings,
                                onBack = null,
                                onOpenViewer = { list, idx -> pushRoute(AppRoute.Viewer(list, idx)) },
                                onOpenVideoEditor = { list, alb -> pushRoute(AppRoute.VideoEditor(list, alb)) },
                                onOpenSettings = { pushRoute(AppRoute.Settings) }
                            )
                        }
                    }
                }
            }
            is AppRoute.AlbumDetail -> {
                GalleryGridScreen(
                    album = currentRoute.album,
                    onlyUncategorized = currentRoute.onlyUncategorized,
                    vaultManager = vaultManager,
                    settings = settings,
                    onBack = { popRoute() },
                    onOpenViewer = { list, idx -> pushRoute(AppRoute.Viewer(list, idx)) },
                    onOpenVideoEditor = { list, alb -> pushRoute(AppRoute.VideoEditor(list, alb)) },
                    onOpenSettings = { pushRoute(AppRoute.Settings) }
                )
            }
            is AppRoute.Viewer -> {
                MediaViewerScreen(
                    initialItems = currentRoute.items,
                    initialIndex = currentRoute.initialIndex,
                    vaultManager = vaultManager,
                    settings = settings,
                    reloadToken = reloadToken,
                    onBack = { popRoute() },
                    onOpenImageEditor = { item -> pushRoute(AppRoute.ImageEditor(item)) },
                    onOpenPhotoMotion = { item -> pushRoute(AppRoute.PhotoMotion(item)) }
                )
            }
            is AppRoute.ImageEditor -> {
                ImageEditorScreen(
                    item = currentRoute.item,
                    vaultManager = vaultManager,
                    settings = settings,
                    onSaved = { reloadToken++ },
                    onBack = { popRoute() }
                )
            }
            is AppRoute.PhotoMotion -> {
                PhotoMotionScreen(
                    item = currentRoute.item,
                    vaultManager = vaultManager,
                    appSettings = settings,
                    onSavedMotion = { reloadToken++ },
                    onBack = { popRoute() }
                )
            }
            is AppRoute.VideoEditor -> {
                VideoEditorScreen(
                    preselectedItems = currentRoute.items,
                    targetAlbum = currentRoute.targetAlbum,
                    vaultManager = vaultManager,
                    isEmbeddedTab = false,
                    onBack = { popRoute() }
                )
            }
            AppRoute.Settings -> SettingsScreen(vaultManager, settings, onBack = { popRoute() })
            AppRoute.WiFiTransfer -> WiFiTransferScreen(vaultManager, onBack = { popRoute() })
            AppRoute.DuplicateFinder -> DuplicateFinderScreen(vaultManager, onBack = { popRoute() })
        }

        if (isImporting) {
            Box(
                modifier = Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.55f)),
                contentAlignment = Alignment.Center
            ) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    CircularProgressIndicator(color = Color.Cyan)
                    Spacer(modifier = Modifier.height(10.dp))
                    Text(importText.ifEmpty { "Đang sao chép vào data..." }, color = Color.White)
                }
            }
        }

        // Phủ mặt nạ Máy tính lên trên khi chưa mở khóa
        if (!isUnlocked) {
            CalculatorMaskScreen(
                customPasscodeResult = passcode,
                onUnlock = { isUnlocked = true }
            )
        }
    }
}
