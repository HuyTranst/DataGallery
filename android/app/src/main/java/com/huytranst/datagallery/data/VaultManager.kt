package com.huytranst.datagallery.data

import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import com.huytranst.datagallery.models.AlbumItem
import com.huytranst.datagallery.models.AlbumProfileInfo
import com.huytranst.datagallery.models.MediaItem
import com.huytranst.datagallery.models.MediaType
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.UUID
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

/**
 * Quản lý kho dữ liệu bảo mật `.vault_data` hoàn toàn ẩn khỏi Thư viện/MediaStore Android (nhờ `.nomedia`).
 * Đồng bộ 100% cấu trúc với DataManager bên iOS.
 */
class VaultManager(private val context: Context) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }

    val vaultDirectory: File = File(context.filesDir, ".vault_data")
    val musicDirectory: File = File(vaultDirectory, "music")
    val voicesDirectory: File = File(vaultDirectory, "voices")
    val motionPresetsDirectory: File = File(vaultDirectory, ".motion_presets")
    val videoProjectsDirectory: File = File(vaultDirectory, ".video_projects")

    private val _allItems = MutableStateFlow<List<MediaItem>>(emptyList())
    val allItems: StateFlow<List<MediaItem>> = _allItems.asStateFlow()

    private val _albums = MutableStateFlow<List<AlbumItem>>(emptyList())
    val albums: StateFlow<List<AlbumItem>> = _albums.asStateFlow()

    private val _musicFiles = MutableStateFlow<List<File>>(emptyList())
    val musicFiles: StateFlow<List<File>> = _musicFiles.asStateFlow()

    private val _voiceFiles = MutableStateFlow<List<File>>(emptyList())
    val voiceFiles: StateFlow<List<File>> = _voiceFiles.asStateFlow()

    private val _isImporting = MutableStateFlow(false)
    val isImporting: StateFlow<Boolean> = _isImporting.asStateFlow()

    private val _importProgressText = MutableStateFlow("")
    val importProgressText: StateFlow<String> = _importProgressText.asStateFlow()

    private val _lastErrorMessage = MutableStateFlow<String?>(null)
    val lastErrorMessage: StateFlow<String?> = _lastErrorMessage.asStateFlow()

    private val imageExts = setOf("jpg", "jpeg", "png", "webp", "heic", "heif", "gif", "bmp")
    private val videoExts = setOf("mp4", "mov", "m4v", "mkv", "webm", "3gp", "avi")
    private val audioExts = setOf("mp3", "m4a", "wav", "aac", "ogg", "flac")
    private val systemFolders = setOf("music", "voices", "ipa", ".motion_presets", ".video_projects")

    init {
        ensureDirectories()
        reloadData()
    }

    fun clearError() {
        _lastErrorMessage.value = null
    }

    fun setError(msg: String) {
        _lastErrorMessage.value = msg
    }

    private fun ensureDirectories() {
        listOf(vaultDirectory, musicDirectory, voicesDirectory, motionPresetsDirectory, videoProjectsDirectory).forEach { dir ->
            if (!dir.exists()) dir.mkdirs()
        }
        // Tạo .nomedia để Android Gallery / Google Photos không quét được kho ẩn
        val nomedia = File(vaultDirectory, ".nomedia")
        if (!nomedia.exists()) {
            runCatching { nomedia.createNewFile() }
        }
    }

    fun reloadData() {
        ensureDirectories()
        val items = mutableListOf<MediaItem>()
        val albumList = mutableListOf<AlbumItem>()

        val children = vaultDirectory.listFiles() ?: emptyArray()
        for (child in children) {
            if (child.name.startsWith(".")) continue
            if (child.isDirectory) {
                if (systemFolders.contains(child.name.lowercase())) continue
                val albumItems = scanMediaInDirectory(child, albumName = child.name)
                items.addAll(albumItems)
                albumList.add(
                    AlbumItem(
                        name = child.name,
                        directory = child,
                        itemCount = albumItems.size,
                        coverItem = albumItems.firstOrNull()
                    )
                )
            } else {
                mediaItemFromFile(child, albumName = null)?.let { items.add(it) }
            }
        }

        _allItems.value = items.sortedByDescending { it.createdAt }
        _albums.value = albumList.sortedBy { it.name.lowercase() }
        _musicFiles.value = scanAudioFiles(musicDirectory)
        _voiceFiles.value = scanAudioFiles(voicesDirectory)
    }

    private fun scanMediaInDirectory(dir: File, albumName: String?): List<MediaItem> {
        val list = mutableListOf<MediaItem>()
        dir.listFiles()?.forEach { f ->
            if (!f.name.startsWith(".") && f.isFile) {
                mediaItemFromFile(f, albumName)?.let { list.add(it) }
            }
        }
        return list.sortedByDescending { it.createdAt }
    }

    private fun mediaItemFromFile(file: File, albumName: String?): MediaItem? {
        val ext = file.extension.lowercase()
        val type = when {
            imageExts.contains(ext) -> MediaType.IMAGE
            videoExts.contains(ext) -> MediaType.VIDEO
            else -> return null
        }
        return MediaItem(
            file = file,
            name = file.name,
            type = type,
            createdAt = file.lastModified(),
            albumName = albumName
        )
    }

    private fun scanAudioFiles(dir: File): List<File> {
        return (dir.listFiles() ?: emptyArray())
            .filter { it.isFile && !it.name.startsWith(".") && audioExts.contains(it.extension.lowercase()) }
            .sortedBy { it.name.lowercase() }
    }

    fun itemsForAlbum(album: AlbumItem?): List<MediaItem> {
        return if (album == null) {
            _allItems.value
        } else {
            _allItems.value.filter { it.albumName == album.name }
        }
    }

    fun uncategorizedItems(): List<MediaItem> = _allItems.value.filter { it.albumName == null }

    fun createAlbum(name: String): AlbumItem? {
        val trimmed = name.trim()
        if (trimmed.isEmpty() || systemFolders.contains(trimmed.lowercase())) return null
        val dir = File(vaultDirectory, trimmed)
        if (!dir.exists()) dir.mkdirs()
        reloadData()
        return _albums.value.firstOrNull { it.name == trimmed }
    }

    fun renameAlbum(album: AlbumItem, newName: String): Boolean {
        val trimmed = newName.trim()
        if (trimmed.isEmpty() || systemFolders.contains(trimmed.lowercase())) return false
        val target = File(vaultDirectory, trimmed)
        if (target.exists()) return false
        val ok = album.directory.renameTo(target)
        if (ok) reloadData()
        return ok
    }

    fun deleteAlbum(album: AlbumItem) {
        album.directory.deleteRecursively()
        reloadData()
    }

    fun loadAlbumInfo(albumName: String): AlbumProfileInfo {
        val infoFile = File(File(vaultDirectory, albumName), ".album_info.json")
        if (!infoFile.exists()) return AlbumProfileInfo()
        return runCatching { json.decodeFromString<AlbumProfileInfo>(infoFile.readText()) }
            .getOrDefault(AlbumProfileInfo())
    }

    fun saveAlbumInfo(albumName: String, info: AlbumProfileInfo) {
        val dir = File(vaultDirectory, albumName)
        if (!dir.exists()) dir.mkdirs()
        val infoFile = File(dir, ".album_info.json")
        runCatching { infoFile.writeText(json.encodeToString(info)) }
    }

    fun moveItems(items: List<MediaItem>, targetAlbum: AlbumItem?) {
        val destDir = targetAlbum?.directory ?: vaultDirectory
        if (!destDir.exists()) destDir.mkdirs()
        for (item in items) {
            if (item.file.parentFile?.absolutePath == destDir.absolutePath) continue
            val destFile = uniqueDestinationFile(destDir, item.file.name)
            if (item.file.renameTo(destFile)) {
                ThumbnailCache.invalidate(item.file)
            } else {
                item.file.copyTo(destFile, overwrite = true)
                item.file.delete()
                ThumbnailCache.invalidate(item.file)
            }
        }
        reloadData()
    }

    fun deleteItems(items: List<MediaItem>) {
        for (item in items) {
            ThumbnailCache.invalidate(item.file)
            item.file.delete()
        }
        reloadData()
    }

    fun uniqueDestinationFile(dir: File, preferredName: String): File {
        val safeName = preferredName.replace(Regex("[^a-zA-Z0-9._-]"), "_")
        var candidate = File(dir, safeName)
        if (!candidate.exists()) return candidate
        val base = candidate.nameWithoutExtension
        val ext = candidate.extension
        var idx = 1
        while (candidate.exists()) {
            val numbered = if (ext.isNotEmpty()) "${base}_$idx.$ext" else "${base}_$idx"
            candidate = File(dir, numbered)
            idx++
        }
        return candidate
    }

    suspend fun importMediaUris(uris: List<Uri>, targetAlbum: AlbumItem?) = withContext(Dispatchers.IO) {
        if (uris.isEmpty()) return@withContext
        _isImporting.value = true
        val destDir = targetAlbum?.directory ?: vaultDirectory
        if (!destDir.exists()) destDir.mkdirs()

        uris.forEachIndexed { idx, uri ->
            _importProgressText.value = "Đang chép ${idx + 1}/${uris.size}..."
            runCatching {
                val origName = queryDisplayName(uri) ?: "media_${UUID.randomUUID().toString().take(8)}.jpg"
                val dest = uniqueDestinationFile(destDir, origName)
                context.contentResolver.openInputStream(uri)?.use { input ->
                    FileOutputStream(dest).use { output ->
                        input.copyTo(output)
                    }
                }
            }
        }
        _isImporting.value = false
        _importProgressText.value = ""
        reloadData()
    }

    fun importMusicFiles(uris: List<Uri>): Int {
        var count = 0
        for (uri in uris) {
            runCatching {
                val name = queryDisplayName(uri) ?: "music_${System.currentTimeMillis()}.mp3"
                val dest = uniqueDestinationFile(musicDirectory, name)
                context.contentResolver.openInputStream(uri)?.use { input ->
                    FileOutputStream(dest).use { output -> input.copyTo(output) }
                }
                count++
            }
        }
        if (count > 0) reloadData()
        return count
    }

    fun importVoiceFiles(uris: List<Uri>): Int {
        var count = 0
        for (uri in uris) {
            runCatching {
                val name = queryDisplayName(uri) ?: "voice_${System.currentTimeMillis()}.wav"
                val dest = uniqueDestinationFile(voicesDirectory, name)
                context.contentResolver.openInputStream(uri)?.use { input ->
                    FileOutputStream(dest).use { output -> input.copyTo(output) }
                }
                count++
            }
        }
        if (count > 0) reloadData()
        return count
    }

    fun deleteMusicFile(file: File) {
        file.delete()
        reloadData()
    }

    fun deleteVoiceFile(file: File) {
        file.delete()
        reloadData()
    }

    private fun queryDisplayName(uri: Uri): String? {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) {
                val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0) return c.getString(idx)
            }
        }
        return uri.lastPathSegment?.substringAfterLast('/')
    }

    suspend fun exportAlbumToZip(album: AlbumItem): File? = withContext(Dispatchers.IO) {
        val outZip = File(context.cacheDir, "${album.name}_${System.currentTimeMillis()}.zip")
        val files = itemsForAlbum(album).map { it.file }
        if (files.isEmpty()) return@withContext null
        return@withContext runCatching {
            ZipOutputStream(BufferedOutputStream(FileOutputStream(outZip))).use { zos ->
                val buf = ByteArray(16384)
                for (f in files) {
                    BufferedInputStream(FileInputStream(f)).use { bis ->
                        zos.putNextEntry(ZipEntry(f.name))
                        while (true) {
                            val n = bis.read(buf)
                            if (n <= 0) break
                            zos.write(buf, 0, n)
                        }
                        zos.closeEntry()
                    }
                }
            }
            outZip
        }.getOrNull()
    }

    suspend fun exportToDeviceGallery(item: MediaItem): Boolean = withContext(Dispatchers.IO) {
        return@withContext runCatching {
            val resolver = context.contentResolver
            val isVideo = item.type == MediaType.VIDEO
            val collection = if (isVideo) {
                MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            } else {
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            }
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, item.name)
                put(
                    MediaStore.MediaColumns.MIME_TYPE,
                    if (isVideo) "video/mp4" else "image/${item.file.extension.lowercase().ifEmpty { "jpeg" }}"
                )
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    put(
                        MediaStore.MediaColumns.RELATIVE_PATH,
                        if (isVideo) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES
                    )
                }
            }
            val destUri = resolver.insert(collection, values) ?: return@runCatching false
            resolver.openOutputStream(destUri)?.use { out ->
                FileInputStream(item.file).use { input -> input.copyTo(out) }
            }
            true
        }.getOrDefault(false)
    }

    suspend fun convertAllPNGToJPG(album: AlbumItem? = null): Pair<Int, Int> = withContext(Dispatchers.IO) {
        val targets = itemsForAlbum(album).filter {
            it.type == MediaType.IMAGE && it.file.extension.equals("png", ignoreCase = true)
        }
        var converted = 0
        var failed = 0
        for (item in targets) {
            val ok = runCatching {
                val bmp = BitmapFactory.decodeFile(item.file.absolutePath) ?: return@runCatching false
                val dir = item.file.parentFile ?: vaultDirectory
                val jpgFile = uniqueDestinationFile(dir, "${item.file.nameWithoutExtension}.jpg")
                FileOutputStream(jpgFile).use { fos ->
                    bmp.compress(Bitmap.CompressFormat.JPEG, 92, fos)
                }
                bmp.recycle()
                ThumbnailCache.invalidate(item.file)
                item.file.delete()
                true
            }.getOrDefault(false)
            if (ok) converted++ else failed++
        }
        reloadData()
        Pair(converted, failed)
    }
}
