package com.huytranst.datagallery.ui.screens

import android.content.Intent
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import com.huytranst.datagallery.data.AppSettings
import com.huytranst.datagallery.data.VaultManager
import com.huytranst.datagallery.models.AlbumItem
import com.huytranst.datagallery.models.AlbumSortOption
import com.huytranst.datagallery.ui.components.MediaThumbnailImage
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
fun AlbumsScreen(
    vaultManager: VaultManager,
    settings: AppSettings,
    onOpenAllMedia: () -> Unit,
    onOpenUncategorized: () -> Unit,
    onOpenAlbum: (AlbumItem) -> Unit,
    onOpenSettings: () -> Unit,
    onOpenWiFiTransfer: () -> Unit,
    onOpenDuplicates: () -> Unit,
    onOpenVideoEditor: () -> Unit
) {
    val albums by vaultManager.albums.collectAsState()
    val allItems by vaultManager.allItems.collectAsState()
    val sortKey by settings.albumSortOption.collectAsState()
    val pinnedNames by settings.pinnedAlbums.collectAsState()
    val customOrder by settings.customAlbumOrder.collectAsState()

    val sortOption = AlbumSortOption.fromKey(sortKey)
    val sortedAlbums = remember(albums, sortOption, pinnedNames, customOrder) {
        val pinnedSet = pinnedNames.toSet()
        val base = when (sortOption) {
            AlbumSortOption.NAME_ASC -> albums.sortedBy { it.name.lowercase() }
            AlbumSortOption.NAME_DESC -> albums.sortedByDescending { it.name.lowercase() }
            AlbumSortOption.COUNT_DESC -> albums.sortedByDescending { it.itemCount }
            AlbumSortOption.COUNT_ASC -> albums.sortedBy { it.itemCount }
            AlbumSortOption.NEWEST -> albums.sortedByDescending { it.coverItem?.createdAt ?: 0L }
            AlbumSortOption.CUSTOM -> albums.sortedWith(compareBy<AlbumItem> {
                val i = customOrder.indexOf(it.name)
                if (i >= 0) i else Int.MAX_VALUE
            }.thenBy { it.name.lowercase() })
        }
        base.filter { pinnedSet.contains(it.name) } + base.filter { !pinnedSet.contains(it.name) }
    }

    var showCreateDialog by remember { mutableStateOf(false) }
    var newAlbumName by remember { mutableStateOf("") }
    var showSortMenu by remember { mutableStateOf(false) }
    var menuAlbum by remember { mutableStateOf<AlbumItem?>(null) }
    var renameAlbumTarget by remember { mutableStateOf<AlbumItem?>(null) }
    var renameText by remember { mutableStateOf("") }
    var deleteAlbumTarget by remember { mutableStateOf<AlbumItem?>(null) }
    var statusMessage by remember { mutableStateOf<String?>(null) }

    val scope = rememberCoroutineScope()
    val context = LocalContext.current

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Album", fontWeight = FontWeight.Bold) },
                colors = TopAppBarDefaults.topAppBarColors(
                    containerColor = Color.Black,
                    titleContentColor = Color.White
                ),
                actions = {
                    IconButton(onClick = onOpenWiFiTransfer) {
                        Icon(Icons.Default.Wifi, contentDescription = "Wi-Fi Transfer", tint = Color.Cyan)
                    }
                    IconButton(onClick = onOpenDuplicates) {
                        Icon(Icons.Default.FindInPage, contentDescription = "Tìm trùng lặp", tint = Color.White)
                    }
                    Box {
                        IconButton(onClick = { showSortMenu = true }) {
                            Icon(Icons.Default.Sort, contentDescription = "Sắp xếp", tint = Color.White)
                        }
                        DropdownMenu(expanded = showSortMenu, onDismissRequest = { showSortMenu = false }) {
                            AlbumSortOption.entries.forEach { opt ->
                                DropdownMenuItem(
                                    text = {
                                        Text(
                                            opt.title,
                                            fontWeight = if (opt == sortOption) FontWeight.Bold else FontWeight.Normal
                                        )
                                    },
                                    onClick = {
                                        settings.setAlbumSortOption(opt.key)
                                        showSortMenu = false
                                    }
                                )
                            }
                        }
                    }
                    IconButton(onClick = { showCreateDialog = true }) {
                        Icon(Icons.Default.CreateNewFolder, contentDescription = "Tạo Album", tint = Color.White)
                    }
                    IconButton(onClick = onOpenSettings) {
                        Icon(Icons.Default.Settings, contentDescription = "Cài đặt", tint = Color.White)
                    }
                }
            )
        },
        containerColor = Color.Black
    ) { padding ->
        val uncategorized = remember(allItems) { allItems.filter { it.albumName == null } }

        LazyVerticalGrid(
            columns = GridCells.Fixed(2),
            contentPadding = PaddingValues(14.dp),
            horizontalArrangement = Arrangement.spacedBy(14.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
        ) {
            item {
                SpecialAlbumCard(
                    title = "Tất cả ảnh & video",
                    count = allItems.size,
                    coverItem = allItems.firstOrNull(),
                    onClick = onOpenAllMedia
                )
            }
            item {
                SpecialAlbumCard(
                    title = "Chưa phân loại",
                    count = uncategorized.size,
                    coverItem = uncategorized.firstOrNull(),
                    onClick = onOpenUncategorized
                )
            }
            items(sortedAlbums, key = { it.path }) { alb ->
                val isPinned = pinnedNames.contains(alb.name)
                Box {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .combinedClickable(
                                onClick = { onOpenAlbum(alb) },
                                onLongClick = { menuAlbum = alb }
                            )
                    ) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .aspectRatio(1f)
                                .clip(RoundedCornerShape(14.dp))
                                .background(Color(0xFF1A1A1A))
                        ) {
                            if (alb.coverItem != null) {
                                MediaThumbnailImage(
                                    item = alb.coverItem,
                                    modifier = Modifier.fillMaxSize()
                                )
                            } else {
                                Icon(
                                    Icons.Default.Folder,
                                    contentDescription = null,
                                    tint = Color.DarkGray,
                                    modifier = Modifier
                                        .size(48.dp)
                                        .align(Alignment.Center)
                                )
                            }
                            if (isPinned) {
                                Icon(
                                    Icons.Default.PushPin,
                                    contentDescription = "Đã ghim",
                                    tint = Color(0xFFFF9F0A),
                                    modifier = Modifier
                                        .align(Alignment.TopEnd)
                                        .padding(8.dp)
                                        .size(18.dp)
                                )
                            }
                            IconButton(
                                onClick = { menuAlbum = alb },
                                modifier = Modifier.align(Alignment.BottomEnd)
                            ) {
                                Icon(
                                    Icons.Default.MoreVert,
                                    contentDescription = null,
                                    tint = Color.White
                                )
                            }
                        }
                        Spacer(modifier = Modifier.height(6.dp))
                        Text(
                            text = alb.name,
                            color = Color.White,
                            fontSize = 14.sp,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                        Text(
                            text = "${alb.itemCount} mục",
                            color = Color.Gray,
                            fontSize = 12.sp
                        )
                    }

                    DropdownMenu(
                        expanded = menuAlbum?.path == alb.path,
                        onDismissRequest = { menuAlbum = null }
                    ) {
                        DropdownMenuItem(
                            text = { Text(if (isPinned) "Bỏ ghim Album" else "Ghim lên đầu") },
                            onClick = {
                                settings.togglePinAlbum(alb.name)
                                menuAlbum = null
                            }
                        )
                        DropdownMenuItem(
                            text = { Text("Đổi tên") },
                            onClick = {
                                renameText = alb.name
                                renameAlbumTarget = alb
                                menuAlbum = null
                            }
                        )
                        DropdownMenuItem(
                            text = { Text("Export ZIP") },
                            onClick = {
                                menuAlbum = null
                                scope.launch {
                                    val zip = vaultManager.exportAlbumToZip(alb)
                                    if (zip != null) {
                                        val uri = FileProvider.getUriForFile(
                                            context,
                                            "${context.packageName}.fileprovider",
                                            zip
                                        )
                                        val share = Intent(Intent.ACTION_SEND).apply {
                                            type = "application/zip"
                                            putExtra(Intent.EXTRA_STREAM, uri)
                                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                        }
                                        context.startActivity(Intent.createChooser(share, "Xuất Album ZIP"))
                                    } else {
                                        statusMessage = "Album trống, không có file để xuất ZIP."
                                    }
                                }
                            }
                        )
                        DropdownMenuItem(
                            text = { Text("Chuyển PNG → JPG") },
                            onClick = {
                                menuAlbum = null
                                scope.launch {
                                    val (ok, fail) = vaultManager.convertAllPNGToJPG(alb)
                                    statusMessage = "Đã chuyển $ok ảnh PNG sang JPG (lỗi: $fail)."
                                }
                            }
                        )
                        DropdownMenuItem(
                            text = { Text("Xóa Album", color = Color.Red) },
                            onClick = {
                                deleteAlbumTarget = alb
                                menuAlbum = null
                            }
                        )
                    }
                }
            }
        }
    }

    if (showCreateDialog) {
        AlertDialog(
            onDismissRequest = { showCreateDialog = false },
            title = { Text("Tạo Album mới") },
            text = {
                OutlinedTextField(
                    value = newAlbumName,
                    onValueChange = { newAlbumName = it },
                    placeholder = { Text("Nhập tên Album") },
                    singleLine = true
                )
            },
            confirmButton = {
                Button(onClick = {
                    if (newAlbumName.isNotBlank()) {
                        vaultManager.createAlbum(newAlbumName)
                        newAlbumName = ""
                    }
                    showCreateDialog = false
                }) { Text("Tạo") }
            },
            dismissButton = {
                TextButton(onClick = { showCreateDialog = false }) { Text("Hủy") }
            }
        )
    }

    renameAlbumTarget?.let { target ->
        AlertDialog(
            onDismissRequest = { renameAlbumTarget = null },
            title = { Text("Đổi tên Album") },
            text = {
                OutlinedTextField(
                    value = renameText,
                    onValueChange = { renameText = it },
                    singleLine = true
                )
            },
            confirmButton = {
                Button(onClick = {
                    vaultManager.renameAlbum(target, renameText)
                    renameAlbumTarget = null
                }) { Text("Lưu") }
            },
            dismissButton = {
                TextButton(onClick = { renameAlbumTarget = null }) { Text("Hủy") }
            }
        )
    }

    deleteAlbumTarget?.let { target ->
        AlertDialog(
            onDismissRequest = { deleteAlbumTarget = null },
            title = { Text("Xóa Album \"${target.name}\"?") },
            text = { Text("Toàn bộ ảnh/video trong Album này sẽ bị xóa vĩnh viễn.") },
            confirmButton = {
                Button(
                    colors = ButtonDefaults.buttonColors(containerColor = Color.Red),
                    onClick = {
                        vaultManager.deleteAlbum(target)
                        deleteAlbumTarget = null
                    }
                ) { Text("Xóa") }
            },
            dismissButton = {
                TextButton(onClick = { deleteAlbumTarget = null }) { Text("Hủy") }
            }
        )
    }

    statusMessage?.let { msg ->
        AlertDialog(
            onDismissRequest = { statusMessage = null },
            title = { Text("Thông báo") },
            text = { Text(msg) },
            confirmButton = {
                TextButton(onClick = { statusMessage = null }) { Text("OK") }
            }
        )
    }
}

@Composable
private fun SpecialAlbumCard(
    title: String,
    count: Int,
    coverItem: com.huytranst.datagallery.models.MediaItem?,
    onClick: () -> Unit
) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(1f)
                .clip(RoundedCornerShape(14.dp))
                .background(Color(0xFF1A1A1A))
        ) {
            if (coverItem != null) {
                MediaThumbnailImage(item = coverItem, modifier = Modifier.fillMaxSize())
            } else {
                Icon(
                    Icons.Default.PhotoLibrary,
                    contentDescription = null,
                    tint = Color.DarkGray,
                    modifier = Modifier
                        .size(48.dp)
                        .align(Alignment.Center)
                )
            }
        }
        Spacer(modifier = Modifier.height(6.dp))
        Text(title, color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text("$count mục", color = Color.Gray, fontSize = 12.sp)
    }
}
