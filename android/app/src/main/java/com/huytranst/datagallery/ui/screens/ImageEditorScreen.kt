package com.huytranst.datagallery.ui.screens

import android.graphics.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.segmentation.Segmentation
import com.google.mlkit.vision.segmentation.selfie.SelfieSegmenterOptions
import com.huytranst.datagallery.data.AppSettings
import com.huytranst.datagallery.data.ThumbnailCache
import com.huytranst.datagallery.data.VaultManager
import com.huytranst.datagallery.models.MediaItem
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.io.FileOutputStream
import kotlin.coroutines.resume
import kotlin.math.*

private enum class EditorTool(val title: String) {
    ADJUST("Chỉnh ảnh"),
    CROP("Crop"),
    LEG_STRETCH("Kéo chân"),
    OUTPAINT("Bung rộng AI"),
    BLUSH("Tô hồng"),
    BLEND("Liền lạc")
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ImageEditorScreen(
    item: MediaItem,
    vaultManager: VaultManager,
    settings: AppSettings,
    onSaved: () -> Unit,
    onBack: () -> Unit
) {
    val scope = rememberCoroutineScope()
    var baseBitmap by remember { mutableStateOf<Bitmap?>(null) }
    var workingBitmap by remember { mutableStateOf<Bitmap?>(null) }
    var personMask by remember { mutableStateOf<FloatArray?>(null) }
    var activeTool by remember { mutableStateOf(EditorTool.ADJUST) }
    var isProcessing by remember { mutableStateOf(false) }

    // Adjust sliders
    var smoothSkin by remember { mutableFloatStateOf(0f) }
    var sharpen by remember { mutableFloatStateOf(0f) }
    var brightness by remember { mutableFloatStateOf(0f) }
    var contrast by remember { mutableFloatStateOf(1f) }
    var saturation by remember { mutableFloatStateOf(1f) }
    var personOnlyBright by remember { mutableStateOf(false) }

    // Zoom & pan
    var zoomScale by remember { mutableFloatStateOf(1f) }
    var panX by remember { mutableFloatStateOf(0f) }
    var panY by remember { mutableFloatStateOf(0f) }

    // Crop normalized box (0..1)
    var cropLeft by remember { mutableFloatStateOf(0.05f) }
    var cropTop by remember { mutableFloatStateOf(0.05f) }
    var cropRight by remember { mutableFloatStateOf(0.95f) }
    var cropBottom by remember { mutableFloatStateOf(0.95f) }

    // Leg stretch normalized (topY can go to 0.0)
    var stretchTopY by remember { mutableFloatStateOf(0.50f) }
    var stretchBottomY by remember { mutableFloatStateOf(0.95f) }
    var stretchAmount by remember { mutableFloatStateOf(0.20f) }

    // Outpaint
    var outpaintTop by remember { mutableStateOf(true) }
    var outpaintRatio by remember { mutableFloatStateOf(0.25f) }

    // Blush / Color Tint circle
    var blushCenter by remember { mutableStateOf(Offset(0.5f, 0.45f)) }
    var blushRadius by remember { mutableFloatStateOf(0.16f) }
    var blushAmount by remember { mutableFloatStateOf(0.35f) }

    var statusMsg by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(item.path) {
        val loaded = withContext(Dispatchers.IO) {
            ThumbnailCache.decodeSampledBitmap(item.file, 1600)
        }
        baseBitmap = loaded
        workingBitmap = loaded
        if (loaded != null) {
            personMask = detectSelfieMask(loaded)
        }
    }

    fun applyAdjustments() {
        val src = baseBitmap ?: return
        isProcessing = true
        scope.launch {
            val out = withContext(Dispatchers.Default) {
                processAdjustmentsBitmap(
                    src = src,
                    smoothSkin = smoothSkin,
                    sharpen = sharpen,
                    brightness = brightness,
                    contrast = contrast,
                    saturation = saturation,
                    personOnly = personOnlyBright,
                    mask = personMask
                )
            }
            workingBitmap = out
            isProcessing = false
        }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                navigationIcon = {
                    TextButton(onClick = onBack) { Text("Hủy", color = Color.White) }
                },
                title = { Text("Chỉnh sửa ảnh", fontWeight = FontWeight.Bold) },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Black, titleContentColor = Color.White),
                actions = {
                    TextButton(onClick = {
                        smoothSkin = 0f; sharpen = 0f; brightness = 0f; contrast = 1f; saturation = 1f
                        workingBitmap = baseBitmap
                    }) { Text("Đặt lại", color = Color.Cyan) }

                    TextButton(onClick = {
                        val toSave = workingBitmap ?: return@TextButton
                        scope.launch {
                            isProcessing = true
                            withContext(Dispatchers.IO) {
                                FileOutputStream(item.file).use { fos ->
                                    toSave.compress(Bitmap.CompressFormat.JPEG, 94, fos)
                                }
                                ThumbnailCache.invalidate(item.file)
                            }
                            vaultManager.reloadData()
                            isProcessing = false
                            onSaved()
                            onBack()
                        }
                    }) { Text("Lưu", color = Color(0xFF38BDF8), fontWeight = FontWeight.Bold) }
                }
            )
        },
        containerColor = Color.Black
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
        ) {
            // Preview canvas
            Box(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .pointerInput(activeTool) {
                        if (activeTool == EditorTool.ADJUST || activeTool == EditorTool.OUTPAINT || activeTool == EditorTool.BLEND) {
                            detectTransformGestures { _, pan, zoom, _ ->
                                zoomScale = (zoomScale * zoom).coerceIn(1f, 4f)
                                if (zoomScale > 1f) {
                                    panX += pan.x; panY += pan.y
                                } else {
                                    panX = 0f; panY = 0f
                                }
                            }
                        } else {
                            detectDragGestures { change, drag ->
                                change.consume()
                                val dx = drag.x / size.width.coerceAtLeast(1)
                                val dy = drag.y / size.height.coerceAtLeast(1)
                                when (activeTool) {
                                    EditorTool.CROP -> {
                                        val px = change.position.x / size.width.coerceAtLeast(1)
                                        val py = change.position.y / size.height.coerceAtLeast(1)
                                        if (abs(px - cropLeft) < abs(px - cropRight)) {
                                            cropLeft = (cropLeft + dx).coerceIn(0f, cropRight - 0.1f)
                                        } else {
                                            cropRight = (cropRight + dx).coerceIn(cropLeft + 0.1f, 1f)
                                        }
                                        if (abs(py - cropTop) < abs(py - cropBottom)) {
                                            cropTop = (cropTop + dy).coerceIn(0f, cropBottom - 0.1f)
                                        } else {
                                            cropBottom = (cropBottom + dy).coerceIn(cropTop + 0.1f, 1f)
                                        }
                                    }
                                    EditorTool.LEG_STRETCH -> {
                                        val py = change.position.y / size.height.coerceAtLeast(1)
                                        if (abs(py - stretchTopY) < abs(py - stretchBottomY)) {
                                            stretchTopY = (stretchTopY + dy).coerceIn(0.0f, stretchBottomY - 0.08f)
                                        } else {
                                            stretchBottomY = (stretchBottomY + dy).coerceIn(stretchTopY + 0.08f, 1.0f)
                                        }
                                    }
                                    EditorTool.BLUSH -> {
                                        blushCenter = Offset(
                                            (blushCenter.x + dx).coerceIn(0.05f, 0.95f),
                                            (blushCenter.y + dy).coerceIn(0.05f, 0.95f)
                                        )
                                    }
                                    else -> {}
                                }
                            }
                        }
                    },
                contentAlignment = Alignment.Center
            ) {
                workingBitmap?.let { bmp ->
                    Image(
                        bitmap = bmp.asImageBitmap(),
                        contentDescription = null,
                        contentScale = ContentScale.Fit,
                        modifier = Modifier
                            .fillMaxSize()
                            .graphicsLayer(scaleX = zoomScale, scaleY = zoomScale, translationX = panX, translationY = panY)
                    )
                }

                // Overlays for Crop / LegStretch / Blush
                Canvas(modifier = Modifier.fillMaxSize()) {
                    when (activeTool) {
                        EditorTool.CROP -> {
                            drawRect(
                                color = Color.Cyan,
                                topLeft = Offset(cropLeft * size.width, cropTop * size.height),
                                size = Size((cropRight - cropLeft) * size.width, (cropBottom - cropTop) * size.height),
                                style = Stroke(width = 3.dp.toPx())
                            )
                        }
                        EditorTool.LEG_STRETCH -> {
                            drawRect(
                                color = Color.Yellow,
                                topLeft = Offset(0f, stretchTopY * size.height),
                                size = Size(size.width, (stretchBottomY - stretchTopY) * size.height),
                                style = Stroke(width = 3.dp.toPx())
                            )
                        }
                        EditorTool.BLUSH -> {
                            drawCircle(
                                color = Color(0xFFFF4D8D),
                                radius = blushRadius * min(size.width, size.height),
                                center = Offset(blushCenter.x * size.width, blushCenter.y * size.height),
                                style = Stroke(width = 2.5.dp.toPx())
                            )
                        }
                        else -> {}
                    }
                }

                if (isProcessing) {
                    CircularProgressIndicator(color = Color.Cyan)
                }
            }

            // Tool bar
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState())
                    .background(Color(0xFF141414))
                    .padding(horizontal = 10.dp, vertical = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                EditorTool.entries.forEach { tool ->
                    FilterChip(
                        selected = activeTool == tool,
                        onClick = { activeTool = tool },
                        label = { Text(tool.title, fontSize = 12.sp) }
                    )
                }
            }

            // Controls panel
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(Color(0xFF111111))
                    .padding(12.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                when (activeTool) {
                    EditorTool.ADJUST -> {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Button(onClick = {
                                smoothSkin = 0.45f; sharpen = 0.35f; contrast = 1.08f; saturation = 1.08f
                                applyAdjustments()
                            }) { Text("Auto AI", fontSize = 12.sp) }

                            FilterChip(
                                selected = personOnlyBright,
                                onClick = { personOnlyBright = !personOnlyBright; applyAdjustments() },
                                label = { Text("Chỉ chỉnh người", fontSize = 12.sp) }
                            )
                        }
                        EditorSlider("Mịn da", smoothSkin, 0f..1f) { smoothSkin = it; applyAdjustments() }
                        EditorSlider("Độ nét", sharpen, 0f..1f) { sharpen = it; applyAdjustments() }
                        EditorSlider("Độ sáng", brightness, -0.4f..0.4f) { brightness = it; applyAdjustments() }
                        EditorSlider("Tương phản", contrast, 0.5f..1.6f) { contrast = it; applyAdjustments() }
                    }
                    EditorTool.CROP -> {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Button(onClick = {
                                val src = workingBitmap ?: return@Button
                                val x = (cropLeft * src.width).toInt().coerceIn(0, src.width - 10)
                                val y = (cropTop * src.height).toInt().coerceIn(0, src.height - 10)
                                val w = ((cropRight - cropLeft) * src.width).toInt().coerceIn(10, src.width - x)
                                val h = ((cropBottom - cropTop) * src.height).toInt().coerceIn(10, src.height - y)
                                val cropped = Bitmap.createBitmap(src, x, y, w, h)
                                baseBitmap = cropped
                                workingBitmap = cropped
                                cropLeft = 0f; cropTop = 0f; cropRight = 1f; cropBottom = 1f
                            }) { Text("Cắt ảnh") }

                            OutlinedButton(onClick = {
                                cropLeft = 0.15f; cropRight = 0.85f; cropTop = 0f; cropBottom = 1f
                            }) { Text("Tỷ lệ ĐT") }
                        }
                    }
                    EditorTool.LEG_STRETCH -> {
                        EditorSlider("Độ kéo dài chân", stretchAmount, 0.05f..0.6f) { stretchAmount = it }
                        Button(onClick = {
                            val src = workingBitmap ?: return@Button
                            scope.launch {
                                isProcessing = true
                                val stretched = withContext(Dispatchers.Default) {
                                    applyLegStretch(src, stretchTopY, stretchBottomY, stretchAmount)
                                }
                                baseBitmap = stretched
                                workingBitmap = stretched
                                isProcessing = false
                            }
                        }) { Text("Áp dụng kéo dài chân") }
                    }
                    EditorTool.OUTPAINT -> {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            FilterChip(selected = outpaintTop, onClick = { outpaintTop = true }, label = { Text("Bung phía trên") })
                            FilterChip(selected = !outpaintTop, onClick = { outpaintTop = false }, label = { Text("Bung phía dưới") })
                        }
                        EditorSlider("Mức bung rộng", outpaintRatio, 0.10f..0.60f) { outpaintRatio = it }
                        Button(onClick = {
                            val src = workingBitmap ?: return@Button
                            scope.launch {
                                isProcessing = true
                                val expanded = withContext(Dispatchers.Default) {
                                    applyLocalOutpaint(src, outpaintTop, outpaintRatio, personMask)
                                }
                                baseBitmap = expanded
                                workingBitmap = expanded
                                isProcessing = false
                            }
                        }) { Text("Bung rộng (AI Local)") }
                    }
                    EditorTool.BLUSH -> {
                        EditorSlider("Cỡ vùng tô hồng", blushRadius, 0.06f..0.40f) { blushRadius = it }
                        EditorSlider("Độ hồng da", blushAmount, 0.1f..1.0f) { blushAmount = it }
                        Button(onClick = {
                            val src = workingBitmap ?: return@Button
                            scope.launch {
                                isProcessing = true
                                val out = withContext(Dispatchers.Default) {
                                    applyFeatheredBlush(src, blushCenter, blushRadius, blushAmount)
                                }
                                baseBitmap = out
                                workingBitmap = out
                                isProcessing = false
                            }
                        }) { Text("Áp dụng tô hồng") }
                    }
                    EditorTool.BLEND -> {
                        Text("Tự động đồng bộ màu da & làm mịn khớp nối ảnh ghép.", color = Color.Gray, fontSize = 12.sp)
                        Button(onClick = {
                            val src = workingBitmap ?: return@Button
                            scope.launch {
                                isProcessing = true
                                val out = withContext(Dispatchers.Default) {
                                    applySeamlessNeckBlend(src)
                                }
                                baseBitmap = out
                                workingBitmap = out
                                isProcessing = false
                            }
                        }) { Text("Làm liền lạc ảnh") }
                    }
                }
            }
        }
    }
}

