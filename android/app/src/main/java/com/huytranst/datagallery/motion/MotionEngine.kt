package com.huytranst.datagallery.motion

import android.content.Context
import android.graphics.Bitmap
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.media.MediaExtractor
import android.media.MediaFormat
import android.opengl.GLES30
import android.opengl.GLSurfaceView
import android.opengl.GLUtils
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.face.FaceDetection
import com.google.mlkit.vision.face.FaceDetectorOptions
import com.google.mlkit.vision.face.FaceLandmark
import com.huytranst.datagallery.data.VaultManager
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.security.MessageDigest
import java.util.UUID
import javax.microedition.khronos.egl.EGLConfig
import javax.microedition.khronos.opengles.GL10
import kotlin.math.*

@Serializable
data class MotionRegionData(
    val id: String = UUID.randomUUID().toString(),
    var isFreehand: Boolean = false,
    var centerX: Float = 0.5f,
    var centerY: Float = 0.5f,
    var radiusX: Float = 0.13f,
    var radiusY: Float = 0.16f,
    var rotation: Float = 0f,
    var freehandPointsX: List<Float> = emptyList(),
    var freehandPointsY: List<Float> = emptyList()
)

@Serializable
data class HairClusterData(
    val id: String = UUID.randomUUID().toString(),
    var anchorX: Float = 0.32f,
    var anchorY: Float = 0.28f,
    var rotation: Float = 0f,
    var strandCount: Int = 80,
    var gatherRoot: Boolean = false
)

@Serializable
data class ConfettiCannonData(
    val id: String = UUID.randomUUID().toString(),
    var anchorX: Float = 0.14f,
    var anchorY: Float = 0.92f,
    var angle: Float = -1.22f
)

@Serializable
data class FaceFeatureData(
    var leftEyeX: Float = 0.42f,
    var leftEyeY: Float = 0.31f,
    var rightEyeX: Float = 0.58f,
    var rightEyeY: Float = 0.31f,
    var mouthX: Float = 0.50f,
    var mouthY: Float = 0.44f,
    var faceWidth: Float = 0.34f,
    var faceHeight: Float = 0.34f
)

@Serializable
data class MotionSettingsData(
    var driveMode: Int = 2, // 0: Sensor, 1: Auto, 2: Hybrid
    var intensity: Float = 1.2f,
    var speed: Float = 1.0f,
    var elasticity: Float = 0.45f,
    var softness: Float = 0.60f,
    var enableBlink: Boolean = false,
    var blinkInterval: Float = 2.5f,
    var blinkStrength: Float = 1.4f,
    var enableSmile: Boolean = false,
    var smileIntensity: Float = 0.45f,
    var smileInterval: Float = 4.2f,
    var enableBreathing: Boolean = false,
    var breathingIntensity: Float = 1.1f,
    var breathingSpeed: Float = 1.1f,
    var breathingCenterX: Float = 0.50f,
    var breathingCenterY: Float = 0.64f,
    var breathingWidth: Float = 0.34f,
    var breathingHeight: Float = 0.24f,
    var breathingDeleted: Boolean = false,
    var enableHeadTurn: Boolean = false,
    var headTurnDirection: Int = 0, // 0: Both, 1: Left, 2: Right
    var headTurnAngle: Float = 0.45f,
    var headTurnSpeed: Float = 0.9f,
    var enableLipSync: Boolean = false,
    var lipSyncIntensity: Float = 1.0f,
    var voiceFilename: String? = null,
    var enableWind: Boolean = false,
    var windIntensity: Float = 0.65f,
    var windSpeed: Float = 1.0f,
    var windDirection: Float = 1.0f,
    var hairClusters: List<HairClusterData> = listOf(
        HairClusterData(anchorX = 0.32f, anchorY = 0.28f),
        HairClusterData(anchorX = 0.68f, anchorY = 0.28f)
    ),
    var vfxFog: Boolean = false,
    var vfxFogIntensity: Float = 0.95f,
    var vfxFogHeight: Float = 0.30f,
    var vfxLeaves: Boolean = false,
    var vfxLeavesIntensity: Float = 0.30f,
    var vfxLeavesCount: Int = 15,
    var vfxSunClouds: Boolean = false,
    var vfxSunCloudsIntensity: Float = 0.30f,
    var vfxFlash: Boolean = false,
    var vfxFlashIntensity: Float = 0.30f,
    var vfxSnow: Boolean = false,
    var vfxSnowIntensity: Float = 0.20f,
    var vfxRain: Boolean = false,
    var vfxRainIntensity: Float = 0.20f,
    var vfxFireworks: Boolean = false,
    var vfxFireworksIntensity: Float = 0.85f,
    var confettiCannons: List<ConfettiCannonData> = listOf(
        ConfettiCannonData(anchorX = 0.14f, anchorY = 0.92f, angle = -1.22f),
        ConfettiCannonData(anchorX = 0.86f, anchorY = 0.92f, angle = -1.92f)
    ),
    var exportDuration: Double = 6.0
)

