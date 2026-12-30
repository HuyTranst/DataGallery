package com.huytranst.datagallery.data

import android.content.Context
import android.content.SharedPreferences
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/**
 * Lưu trữ toàn bộ cấu hình ứng dụng đồng bộ với các @AppStorage bên iOS.
 */
class AppSettings(context: Context) {
    private val prefs: SharedPreferences =
        context.getSharedPreferences("datagallery_prefs", Context.MODE_PRIVATE)
    private val json = Json { ignoreUnknownKeys = true }

    private val _customPasscode = MutableStateFlow(prefs.getString("customPasscodeResult", "") ?: "")
    val customPasscode: StateFlow<String> = _customPasscode.asStateFlow()

    private val _autoLockTimeoutSeconds = MutableStateFlow(prefs.getInt("autoLockTimeoutSeconds", 0))
    val autoLockTimeoutSeconds: StateFlow<Int> = _autoLockTimeoutSeconds.asStateFlow()

    private val _defaultImageFullMode = MutableStateFlow(prefs.getBoolean("defaultImageFullMode", false))
    val defaultImageFullMode: StateFlow<Boolean> = _defaultImageFullMode.asStateFlow()

    private val _gridColumnCount = MutableStateFlow(prefs.getInt("gridColumnCount", 3))
    val gridColumnCount: StateFlow<Int> = _gridColumnCount.asStateFlow()

    private val _albumSortOption = MutableStateFlow(prefs.getString("albumSortOption", "name_asc") ?: "name_asc")
    val albumSortOption: StateFlow<String> = _albumSortOption.asStateFlow()

    private val _pinnedAlbums = MutableStateFlow(decodeStringList(prefs.getString("pinnedAlbumNames", "[]")))
    val pinnedAlbums: StateFlow<List<String>> = _pinnedAlbums.asStateFlow()

    private val _customAlbumOrder = MutableStateFlow(decodeStringList(prefs.getString("customAlbumOrder", "[]")))
    val customAlbumOrder: StateFlow<List<String>> = _customAlbumOrder.asStateFlow()

    private val _selectedMusicFilename = MutableStateFlow(prefs.getString("selectedMusicFilename", "") ?: "")
    val selectedMusicFilename: StateFlow<String> = _selectedMusicFilename.asStateFlow()

    private val _selectedMotionMusicFilename = MutableStateFlow(prefs.getString("selectedMotionMusicFilename", "") ?: "")
    val selectedMotionMusicFilename: StateFlow<String> = _selectedMotionMusicFilename.asStateFlow()

    private val _selectedMotionMusicList = MutableStateFlow(decodeStringList(prefs.getString("selectedMotionMusicListJSON", "[]")))
    val selectedMotionMusicList: StateFlow<List<String>> = _selectedMotionMusicList.asStateFlow()

    private val _motionMusicEnabled = MutableStateFlow(prefs.getBoolean("motionMusicEnabled", true))
    val motionMusicEnabled: StateFlow<Boolean> = _motionMusicEnabled.asStateFlow()

    private val _selectedSlideshowMusicFilename = MutableStateFlow(prefs.getString("selectedSlideshowMusicFilename", "") ?: "")
    val selectedSlideshowMusicFilename: StateFlow<String> = _selectedSlideshowMusicFilename.asStateFlow()

    private val _slideshowInterval = MutableStateFlow(prefs.getFloat("slideshowInterval", 3.0f))
    val slideshowInterval: StateFlow<Float> = _slideshowInterval.asStateFlow()

    private val _geminiApiKey = MutableStateFlow(prefs.getString("geminiApiKey", "") ?: "")
    val geminiApiKey: StateFlow<String> = _geminiApiKey.asStateFlow()

    private val _openaiApiKey = MutableStateFlow(prefs.getString("openaiApiKey", "") ?: "")
    val openaiApiKey: StateFlow<String> = _openaiApiKey.asStateFlow()