@Composable
private fun EditorSlider(title: String, value: Float, range: ClosedFloatingPointRange<Float>, onChange: (Float) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(title, color = Color.White, fontSize = 12.sp, modifier = Modifier.width(105.dp))
        Slider(value = value, onValueChange = onChange, valueRange = range, modifier = Modifier.weight(1f))
        Text("%.2f".format(value), color = Color.Cyan, fontSize = 11.sp, modifier = Modifier.width(40.dp))
    }
}

private suspend fun detectSelfieMask(bitmap: Bitmap): FloatArray? = suspendCancellableCoroutine { cont ->
    val opts = SelfieSegmenterOptions.Builder()
        .setDetectorMode(SelfieSegmenterOptions.SINGLE_IMAGE_MODE)
        .build()
    val segmenter = Segmentation.getClient(opts)
    segmenter.process(InputImage.fromBitmap(bitmap, 0))
        .addOnSuccessListener { mask ->
            val buf = mask.buffer
            val w = mask.width
            val h = mask.height
            val arr = FloatArray(w * h)
            buf.rewind()
            for (i in arr.indices) {
                arr[i] = buf.float
            }
            if (cont.isActive) cont.resume(arr)
        }
        .addOnFailureListener {
            if (cont.isActive) cont.resume(null)
        }
}