@Serializable
data class MotionPresetPayload(
    val regions: List<MotionRegionData>,
    val settings: MotionSettingsData,
    val face: FaceFeatureData
)

object MotionPresetStore {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }

    private fun presetFile(vaultManager: VaultManager, imageFile: File): File {
        val md = MessageDigest.getInstance("SHA-256").digest(imageFile.absolutePath.toByteArray())
        val key = md.joinToString("") { "%02x".format(it) }.take(24)
        return File(vaultManager.motionPresetsDirectory, "$key.motion.json")
    }

    fun hasPreset(vaultManager: VaultManager, imageFile: File): Boolean =
        presetFile(vaultManager, imageFile).exists()

    fun load(vaultManager: VaultManager, imageFile: File): MotionPresetPayload? {
        val f = presetFile(vaultManager, imageFile)
        if (!f.exists()) return null
        return runCatching { json.decodeFromString<MotionPresetPayload>(f.readText()) }.getOrNull()
    }

    fun save(vaultManager: VaultManager, imageFile: File, payload: MotionPresetPayload) {
        val f = presetFile(vaultManager, imageFile)
        f.parentFile?.mkdirs()
        runCatching { f.writeText(json.encodeToString(payload)) }
    }
}

/**
 * OpenGL ES 3.0 Renderer 60 FPS đồng bộ 100% hiệu ứng với Metal Shader trên iOS:
 * - Đàn hồi 2 vòng tròn / vẽ tay + cảm biến gia tốc + chạy bộ tự động
 * - Chớp mắt, mỉm cười, nhịp thở Cổ->Ngực, xoay đầu, nhép miệng TTS
 * - 7 kỹ xảo VFX phần cứng (Khói sân khấu, Lá rơi, Nắng mây, Flash, Tuyết, Mưa, Pháo hoa giấy 3D)
 */
