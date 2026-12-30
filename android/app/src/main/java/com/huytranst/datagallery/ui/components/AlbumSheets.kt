package com.huytranst.datagallery.ui.components

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Folder
import androidx.compose.material.icons.filled.OpenInNew
import androidx.compose.material.icons.filled.PhotoLibrary
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.huytranst.datagallery.data.ThumbnailCache
import com.huytranst.datagallery.data.VaultManager
import com.huytranst.datagallery.models.AlbumItem
import com.huytranst.datagallery.models.MediaItem

@Composable
fun MediaThumbnailImage(
    item: MediaItem,
    modifier: Modifier = Modifier,
    maxSize: Int = 360
) {
    var bmp by remember(item.path, item.createdAt) { mutableStateOf<android.graphics.Bitmap?>(null) }
    LaunchedEffect(item.path, item.createdAt) {
        bmp = ThumbnailCache.getThumbnail(item, maxSize)
    }
    if (bmp != null) {
        Image(
            bitmap = bmp!!.asImageBitmap(),
            contentDescription = item.name,
            contentScale = ContentScale.Crop,
            modifier = modifier
        )
    } else {
        Box(
            modifier = modifier.background(Color(0xFF1E1E1E)),
            contentAlignment = Alignment.Center
        ) {
            CircularProgressIndicator(
                modifier = Modifier.size(20.dp),
                strokeWidth = 2.dp,
                color = Color.Gray
            )
        }
    }
}

@Composable
fun AlbumInfoDialog(
    albumName: String,
    vaultManager: VaultManager,
    onDismiss: () -> Unit
) {
    var info by remember(albumName) { mutableStateOf(vaultManager.loadAlbumInfo(albumName)) }
    var isEditing by remember { mutableStateOf(false) }
    var tiktok by remember(info) { mutableStateOf(info.tiktok) }
    var facebook by remember(info) { mutableStateOf(info.facebook) }
    var instagram by remember(info) { mutableStateOf(info.instagram) }
    val context = LocalContext.current

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Thông tin Album", fontWeight = FontWeight.Bold) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text("Tên Album: $albumName", fontWeight = FontWeight.SemiBold, fontSize = 15.sp)

                if (isEditing) {
                    OutlinedTextField(
                        value = tiktok,
                        onValueChange = { tiktok = it },
                        label = { Text("TikTok (Link hoặc @username)") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    OutlinedTextField(
                        value = facebook,
                        onValueChange = { facebook = it },
                        label = { Text("Facebook (Link hoặc username)") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    OutlinedTextField(
                        value = instagram,
                        onValueChange = { instagram = it },
                        label = { Text("Instagram (Link hoặc @username)") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                } else {
                    SocialInfoRow(
                        label = "TikTok",
                        value = info.tiktok,
                        onClick = {
                            val raw = info.tiktok.trim()
                            val url = if (raw.startsWith("http")) raw else "https://www.tiktok.com/@${raw.removePrefix("@")}"
                            runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) }
                        }
                    )
                    SocialInfoRow(
                        label = "Facebook",
                        value = info.facebook,
                        onClick = {
                            val raw = info.facebook.trim()
                            val url = if (raw.startsWith("http")) raw else "https://www.facebook.com/$raw"
                            runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) }
                        }
                    )
                    SocialInfoRow(
                        label = "Instagram",
                        value = info.instagram,
                        onClick = {
                            val raw = info.instagram.trim()
                            val url = if (raw.startsWith("http")) raw else "https://www.instagram.com/${raw.removePrefix("@")}"
                            runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) }
                        }
                    )
                }
            }
        },
        confirmButton = {
            if (isEditing) {
                Button(onClick = {
                    val updated = info.copy(
                        tiktok = tiktok.trim(),
                        facebook = facebook.trim(),
                        instagram = instagram.trim()
                    )
                    vaultManager.saveAlbumInfo(albumName, updated)
                    info = updated
                    isEditing = false
                }) {
                    Text("Lưu")
                }
            } else {
                Button(onClick = { isEditing = true }) {
                    Text("Edit")
                }
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text("Đóng") }
        }
    )
}

@Composable
private fun SocialInfoRow(label: String, value: String, onClick: () -> Unit) {
    val hasVal = value.isNotBlank()
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .background(Color(0xFF222222))
            .clickable(enabled = hasVal, onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Column(modifier = Modifier.weight(1f)) {
            Text(label, fontSize = 12.sp, color = Color.Gray)
            Text(
                text = if (hasVal) value else "Chưa có thông tin",
                fontSize = 14.sp,
                color = if (hasVal) Color(0xFF38BDF8) else Color.DarkGray
            )
        }
        if (hasVal) {
            Icon(Icons.Default.OpenInNew, contentDescription = null, tint = Color(0xFF38BDF8), modifier = Modifier.size(18.dp))
        }
    }
}

@Composable
fun MoveToAlbumDialog(
    albums: List<AlbumItem>,
    itemsToMove: List<MediaItem>,
    vaultManager: VaultManager,
    onMoved: () -> Unit,
    onDismiss: () -> Unit
) {
    var query by remember { mutableStateOf("") }
    val filtered = remember(albums, query) {
        if (query.isBlank()) albums
        else albums.filter { it.name.contains(query.trim(), ignoreCase = true) }
    }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Di chuyển ${itemsToMove.size} mục") },
        text = {
            Column(modifier = Modifier.heightIn(max = 360.dp)) {
                OutlinedTextField(
                    value = query,
                    onValueChange = { query = it },
                    placeholder = { Text("Tìm nhanh tên Album...") },
                    leadingIcon = { Icon(Icons.Default.Search, contentDescription = null) },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth()
                )
                Spacer(modifier = Modifier.height(8.dp))
                LazyColumn(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    item {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(8.dp))
                                .clickable {
                                    vaultManager.moveItems(itemsToMove, null)
                                    onMoved()
                                    onDismiss()
                                }
                                .padding(10.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Icon(Icons.Default.PhotoLibrary, contentDescription = null, tint = Color.Gray)
                            Spacer(modifier = Modifier.width(10.dp))
                            Text("Thư mục gốc (Chưa phân loại)")
                        }
                    }
                    items(filtered, key = { it.path }) { alb ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(8.dp))
                                .clickable {
                                    vaultManager.moveItems(itemsToMove, alb)
                                    onMoved()
                                    onDismiss()
                                }
                                .padding(10.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Icon(Icons.Default.Folder, contentDescription = null, tint = Color(0xFFFF9F0A))
                            Spacer(modifier = Modifier.width(10.dp))
                            Text(alb.name, modifier = Modifier.weight(1f))
                            Text("${alb.itemCount}", fontSize = 12.sp, color = Color.Gray)
                        }
                    }
                }
            }
        },
        confirmButton = {},
        dismissButton = {
            TextButton(onClick = onDismiss) { Text("Hủy") }
        }
    )
}