private fun processAdjustmentsBitmap(
    src: Bitmap,
    smoothSkin: Float,
    sharpen: Float,
    brightness: Float,
    contrast: Float,
    saturation: Float,
    personOnly: Boolean,
    mask: FloatArray?
): Bitmap {
    val w = src.width
    val h = src.height
    val pixels = IntArray(w * h)
    src.getPixels(pixels, 0, w, 0, 0, w, h)
    val out = pixels.clone()

    // Skin-aware smoothing (chỉ làm mịn vùng màu da & giữ nét biên)
    if (smoothSkin > 0.02f) {
        val radius = 2
        val strength = smoothSkin * 0.78f
        for (y in radius until h - radius) {
            for (x in radius until w - radius) {
                val c = pixels[y * w + x]
                val r = (c shr 16) and 0xFF
                val g = (c shr 8) and 0xFF
                val b = c and 0xFF
                val isSkin = r > 90 && g > 40 && b > 20 && (r - g) > 10 && r > b
                if (!isSkin) continue
                var sr = 0f; var sg = 0f; var sb = 0f; var wt = 0f
                for (dy in -radius..radius) {
                    for (dx in -radius..radius) {
                        val nc = pixels[(y + dy) * w + (x + dx)]
                        val nr = (nc shr 16) and 0xFF
                        val ng = (nc shr 8) and 0xFF
                        val nb = nc and 0xFF
                        val diff = abs(nr - r) + abs(ng - g) + abs(nb - b)
                        if (diff < 65) {
                            sr += nr; sg += ng; sb += nb; wt += 1f
                        }
                    }
                }
                if (wt > 0f) {
                    val rr = (r * (1f - strength) + (sr / wt) * strength).toInt().coerceIn(0, 255)
                    val gg = (g * (1f - strength) + (sg / wt) * strength).toInt().coerceIn(0, 255)
                    val bb = (b * (1f - strength) + (sb / wt) * strength).toInt().coerceIn(0, 255)
                    out[y * w + x] = (0xFF shl 24) or (rr shl 16) or (gg shl 8) or bb
                }
            }
        }
    }

    // Brightness, Contrast, Saturation (+ personOnly mask)
    val bOffset = brightness * 255f
    for (i in out.indices) {
        val c = out[i]
        var r = ((c shr 16) and 0xFF).toFloat()
        var g = ((c shr 8) and 0xFF).toFloat()
        var b = (c and 0xFF).toFloat()

        val maskWeight = if (personOnly && mask != null && mask.size == w * h) mask[i] else 1f
        val effB = bOffset * maskWeight

        r = (r - 128f) * contrast + 128f + effB
        g = (g - 128f) * contrast + 128f + effB
        b = (b - 128f) * contrast + 128f + effB

        if (saturation != 1f) {
            val luma = 0.299f * r + 0.587f * g + 0.114f * b
            r = luma + (r - luma) * saturation
            g = luma + (g - luma) * saturation
            b = luma + (b - luma) * saturation
        }

        val ri = r.toInt().coerceIn(0, 255)
        val gi = g.toInt().coerceIn(0, 255)
        val bi = b.toInt().coerceIn(0, 255)
        out[i] = (0xFF shl 24) or (ri shl 16) or (gi shl 8) or bi
    }

    // Sharpen
    if (sharpen > 0.02f) {
        val copy = out.clone()
        val k = sharpen * 0.6f
        for (y in 1 until h - 1) {
            for (x in 1 until w - 1) {
                val c = copy[y * w + x]
                val up = copy[(y - 1) * w + x]
                val dn = copy[(y + 1) * w + x]
                val lf = copy[y * w + (x - 1)]
                val rt = copy[y * w + (x + 1)]
                fun ch(shift: Int): Int {
                    val v = ((c shr shift) and 0xFF) * (1 + 4 * k) -
                        (((up shr shift) and 0xFF) + ((dn shr shift) and 0xFF) +
                            ((lf shr shift) and 0xFF) + ((rt shr shift) and 0xFF)) * k
                    return v.toInt().coerceIn(0, 255)
                }
                out[y * w + x] = (0xFF shl 24) or (ch(16) shl 16) or (ch(8) shl 8) or ch(0)
            }
        }
    }

    return Bitmap.createBitmap(out, w, h, Bitmap.Config.ARGB_8888)
}

