package com.huytranst.datagallery.models

import kotlinx.serialization.Serializable
import java.io.File

enum class MediaType {
    IMAGE,
    VIDEO
}

data class MediaItem(
    val file: File,
    val name: String,
    val type: MediaType,
    val createdAt: Long,
    val albumName: String?
) {
    val path: String get() = file.absolutePath
}

data class AlbumItem(
    val name: String,
    val directory: File,
    val itemCount: Int,
    val coverItem: MediaItem?
) {
    val path: String get() = directory.absolutePath
}

@Serializable
data class AlbumProfileInfo(
    var tiktok: String = "",
    var facebook: String = "",
    var instagram: String = ""
)

enum class AlbumSortOption(val key: String, val title: String) {
    CUSTOM("custom", "Tự sắp xếp (Thủ công)"),
    NAME_ASC("name_asc", "Tên (A → Z)"),
    NAME_DESC("name_desc", "Tên (Z → A)"),
    COUNT_DESC("count_desc", "Nhiều mục nhất"),
    COUNT_ASC("count_asc", "Ít mục nhất"),
    NEWEST("newest", "Mới cập nhật gần đây");

    companion object {
        fun fromKey(key: String): AlbumSortOption =
            entries.firstOrNull { it.key == key } ?: NAME_ASC
    }
}
