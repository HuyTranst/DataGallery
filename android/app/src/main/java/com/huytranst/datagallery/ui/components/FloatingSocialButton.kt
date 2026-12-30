package com.huytranst.datagallery.ui.components

import android.content.Intent
import android.net.Uri
import androidx.compose.animation.core.*
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CameraAlt
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.Public
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.huytranst.datagallery.data.VaultManager
import kotlin.math.roundToInt

/**
 * Biểu tượng nổi TikTok / Facebook / Instagram có thể kéo thả tự do, ưu tiên TikTok -> Facebook -> Instagram.
 */
@Composable
fun FloatingSocialButton(
    albumName: String?,
    vaultManager: VaultManager,
    modifier: Modifier = Modifier
) {
    if (albumName.isNullOrBlank()) return
    val info = remember(albumName) { vaultManager.loadAlbumInfo(albumName) }
    val context = LocalContext.current

    val target = remember(info) {
        when {
            info.tiktok.isNotBlank() -> Triple("TikTok", info.tiktok.trim(), "tiktok")
            info.facebook.isNotBlank() -> Triple("Facebook", info.facebook.trim(), "fb")
            info.instagram.isNotBlank() -> Triple("Instagram", info.instagram.trim(), "ig")
            else -> null
        }
    } ?: return

    var offsetX by remember { mutableFloatStateOf(0f) }
    var offsetY by remember { mutableFloatStateOf(0f) }

    val pulseTransition = rememberInfiniteTransition(label = "socialPulse")
    val pulseScale by pulseTransition.animateFloat(
        initialValue = 0.96f,
        targetValue = 1.07f,
        animationSpec = infiniteRepeatable(
            animation = tween(1100, easing = FastOutSlowInEasing),
            repeatMode = RepeatMode.Reverse
        ),
        label = "pulseScale"
    )

    val gradient = when (target.third) {
        "tiktok" -> Brush.linearGradient(listOf(Color(0xFF00F2EA), Color(0xFF111111), Color(0xFFFF0050)))
        "fb" -> Brush.linearGradient(listOf(Color(0xFF1877F2), Color(0xFF0A54C2)))
        else -> Brush.linearGradient(listOf(Color(0xFFF58529), Color(0xFFDD2A7B), Color(0xFF8134AF)))
    }

    Box(
        modifier = modifier
            .offset { IntOffset(offsetX.roundToInt(), offsetY.roundToInt()) }
            .pointerInput(Unit) {
                detectDragGestures { change, dragAmount ->
                    change.consume()
                    offsetX += dragAmount.x
                    offsetY += dragAmount.y
                }
            }
            .scale(pulseScale)
            .size(54.dp)
            .shadow(8.dp, CircleShape)
            .clip(CircleShape)
            .background(gradient)
            .border(1.5.dp, Color.White.opacityCompat(0.75f), CircleShape)
            .clickable {
                val raw = target.second
                val url = when {
                    raw.startsWith("http://") || raw.startsWith("https://") -> raw
                    target.third == "tiktok" -> "https://www.tiktok.com/@${raw.removePrefix("@")}"
                    target.third == "fb" -> "https://www.facebook.com/$raw"
                    else -> "https://www.instagram.com/${raw.removePrefix("@")}"
                }
                runCatching {
                    context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                }
            },
        contentAlignment = Alignment.Center
    ) {
        when (target.third) {
            "tiktok" -> Icon(Icons.Default.MusicNote, contentDescription = "TikTok", tint = Color.White, modifier = Modifier.size(26.dp))
            "fb" -> Text("f", color = Color.White, fontSize = 26.sp, fontWeight = FontWeight.ExtraBold)
            else -> Icon(Icons.Default.CameraAlt, contentDescription = "Instagram", tint = Color.White, modifier = Modifier.size(24.dp))
        }
    }
}

private fun Color.opacityCompat(alpha: Float): Color = copy(alpha = alpha)