private fun applyLegStretch(src: Bitmap, topNorm: Float, bottomNorm: Float, amount: Float): Bitmap {
    val w = src.width
    val h = src.height
    val topPx = (topNorm * h).toInt().coerceIn(0, h - 10)
    val botPx = (bottomNorm * h).toInt().coerceIn(topPx + 10, h)
    val regionH = botPx - topPx
    val extraH = (regionH * amount).toInt().coerceAtLeast(1)
    val newH = h + extraH

    val result = Bitmap.createBitmap(w, newH, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(result)
    if (topPx > 0) {
        canvas.drawBitmap(src, Rect(0, 0, w, topPx), Rect(0, 0, w, topPx), null)
    }
    canvas.drawBitmap(src, Rect(0, topPx, w, botPx), Rect(0, topPx, w, botPx + extraH), Paint(Paint.FILTER_BITMAP_FLAG))
    if (botPx < h) {
        canvas.drawBitmap(src, Rect(0, botPx, w, h), Rect(0, botPx + extraH, w, newH), null)
    }
    return result
}

private fun applyLocalOutpaint(src: Bitmap, expandTop: Boolean, ratio: Float, mask: FloatArray?): Bitmap {
    val w = src.width
    val h = src.height
    val addH = (h * ratio).toInt().coerceAtLeast(24)
    val newH = h + addH

    val edgeRow = if (expandTop) 0 else h - 1
    val innerRow = if (expandTop) min(h - 1, 16) else max(0, h - 17)
    val colR = FloatArray(w)
    val colG = FloatArray(w)
    val colB = FloatArray(w)
    val gradR = FloatArray(w)
    val gradG = FloatArray(w)
    val gradB = FloatArray(w)

    for (x in 0 until w) {
        val ec = src.getPixel(x, edgeRow)
        val ic = src.getPixel(x, innerRow)
        colR[x] = Color.red(ec) * 255f
        colG[x] = Color.green(ec) * 255f
        colB[x] = Color.blue(ec) * 255f
        // Note: android.graphics.Color.red() returns 0..255 Int
        colR[x] = android.graphics.Color.red(ec).toFloat()
        colG[x] = android.graphics.Color.green(ec).toFloat()
        colB[x] = android.graphics.Color.blue(ec).toFloat()
        gradR[x] = (colR[x] - android.graphics.Color.red(ic)) * 0.35f
        gradG[x] = (colG[x] - android.graphics.Color.green(ic)) * 0.35f
        gradB[x] = (colB[x] - android.graphics.Color.blue(ic)) * 0.35f
    }

    val extPixels = IntArray(w * addH)
    for (row in 0 until addH) {
        val distFrac = if (expandTop) (addH - 1 - row).toFloat() / max(1, addH - 1) else row.toFloat() / max(1, addH - 1)
        val smoothR = (distFrac * 18f).toInt()
        for (col in 0 until w) {
            val cL = max(0, col - smoothR)
            val cR = min(w - 1, col + smoothR)
            val baseR = colR[col] * 0.5f + colR[cL] * 0.25f + colR[cR] * 0.25f
            val baseG = colG[col] * 0.5f + colG[cL] * 0.25f + colG[cR] * 0.25f
            val baseB = colB[col] * 0.5f + colB[cL] * 0.25f + colB[cR] * 0.25f
            val r = (baseR + gradR[col] * distFrac).toInt().coerceIn(0, 255)
            val g = (baseG + gradG[col] * distFrac).toInt().coerceIn(0, 255)
            val b = (baseB + gradB[col] * distFrac).toInt().coerceIn(0, 255)
            extPixels[row * w + col] = (0xFF shl 24) or (r shl 16) or (g shl 8) or b
        }
    }

    val extBmp = Bitmap.createBitmap(extPixels, w, addH, Bitmap.Config.ARGB_8888)
    val result = Bitmap.createBitmap(w, newH, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(result)
    if (expandTop) {
        canvas.drawBitmap(extBmp, 0f, 0f, null)
        canvas.drawBitmap(src, 0f, addH.toFloat(), null)
    } else {
        canvas.drawBitmap(src, 0f, 0f, null)
        canvas.drawBitmap(extBmp, 0f, h.toFloat(), null)
    }
    extBmp.recycle()
    return result
}

private fun applyFeatheredBlush(src: Bitmap, center: Offset, radiusNorm: Float, amount: Float): Bitmap {
    val w = src.width
    val h = src.height
    val pixels = IntArray(w * h)
    src.getPixels(pixels, 0, w, 0, 0, w, h)
    val cx = center.x * w
    val cy = center.y * h
    val rad = radiusNorm * min(w, h)

    for (y in 0 until h) {
        for (x in 0 until w) {
            val d = hypot(x - cx, y - cy) / max(1f, rad)
            if (d < 1f) {
                val feather = (1f - d * d).pow(1.6f) * amount
                val c = pixels[y * w + x]
                val r = (android.graphics.Color.red(c) + feather * 42f).toInt().coerceIn(0, 255)
                val g = (android.graphics.Color.green(c) - feather * 8f).toInt().coerceIn(0, 255)
                val b = (android.graphics.Color.blue(c) - feather * 4f).toInt().coerceIn(0, 255)
                pixels[y * w + x] = (0xFF shl 24) or (r shl 16) or (g shl 8) or b
            }
        }
    }
    return Bitmap.createBitmap(pixels, w, h, Bitmap.Config.ARGB_8888)
}

private fun applySeamlessNeckBlend(src: Bitmap): Bitmap {
    val w = src.width
    val h = src.height
    val pixels = IntArray(w * h)
    src.getPixels(pixels, 0, w, 0, 0, w, h)
    val midY = (h * 0.42f).toInt().coerceIn(10, h - 10)
    val band = max(8, h / 18)

    for (y in max(1, midY - band) until min(h - 1, midY + band)) {
        val dist = abs(y - midY).toFloat() / band
        val weight = (1f - dist) * 0.55f
        for (x in 1 until w - 1) {
            val c = pixels[y * w + x]
            val up = pixels[max(0, y - 3) * w + x]
            val dn = pixels[min(h - 1, y + 3) * w + x]
            val r = (android.graphics.Color.red(c) * (1f - weight) + (android.graphics.Color.red(up) + android.graphics.Color.red(dn)) * 0.5f * weight).toInt().coerceIn(0, 255)
            val g = (android.graphics.Color.green(c) * (1f - weight) + (android.graphics.Color.green(up) + android.graphics.Color.green(dn)) * 0.5f * weight).toInt().coerceIn(0, 255)
            val b = (android.graphics.Color.blue(c) * (1f - weight) + (android.graphics.Color.blue(up) + android.graphics.Color.blue(dn)) * 0.5f * weight).toInt().coerceIn(0, 255)
            pixels[y * w + x] = (0xFF shl 24) or (r shl 16) or (g shl 8) or b
        }
    }
    return Bitmap.createBitmap(pixels, w, h, Bitmap.Config.ARGB_8888)
}
