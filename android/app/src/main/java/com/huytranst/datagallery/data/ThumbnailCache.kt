package com.huytranst.datagallery.data

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.util.LruCache
import com.huytranst.datagallery.models.MediaItem
import com.huytranst.datagallery.models.MediaType
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File

object ThumbnailCache {
    private val cache: LruCache<String, Bitmap> = object : LruCache<String, Bitmap>(
        (Runtime.getRuntime().maxMemory() / 1024 / 8).toInt().coerceAtLeast(16 * 1024)
    ) {
        override fun sizeOf(key: String, value: Bitmap): Int = value.byteCount / 1024
    }

    fun invalidate(file: File) {
        val prefix = file.absolutePath
        cache.snapshot().keys.filter { it.startsWith(prefix) }.forEach { cache.remove(it) }
    }

    suspend fun getThumbnail(item: MediaItem, maxSize: Int = 360): Bitmap? = withContext(Dispatchers.IO) {
        val key = "${item.file.absolutePath}_${item.file.lastModified()}_$maxSize"
        cache.get(key)?.let { return@withContext it }

        val bmp = when (item.type) {
            MediaType.IMAGE -> decodeSampledBitmap(item.file, maxSize)
            MediaType.VIDEO -> extractVideoFrame(item.file, maxSize)
        }
        if (bmp != null) {
            cache.put(key, bmp)
        }
        bmp
    }

    fun decodeSampledBitmap(file: File, maxSize: Int): Bitmap? {
        return runCatching {
            val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(file.absolutePath, opts)
            var inSample = 1
            val maxDim = maxOf(opts.outWidth, opts.outHeight)
            while (maxDim / inSample > maxSize * 2) {
                inSample *= 2
            }
            val decodeOpts = BitmapFactory.Options().apply {
                inSampleSize = inSample
                inPreferredConfig = Bitmap.Config.ARGB_8888
            }
            BitmapFactory.decodeFile(file.absolutePath, decodeOpts)
        }.getOrNull()
    }

    private fun extractVideoFrame(file: File, maxSize: Int): Bitmap? {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(file.absolutePath)
            val raw = retriever.getFrameAtTime(500_000, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                ?: retriever.frameAtTime
            if (raw != null && maxOf(raw.width, raw.height) > maxSize) {
                val scale = maxSize.toFloat() / maxOf(raw.width, raw.height)
                Bitmap.createScaledBitmap(
                    raw,
                    (raw.width * scale).toInt().coerceAtLeast(1),
                    (raw.height * scale).toInt().coerceAtLeast(1),
                    true
                )
            } else {
                raw
            }
        } catch (_: Throwable) {
            null
        } finally {
            runCatching { retriever.release() }
        }
    }
}
