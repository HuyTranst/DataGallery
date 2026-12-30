package com.huytranst.datagallery.ui.screens

import android.app.Activity
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.IntentSenderRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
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
import com.huytranst.datagallery.models.AlbumItem
import com.huytranst.datagallery.models.MediaItem
import com.huytranst.datagallery.models.MediaType
import com.huytranst.datagallery.ui.components.AlbumInfoDialog
import com.huytranst.datagallery.ui.components.FloatingSocialButton
import com.huytranst.datagallery.ui.components.MediaThumbnailImage
import com.huytranst.datagallery.ui.components.MoveToAlbumDialog
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
fun GalleryGridScreen(
    album: AlbumItem?,
    onlyUncategorized: Boolean,
    vaultManager: VaultManager,
    settings: AppSettings,
    onBack: (() -> Unit)?,
    onOpenViewer: (List<MediaItem>, Int) -> Unit,
    onOpenVideoEditor: (List<MediaItem>, AlbumItem?) -> Unit,
    onOpenSettings: () -> Unit
) {
    val allItems by vaultManager.allItems.collectAsState()
    val albums by vaultManager.albums.collectAsState()
    val colCount by settings.gridColumnCount.collectAsState()

    val displayedItems = remember(allItems, album, onlyUncategorized) {
        when {
            onlyUncategorized -> allItems.filter { it.albumName == null }
            album != null -> allItems.filter { it.albumName == album.name }
            else -> allItems
        }
    }

    var isSelecting by remember { mutableStateOf(false) }
    var selectedPaths by remember { mutableStateOf<Set<String>>(emptySet()) }
    var showMoveDialog by remember { mutableStateOf(false) }
    var showDeleteConfirm by remember { mutableStateOf(false) }
    var showAlbumInfo by remember { mutableStateOf(false) }
    var pendingDeleteSourceUris by remember { mutableStateOf<List<Uri>>(emptyList()) }
    var showDeleteSourcePrompt by remember { mutableStateOf(false) }
    var toastMsg by remember { mutableStateOf<String?>(null) }

    val scope = rememberCoroutineScope()
    val context = LocalContext.current

    val deleteRequestLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.StartIntentSenderForResult()
    ) { res ->
        if (res.resultCode == Activity.RESULT_OK) {
            toastMsg = "Đã xóa file gốc khỏi thiết bị."
        }
        pendingDeleteSourceUris = emptyList()
    }

    val mediaPicker = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenMultipleDocuments()
    ) { uris ->
        if (uris.isNotEmpty()) {
            scope.launch {
                vaultManager.importMediaUris(uris, album)
                pendingDeleteSourceUris = uris
                showDeleteSourcePrompt = true
            }
        }
    }

    val selectedItems = remember(displayedItems, selectedPaths) {
        displayedItems.filter { selectedPaths.contains(it.path) }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                navigationIcon = {
                    if (onBack != null) {
                        IconButton(onClick = onBack) {
                            Icon(Icons.Default.ArrowBack, contentDescription = "Quay lại", tint = Color.White)
                        }
                    }
                },
                title = {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            text = when {
                                onlyUncategorized -> "Chưa phân loại"
                                album != null -> album.name
                                else -> "Thư viện"
                            },
                            fontWeight = FontWeight.Bold
                        )
                        if (album != null) {
                            IconButton(onClick = { showAlbumInfo = true }) {
                                Icon(Icons.Default.Info, contentDescription = "Info Album", tint = Color.Cyan, modifier = Modifier.size(20.dp))
                            }
                        }
                    }
                },
                colors = TopAppBarDefaults.topAppBarColors(
                    containerColor = Color.Black,
                    titleContentColor = Color.White
                ),
                actions = {
                    if (isSelecting) {
                        TextButton(onClick = {
                            selectedPaths = if (selectedPaths.size == displayedItems.size) {
                                emptySet()
                            } else {
                                displayedItems.map { it.path }.toSet()
                            }
                        }) {
                            Text(
                                if (selectedPaths.size == displayedItems.size) "Bỏ chọn" else "Chọn tất cả",
                                color = Color.Cyan
                            )
                        }
                        TextButton(onClick = {
                            isSelecting = false
                            selectedPaths = emptySet()
                        }) {
                            Text("Xong", color = Color.White)
                        }
                    } else {
                        IconButton(onClick = { isSelecting = true }) {
                            Icon(Icons.Default.CheckCircleOutline, contentDescription = "Chọn", tint = Color.White)
                        }
                        IconButton(onClick = { mediaPicker.launch(arrayOf("image/*", "video/*")) }) {
                            Icon(Icons.Default.Add, contentDescription = "Thêm", tint = Color.White)
                        }
                        IconButton(onClick = onOpenSettings) {
                            Icon(Icons.Default.Settings, contentDescription = "Cài đặt", tint = Color.White)
                        }
                    }
                }
            )
        },
        bottomBar = {
            if (isSelecting && selectedItems.isNotEmpty()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(Color(0xFF181818))
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    horizontalArrangement = Arrangement.SpaceEvenly
                ) {
                    IconButton(onClick = { showMoveDialog = true }) {
                        Icon(Icons.Default.DriveFileMove, contentDescription = "Di chuyển", tint = Color.White)
                    }
                    IconButton(onClick = {
                        onOpenVideoEditor(selectedItems, album)
                        isSelecting = false
                        selectedPaths = emptySet()
                    }) {
                        Icon(Icons.Default.MovieCreation, contentDescription = "Biên tập Video", tint = Color.Cyan)
                    }
                    IconButton(onClick = {
                        scope.launch {
                            var ok = 0
                            selectedItems.forEach { if (vaultManager.exportToDeviceGallery(it)) ok++ }
                            toastMsg = "Đã lưu $ok/${selectedItems.size} mục vào Bộ sưu tập."
                        }
                    }) {
                        Icon(Icons.Default.SaveAlt, contentDescription = "Export", tint = Color.White)
                    }
                    IconButton(onClick = { showDeleteConfirm = true }) {
                        Icon(Icons.Default.Delete, contentDescription = "Xóa", tint = Color.Red)
                    }
                }
            } else if (album != null) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(Color(0xFF121212))
                        .padding(horizontal = 16.dp, vertical = 10.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    TextButton(onClick = { mediaPicker.launch(arrayOf("image/*", "video/*")) }) {
                        Icon(Icons.Default.AddPhotoAlternate, contentDescription = null, tint = Color.White)
                        Spacer(modifier = Modifier.width(6.dp))
                        Text("Thêm ảnh/video", color = Color.White)
                    }
                    Button(
                        onClick = { onOpenVideoEditor(displayedItems, album) },
                        colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF00C2FF), contentColor = Color.Black)
                    ) {
                        Icon(Icons.Default.VideoLibrary, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(modifier = Modifier.width(6.dp))
                        Text("Biên tập video", fontWeight = FontWeight.Bold)
                    }
                    TextButton(onClick = {
                        scope.launch {
                            val (ok, fail) = vaultManager.convertAllPNGToJPG(album)
                            toastMsg = "Đã chuyển $ok PNG → JPG (lỗi: $fail)."
                        }
                    }) {
                        Text("PNG→JPG", color = Color(0xFFFF9F0A))
                    }
                }
            }
        },
        containerColor = Color.Black
    ) { padding ->
        Box(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
        ) {
            if (displayedItems.isEmpty()) {
                Column(
                    modifier = Modifier.align(Alignment.Center),
                    horizontalAlignment = Alignment.CenterHorizontally
                ) {
                    Icon(Icons.Default.PhotoLibrary, contentDescription = null, tint = Color.DarkGray, modifier = Modifier.size(64.dp))
                    Spacer(modifier = Modifier.height(10.dp))
                    Text("Chưa có ảnh hoặc video", color = Color.Gray)
                    Spacer(modifier = Modifier.height(10.dp))
                    Button(onClick = { mediaPicker.launch(arrayOf("image/*", "video/*")) }) {
                        Text("Thêm từ thiết bị")
                    }
                }
            } else {
                LazyVerticalGrid(
                    columns = GridCells.Fixed(colCount.coerceIn(2, 5)),
                    horizontalArrangement = Arrangement.spacedBy(2.dp),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                    modifier = Modifier.fillMaxSize()
                ) {
                    itemsIndexed(displayedItems, key = { _, it -> it.path }) { idx, item ->
                        val selected = selectedPaths.contains(item.path)
                        Box(
                            modifier = Modifier
                                .aspectRatio(1f)
                                .combinedClickable(
                                    onClick = {
                                        if (isSelecting) {
                                            selectedPaths = if (selected) selectedPaths - item.path else selectedPaths + item.path
                                        } else {
                                            onOpenViewer(displayedItems, idx)
                                        }
                                    },
                                    onLongClick = {
                                        isSelecting = true
                                        selectedPaths = selectedPaths + item.path
                                    }
                                )
                        ) {
                            MediaThumbnailImage(item = item, modifier = Modifier.fillMaxSize())
                            if (item.type == MediaType.VIDEO) {
                                Icon(
                                    Icons.Default.PlayCircleFilled,
                                    contentDescription = "Video",
                                    tint = Color.White.copy(alpha = 0.85f),
                                    modifier = Modifier
                                        .align(Alignment.BottomEnd)
                                        .padding(6.dp)
                                        .size(20.dp)
                                )
                            }
                            if (isSelecting) {
                                Box(
                                    modifier = Modifier
                                        .align(Alignment.TopEnd)
                                        .padding(6.dp)
                                        .size(22.dp)
                                        .clip(CircleShape)
                                        .background(if (selected) Color(0xFF00C2FF) else Color.Black.copy(alpha = 0.45f))
                                        .border(1.5.dp, Color.White, CircleShape),
                                    contentAlignment = Alignment.Center
                                ) {
                                    if (selected) {
                                        Icon(Icons.Default.Check, contentDescription = null, tint = Color.Black, modifier = Modifier.size(14.dp))
                                    }
                                }
                            }
                        }
                    }
                }
            }

            if (album != null) {
                FloatingSocialButton(
                    albumName = album.name,
                    vaultManager = vaultManager,
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .padding(16.dp)
                )
            }
        }
    }

    if (showMoveDialog) {
        MoveToAlbumDialog(
            albums = albums,
            itemsToMove = selectedItems,
            vaultManager = vaultManager,
            onMoved = {
                isSelecting = false
                selectedPaths = emptySet()
            },
            onDismiss = { showMoveDialog = false }
        )
    }

    if (showDeleteConfirm) {
        AlertDialog(
            onDismissRequest = { showDeleteConfirm = false },
            title = { Text("Xóa ${selectedItems.size} mục?") },
            text = { Text("Các file đã chọn sẽ bị xóa khỏi kho bảo mật.") },
            confirmButton = {
                Button(
                    colors = ButtonDefaults.buttonColors(containerColor = Color.Red),
                    onClick = {
                        vaultManager.deleteItems(selectedItems)
                        isSelecting = false
                        selectedPaths = emptySet()
                        showDeleteConfirm = false
                    }
                ) { Text("Xóa") }
            },
            dismissButton = { TextButton(onClick = { showDeleteConfirm = false }) { Text("Hủy") } }
        )
    }

    if (showDeleteSourcePrompt) {
        AlertDialog(
            onDismissRequest = { showDeleteSourcePrompt = false },
            title = { Text("Đã chép vào kho bảo mật") },
            text = { Text("Bạn có muốn xóa file gốc khỏi thiết bị để bảo mật không?") },
            confirmButton = {
                Button(onClick = {
                    showDeleteSourcePrompt = false
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        runCatching {
                            val pi = MediaStore.createDeleteRequest(context.contentResolver, pendingDeleteSourceUris)
                            deleteRequestLauncher.launch(IntentSenderRequest.Builder(pi.intentSender).build())
                        }
                    } else {
                        pendingDeleteSourceUris.forEach { uri ->
                            runCatching { context.contentResolver.delete(uri, null, null) }
                        }
                    }
                }) { Text("Xóa file gốc") }
            },
            dismissButton = {
                TextButton(onClick = {
                    pendingDeleteSourceUris = emptyList()
                    showDeleteSourcePrompt = false
                }) { Text("Giữ lại") }
            }
        )
    }

    if (showAlbumInfo && album != null) {
        AlbumInfoDialog(
            albumName = album.name,
            vaultManager = vaultManager,
            onDismiss = { showAlbumInfo = false }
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