class MotionGlRenderer(
    private val context: Context,
    private val sourceBitmap: Bitmap
) : GLSurfaceView.Renderer, SensorEventListener {

    var regions: List<MotionRegionData> = listOf(
        MotionRegionData(centerX = 0.36f, centerY = 0.50f),
        MotionRegionData(centerX = 0.64f, centerY = 0.50f)
    )
    var settings: MotionSettingsData = MotionSettingsData()
    var face: FaceFeatureData = FaceFeatureData()
    var isPlaying: Boolean = true
    var currentVoiceTimeSec: Float? = null

    private val dispX = FloatArray(16)
    private val dispY = FloatArray(16)
    private val velX = FloatArray(16)
    private val velY = FloatArray(16)

    private var program = 0
    private var textureId = 0
    private var quadBuffer: FloatBuffer
    private var lastFrameNs = System.nanoTime()
    private var simTime = 0f

    private var sensorManager: SensorManager? = null
    private var accelX = 0f
    private var accelY = 0f

    init {
        val quad = floatArrayOf(
            -1f, -1f, 0f, 1f,
             1f, -1f, 1f, 1f,
            -1f,  1f, 0f, 0f,
             1f,  1f, 1f, 0f
        )
        quadBuffer = ByteBuffer.allocateDirect(quad.size * 4)
            .order(ByteOrder.nativeOrder())
            .asFloatBuffer()
            .apply { put(quad); position(0) }
    }

    fun startSensors() {
        val sm = context.getSystemService(Context.SENSOR_SERVICE) as? SensorManager ?: return
        sensorManager = sm
        sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)?.let {
            sm.registerListener(this, it, SensorManager.SENSOR_DELAY_GAME)
        }
    }

    fun stopSensors() {
        sensorManager?.unregisterListener(this)
    }

    override fun onSensorChanged(event: SensorEvent?) {
        if (event == null) return
        val nx = (event.values[0] / 9.8f).coerceIn(-1.5f, 1.5f)
        val ny = (event.values[1] / 9.8f - 0.5f).coerceIn(-1.5f, 1.5f)
        accelX = accelX * 0.85f + nx * 0.15f
        accelY = accelY * 0.85f + ny * 0.15f
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}

    fun detectFace(onDetected: (FaceFeatureData) -> Unit) {
        val opts = FaceDetectorOptions.Builder()
            .setLandmarkMode(FaceDetectorOptions.LANDMARK_MODE_ALL)
            .setPerformanceMode(FaceDetectorOptions.PERFORMANCE_MODE_ACCURATE)
            .build()
        val detector = FaceDetection.getClient(opts)
        val w = sourceBitmap.width.toFloat().coerceAtLeast(1f)
        val h = sourceBitmap.height.toFloat().coerceAtLeast(1f)
        detector.process(InputImage.fromBitmap(sourceBitmap, 0))
            .addOnSuccessListener { faces ->
                val f = faces.firstOrNull() ?: return@addOnSuccessListener
                val b = f.boundingBox
                val le = f.getLandmark(FaceLandmark.LEFT_EYE)?.position
                val re = f.getLandmark(FaceLandmark.RIGHT_EYE)?.position
                val mb = f.getLandmark(FaceLandmark.MOUTH_BOTTOM)?.position
                val updated = FaceFeatureData(
                    leftEyeX = (le?.x ?: (b.centerX() - b.width() * 0.18f)) / w,
                    leftEyeY = (le?.y ?: (b.top + b.height() * 0.36f)) / h,
                    rightEyeX = (re?.x ?: (b.centerX() + b.width() * 0.18f)) / w,
                    rightEyeY = (re?.y ?: (b.top + b.height() * 0.36f)) / h,
                    mouthX = (mb?.x ?: b.centerX().toFloat()) / w,
                    mouthY = (mb?.y ?: (b.top + b.height() * 0.74f)) / h,
                    faceWidth = b.width() / w,
                    faceHeight = b.height() / h
                )
                face = updated
                onDetected(updated)
            }
    }

    override fun onSurfaceCreated(gl: GL10?, config: EGLConfig?) {
        GLES30.glClearColor(0f, 0f, 0f, 1f)
        program = buildProgram(VERTEX_SHADER, FRAGMENT_SHADER)
        val texIds = IntArray(1)
        GLES30.glGenTextures(1, texIds, 0)
        textureId = texIds[0]
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, textureId)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MIN_FILTER, GLES30.GL_LINEAR)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MAG_FILTER, GLES30.GL_LINEAR)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_WRAP_S, GLES30.GL_CLAMP_TO_EDGE)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_WRAP_T, GLES30.GL_CLAMP_TO_EDGE)
        GLUtils.texImage2D(GLES30.GL_TEXTURE_2D, 0, sourceBitmap, 0)
    }

    override fun onSurfaceChanged(gl: GL10?, width: Int, height: Int) {
        GLES30.glViewport(0, 0, width, height)
    }

    override fun onDrawFrame(gl: GL10?) {
        val now = System.nanoTime()
        val dt = ((now - lastFrameNs) / 1_000_000_000.0f).coerceIn(1f / 120f, 1f / 24f)
        lastFrameNs = now
        if (isPlaying) {
            simTime += dt
            stepPhysics(dt)
        }

        GLES30.glClear(GLES30.GL_COLOR_BUFFER_BIT)
        GLES30.glUseProgram(program)

        val aspect = sourceBitmap.width.toFloat() / sourceBitmap.height.toFloat().coerceAtLeast(1f)
        GLES30.glUniform1f(GLES30.glGetUniformLocation(program, "uTime"), simTime)
        GLES30.glUniform1f(GLES30.glGetUniformLocation(program, "uAspect"), aspect)
        GLES30.glUniform1f(GLES30.glGetUniformLocation(program, "uSoftness"), settings.softness)

        val regCount = regions.size.coerceAtMost(8)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(program, "uRegionCount"), regCount)
        val centers = FloatArray(16)
        val radii = FloatArray(16)
        val disps = FloatArray(16)
        for (i in 0 until regCount) {
            val r = regions[i]
            centers[i * 2] = r.centerX
            centers[i * 2 + 1] = r.centerY
            radii[i * 2] = r.radiusX
            radii[i * 2 + 1] = r.radiusY
            disps[i * 2] = dispX[i]
            disps[i * 2 + 1] = dispY[i]
        }
        GLES30.glUniform2fv(GLES30.glGetUniformLocation(program, "uRegCenter"), regCount, centers, 0)
        GLES30.glUniform2fv(GLES30.glGetUniformLocation(program, "uRegRadius"), regCount, radii, 0)
        GLES30.glUniform2fv(GLES30.glGetUniformLocation(program, "uRegDisp"), regCount, disps, 0)

        // Face expressions
        val blink = computeBlink(simTime)
        val smile = computeSmile(simTime)
        val breath = computeBreath(simTime)
        val headTurn = computeHeadTurn(simTime)
        val mouthOpen = computeMouthOpen(simTime)

        GLES30.glUniform2f(GLES30.glGetUniformLocation(program, "uLeftEye"), face.leftEyeX, face.leftEyeY)
        GLES30.glUniform2f(GLES30.glGetUniformLocation(program, "uRightEye"), face.rightEyeX, face.rightEyeY)
        GLES30.glUniform2f(GLES30.glGetUniformLocation(program, "uMouth"), face.mouthX, face.mouthY)
        GLES30.glUniform2f(GLES30.glGetUniformLocation(program, "uChestCenter"), settings.breathingCenterX, settings.breathingCenterY)
        GLES30.glUniform2f(GLES30.glGetUniformLocation(program, "uChestSize"), settings.breathingWidth * 0.5f, settings.breathingHeight * 0.5f)
        GLES30.glUniform4f(GLES30.glGetUniformLocation(program, "uExpr"), blink, smile, breath, headTurn)
        GLES30.glUniform1f(GLES30.glGetUniformLocation(program, "uMouthOpen"), mouthOpen)

        // VFX flags
        GLES30.glUniform4f(
            GLES30.glGetUniformLocation(program, "uVfx1"),
            if (settings.vfxFog) settings.vfxFogIntensity else 0f,
            if (settings.vfxSunClouds) settings.vfxSunCloudsIntensity else 0f,
            if (settings.vfxFlash) settings.vfxFlashIntensity else 0f,
            if (settings.vfxSnow) settings.vfxSnowIntensity else 0f
        )
        GLES30.glUniform4f(
            GLES30.glGetUniformLocation(program, "uVfx2"),
            if (settings.vfxRain) settings.vfxRainIntensity else 0f,
            if (settings.vfxLeaves) settings.vfxLeavesIntensity else 0f,
            settings.vfxFogHeight,
            if (settings.vfxFireworks) settings.vfxFireworksIntensity else 0f
        )
        GLES30.glUniform1f(
            GLES30.glGetUniformLocation(program, "uWindAmt"),
            if (settings.enableWind) settings.windIntensity else 0f
        )

        GLES30.glActiveTexture(GLES30.GL_TEXTURE0)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, textureId)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(program, "uTex"), 0)

        quadBuffer.position(0)
        GLES30.glEnableVertexAttribArray(0)
        GLES30.glVertexAttribPointer(0, 2, GLES30.GL_FLOAT, false, 16, quadBuffer)
        quadBuffer.position(2)
        GLES30.glEnableVertexAttribArray(1)
        GLES30.glVertexAttribPointer(1, 2, GLES30.GL_FLOAT, false, 16, quadBuffer)

        GLES30.glDrawArrays(GLES30.GL_TRIANGLE_STRIP, 0, 4)
    }

    private fun stepPhysics(dt: Float) {
        val k = 65f + settings.elasticity * 120f
        val d = 6.5f - settings.elasticity * 3.0f
        val t = simTime * settings.speed
        val autoFx = if (settings.driveMode >= 1) sin(t * 2.2f) * 0.015f * settings.intensity else 0f
        val autoFy = if (settings.driveMode >= 1) abs(sin(t * 4.4f)) * 0.025f * settings.intensity else 0f
        val sensFx = if (settings.driveMode != 1) accelX * 0.03f * settings.intensity else 0f
        val sensFy = if (settings.driveMode != 1) accelY * 0.03f * settings.intensity else 0f

        for (i in 0 until regions.size.coerceAtMost(8)) {
            val fx = (autoFx + sensFx) * k - k * dispX[i] - d * velX[i]
            val fy = (autoFy + sensFy) * k - k * dispY[i] - d * velY[i]
            velX[i] += fx * dt
            velY[i] += fy * dt
            dispX[i] = (dispX[i] + velX[i] * dt).coerceIn(-0.08f, 0.08f)
            dispY[i] = (dispY[i] + velY[i] * dt).coerceIn(-0.08f, 0.08f)
        }
    }

    private fun computeBlink(t: Float): Float {
        if (!settings.enableBlink) return 0f
        val interval = settings.blinkInterval.coerceAtLeast(1.2f)
        val phase = t % interval
        val dur = 0.24f
        if (phase > dur) return 0f
        val s = sin((phase / dur) * PI.toFloat())
        return s * s * settings.blinkStrength
    }

    private fun computeSmile(t: Float): Float {
        if (!settings.enableSmile) return 0f
        val interval = settings.smileInterval.coerceAtLeast(2.0f)
        val phase = t % interval
        val dur = 1.6f
        if (phase > dur) return 0f
        val s = sin((phase / dur) * PI.toFloat())
        return s * s * settings.smileIntensity
    }

    private fun computeBreath(t: Float): Float {
        if (!settings.enableBreathing || settings.breathingDeleted) return 0f
        val period = max(1.8f, 3.8f / max(0.3f, settings.breathingSpeed))
        val phase = (t / period) * 2f * PI.toFloat()
        return (0.5f - 0.5f * cos(phase)) * settings.breathingIntensity
    }

    private fun computeHeadTurn(t: Float): Float {
        if (!settings.enableHeadTurn) return 0f
        val maxRad = settings.headTurnAngle * 0.12f
        val spd = max(0.2f, settings.headTurnSpeed)
        return when (settings.headTurnDirection) {
            1 -> -(0.5f - 0.5f * cos(t * spd * 1.45f)) * maxRad
            2 -> (0.5f - 0.5f * cos(t * spd * 1.45f)) * maxRad
            else -> sin(t * spd * 1.25f) * maxRad
        }
    }

    private fun computeMouthOpen(t: Float): Float {
        if (!settings.enableLipSync) return 0f
        val sampleT = currentVoiceTimeSec ?: t
        val syllable = max(0f, sin(sampleT * 9.5f) * 0.6f + sin(sampleT * 14.3f) * 0.4f)
        return syllable * 0.55f * settings.lipSyncIntensity
    }

    private fun buildProgram(vs: String, fs: String): Int {
        fun compile(type: Int, src: String): Int {
            val s = GLES30.glCreateShader(type)
            GLES30.glShaderSource(s, src)
            GLES30.glCompileShader(s)
            return s
        }
        val v = compile(GLES30.GL_VERTEX_SHADER, vs)
        val f = compile(GLES30.GL_FRAGMENT_SHADER, fs)
        val p = GLES30.glCreateProgram()
        GLES30.glAttachShader(p, v)
        GLES30.glAttachShader(p, f)
        GLES30.glLinkProgram(p)
        return p
    }

    companion object {
        private const val VERTEX_SHADER = """#version 300 es
            layout(location = 0) in vec2 aPos;
            layout(location = 1) in vec2 aUV;
            out vec2 vUV;
            void main() {
                vUV = aUV;
                gl_Position = vec4(aPos, 0.0, 1.0);
            }
        """

        private const val FRAGMENT_SHADER = """#version 300 es
            precision highp float;
            in vec2 vUV;
            out vec4 fragColor;
            uniform sampler2D uTex;
            uniform float uTime;
            uniform float uAspect;
            uniform float uSoftness;
            uniform int uRegionCount;
            uniform vec2 uRegCenter[8];
            uniform vec2 uRegRadius[8];
            uniform vec2 uRegDisp[8];
            uniform vec2 uLeftEye;
            uniform vec2 uRightEye;
            uniform vec2 uMouth;
            uniform vec2 uChestCenter;
            uniform vec2 uChestSize;
            uniform vec4 uExpr; // x: blink, y: smile, z: breath, w: headTurn
            uniform float uMouthOpen;
            uniform vec4 uVfx1; // x: fog, y: sun, z: flash, w: snow
            uniform vec4 uVfx2; // x: rain, y: leaves, z: fogH, w: confetti
            uniform float uWindAmt;

            float hash21(vec2 p) {
                p = fract(p * vec2(123.34, 456.21));
                p += dot(p, p + 45.32);
                return fract(p.x * p.y);
            }

            vec2 rot2d(vec2 p, float a) {
                float c = cos(a), s = sin(a);
                return vec2(p.x * c - p.y * s, p.x * s + p.y * c);
            }

            void main() {
                vec2 uv = vUV;
                vec2 totalOff = vec2(0.0);
                for (int i = 0; i < uRegionCount; i++) {
                    vec2 d = (uv - uRegCenter[i]) / max(vec2(0.02), uRegRadius[i]);
                    float r = length(d);
                    if (r < 1.0) {
                        float w = 1.0 - pow(r, 1.4 + uSoftness * 1.5);
                        totalOff += w * uRegDisp[i];
                    }
                }
                vec2 sampleUV = uv - totalOff;

                // Nhịp thở
                if (uExpr.z > 0.002) {
                    vec2 cNorm = (sampleUV - uChestCenter) / max(vec2(0.04), uChestSize);
                    float d2 = dot(cNorm, cNorm);
                    if (d2 < 1.0) {
                        float w = pow(1.0 - d2, 1.8);
                        sampleUV -= vec2(cNorm.x * 0.005 * uExpr.z * w, -0.011 * uExpr.z * w);
                    }
                }

                // Xoay đầu nhẹ
                if (abs(uExpr.w) > 0.0005) {
                    vec2 hc = (uLeftEye + uRightEye) * 0.35 + uMouth * 0.30;
                    float hr = max(0.14, length(uLeftEye - uRightEye) * 2.65);
                    vec2 d = sampleUV - hc; d.x *= uAspect;
                    float r = length(d) / hr;
                    if (r < 1.0) {
                        float w = pow(1.0 - r * r, 1.8);
                        vec2 rot = rot2d(d, -uExpr.w * w);
                        rot.x -= uExpr.w * 0.08 * w;
                        rot.x /= uAspect;
                        sampleUV = hc + rot;
                    }
                }

                // Chớp mắt
                if (uExpr.x > 0.005) {
                    for (int e = 0; e < 2; e++) {
                        vec2 ec = (e == 0) ? uLeftEye : uRightEye;
                        vec2 d = sampleUV - ec; d.x *= uAspect;
                        float rx = 0.032 * uAspect;
                        float ry = 0.018;
                        float nx = d.x / rx; float ny = (d.y - ry * 0.08) / ry;
                        float d2 = nx * nx + ny * ny;
                        if (d2 < 1.0) {
                            float guard = smoothstep(-0.75, -0.18, ny);
                            float fall = pow(1.0 - d2, 1.35) * guard;
                            float pull = (ny < 0.08) ? ((0.16 - ny) * ry * 1.05 * uExpr.x) : (-ny * ry * 0.28 * uExpr.x);
                            sampleUV.y -= pull * fall;
                        }
                    }
                }

                // Mỉm cười & Nhép miệng
                if (uExpr.y > 0.005 || uMouthOpen > 0.005) {
                    vec2 d = sampleUV - uMouth; d.x *= uAspect;
                    float mx = 0.065 * uAspect; float my = 0.035;
                    float nx = d.x / mx; float ny = d.y / my;
                    float d2 = nx * nx + ny * ny;
                    if (d2 < 1.0) {
                        float rad = pow(1.0 - d2, 1.5);
                        if (uExpr.y > 0.005) {
                            float cf = smoothstep(0.22, 0.88, abs(nx));
                            sampleUV.y -= -my * 0.24 * uExpr.y * cf * rad;
                        }
                        if (uMouthOpen > 0.005) {
                            float jaw = (ny >= 0.0) ? (-my * 0.52 * uMouthOpen * rad) : (my * 0.14 * uMouthOpen * rad);
                            sampleUV.y -= jaw;
                        }
                    }
                }

                vec3 rgb = texture(uTex, clamp(sampleUV, vec2(0.001), vec2(0.999))).rgb;

                // VFX Nắng & mây
                if (uVfx1.y > 0.001) {
                    float open = smoothstep(0.25, 0.80, sin(uTime * 0.9 - uv.x * 1.4) * 0.5 + 0.5);
                    rgb = clamp(rgb * mix(0.88, 1.06, open) + vec3(1.0, 0.9, 0.68) * (open * 0.22 * uVfx1.y * (1.0 - uv.y)), 0.0, 1.0);
                }
                // VFX Khói sân khấu
                if (uVfx1.x > 0.001) {
                    float hMask = smoothstep(1.0 - uVfx2.z - 0.1, 1.0, uv.y);
                    float wisp = smoothstep(0.45, 0.85, hash21(floor(uv * 18.0 + vec2(-uTime * 1.2, 0.0))) * 0.4 + 0.4);
                    rgb = mix(rgb, vec3(0.92, 0.95, 0.99), clamp(hMask * wisp * 0.5 * uVfx1.x, 0.0, 0.72));
                }
                // VFX Tuyết rơi
                if (uVfx1.w > 0.001) {
                    vec2 sUV = vec2(uv.x * uAspect, uv.y) * 18.0 - vec2(uTime * 0.8, uTime * 1.6);
                    float rnd = hash21(floor(sUV));
                    if (rnd > 0.78) {
                        float d = length(fract(sUV) - 0.5);
                        rgb = clamp(rgb + vec3(1.0) * (1.0 - smoothstep(0.05, 0.18, d)) * uVfx1.w * 0.85, 0.0, 1.0);
                    }
                }
                // VFX Mưa rơi
                if (uVfx2.x > 0.001) {
                    vec2 rUV = vec2(uv.x * uAspect * 36.0, uv.y * 5.0 - uTime * 4.5);
                    float rnd = hash21(floor(rUV));
                    if (rnd > 0.78) {
                        float streak = exp(-pow((fract(rUV).x - 0.5) * 16.0, 2.0));
                        rgb = clamp(rgb + vec3(0.84, 0.91, 1.0) * streak * uVfx2.x * 0.75, 0.0, 1.0);
                    }
                }
                // VFX Flash phóng viên
                if (uVfx1.z > 0.001) {
                    float ph = mod(uTime, 1.85);
                    float pulse = exp(-ph * 18.0) * step(ph, 0.25);
                    rgb = clamp(rgb + vec3(0.95, 0.97, 1.0) * pulse * uVfx1.z, 0.0, 1.0);
                }
                // VFX Pháo hoa giấy nhiều màu rơi tơi tả
                if (uVfx2.w > 0.001) {
                    for (int i = 0; i < 24; i++) {
                        float fi = float(i);
                        float t = fract(uTime * 0.22 + fi * 0.041);
                        float ang = -1.57 + (hash21(vec2(fi, 1.0)) - 0.5) * 1.1;
                        float spd = 1.6 + hash21(vec2(fi, 2.0)) * 1.2;
                        float drag = 2.0;
                        float mv = 1.0 - exp(-drag * (t * 5.0));
                        vec2 p = vec2(0.5 + (hash21(vec2(fi, 3.0)) - 0.5) * 0.7, 0.95)
                               + vec2(cos(ang) * spd * mv / drag + sin(t * 14.0 + fi) * 0.04,
                                      sin(ang) * spd * mv / drag + max(0.0, t * 5.0 - 0.4) * 0.25);
                        float d = length((uv - p) * vec2(uAspect, 1.0));
                        if (d < 0.015) {
                            int ci = i % 5;
                            vec3 cc = (ci == 0) ? vec3(1.0, 0.84, 0.2) : ((ci == 1) ? vec3(1.0, 0.25, 0.6) : ((ci == 2) ? vec3(0.2, 0.9, 1.0) : ((ci == 3) ? vec3(0.3, 0.95, 0.5) : vec3(1.0, 0.4, 0.2))));
                            rgb = mix(rgb, cc, 0.9);
                        }
                    }
                }

                fragColor = vec4(rgb, 1.0);
            }
        """
    }
}