    private val _videoDuckOriginalVolume = MutableStateFlow(prefs.getFloat("videoDuckOriginalVolume", 0.6f))
    val videoDuckOriginalVolume: StateFlow<Float> = _videoDuckOriginalVolume.asStateFlow()

    private val _videoOverlayVolume = MutableStateFlow(prefs.getFloat("videoOverlayVolume", 1.0f))
    val videoOverlayVolume: StateFlow<Float> = _videoOverlayVolume.asStateFlow()

    fun setCustomPasscode(value: String) {
        _customPasscode.value = value
        prefs.edit().putString("customPasscodeResult", value).apply()
    }

    fun setAutoLockTimeoutSeconds(sec: Int) {
        _autoLockTimeoutSeconds.value = sec
        prefs.edit().putInt("autoLockTimeoutSeconds", sec).apply()
    }

    fun setDefaultImageFullMode(full: Boolean) {
        _defaultImageFullMode.value = full
        prefs.edit().putBoolean("defaultImageFullMode", full).apply()
    }

    fun setGridColumnCount(count: Int) {
        _gridColumnCount.value = count
        prefs.edit().putInt("gridColumnCount", count).apply()
    }

    fun setAlbumSortOption(key: String) {
        _albumSortOption.value = key
        prefs.edit().putString("albumSortOption", key).apply()
    }

    fun setPinnedAlbums(list: List<String>) {
        _pinnedAlbums.value = list
        prefs.edit().putString("pinnedAlbumNames", json.encodeToString(list)).apply()
    }

    fun togglePinAlbum(name: String) {
        val cur = _pinnedAlbums.value.toMutableList()
        if (cur.contains(name)) cur.remove(name) else cur.add(name)
        setPinnedAlbums(cur)
    }

    fun setCustomAlbumOrder(list: List<String>) {
        _customAlbumOrder.value = list
        prefs.edit().putString("customAlbumOrder", json.encodeToString(list)).apply()
    }

    fun setSelectedMusicFilename(name: String) {
        _selectedMusicFilename.value = name
        prefs.edit().putString("selectedMusicFilename", name).apply()
    }

    fun setSelectedMotionMusicFilename(name: String) {
        _selectedMotionMusicFilename.value = name
        prefs.edit().putString("selectedMotionMusicFilename", name).apply()
    }

    fun setSelectedMotionMusicList(list: List<String>) {
        val trimmed = list.take(10)
        _selectedMotionMusicList.value = trimmed
        prefs.edit().putString("selectedMotionMusicListJSON", json.encodeToString(trimmed)).apply()
    }

    fun setMotionMusicEnabled(enabled: Boolean) {
        _motionMusicEnabled.value = enabled
        prefs.edit().putBoolean("motionMusicEnabled", enabled).apply()
    }

    fun setSelectedSlideshowMusicFilename(name: String) {
        _selectedSlideshowMusicFilename.value = name
        prefs.edit().putString("selectedSlideshowMusicFilename", name).apply()
    }

    fun setSlideshowInterval(sec: Float) {
        _slideshowInterval.value = sec
        prefs.edit().putFloat("slideshowInterval", sec).apply()
    }

    fun setGeminiApiKey(key: String) {
        _geminiApiKey.value = key
        prefs.edit().putString("geminiApiKey", key).apply()
    }

    fun setOpenaiApiKey(key: String) {
        _openaiApiKey.value = key
        prefs.edit().putString("openaiApiKey", key).apply()
    }

    fun setVideoDuckOriginalVolume(vol: Float) {
        _videoDuckOriginalVolume.value = vol
        prefs.edit().putFloat("videoDuckOriginalVolume", vol).apply()
    }

    fun setVideoOverlayVolume(vol: Float) {
        _videoOverlayVolume.value = vol
        prefs.edit().putFloat("videoOverlayVolume", vol).apply()
    }

    private fun decodeStringList(raw: String?): List<String> {
        if (raw.isNullOrBlank()) return emptyList()
        return runCatching { json.decodeFromString<List<String>>(raw) }.getOrDefault(emptyList())
    }
}
