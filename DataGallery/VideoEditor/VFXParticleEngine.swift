import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreGraphics

/// Professional TikTok/CapCut-inspired GPU-accelerated VFX Particle Engine (100% Native Swift + Metal CoreImage + CoreGraphics)
/// Tham khảo kiến trúc hệ thống hạt vật lý 3D (depth layers, wind, gravity, turbulence, 3D flutter, motion blur, additive bloom)
/// từ three-particles / sparkle / react-particles-webgl (MIT) và tối ưu riêng cho iPhone (Preview thời gian thực + Export 720p/1080p/4K).
final class VFXParticleEngine {
    static let shared = VFXParticleEngine()
    private init() {}

    /// Áp dụng 1 lớp VFX (trong Track 3) lên khung hình video bằng GPU CoreImage + CoreGraphics
    func applyVFX(
        _ clip: EffectTimelineClip,
        to baseImage: CIImage,
        at timelineTime: Double,
        canvasSize: CGSize
    ) -> CIImage {
        let localT = timelineTime - clip.startTime
        guard localT >= 0, localT <= clip.duration else { return baseImage }

        // Tính hệ số Fade In / Fade Out mượt
        var envAlpha = 1.0
        if clip.fadeIn > 0.05 && localT < clip.fadeIn {
            envAlpha *= max(0, min(1, localT / clip.fadeIn))
        }
        let remaining = clip.duration - localT
        if clip.fadeOut > 0.05 && remaining < clip.fadeOut {
            envAlpha *= max(0, min(1, remaining / clip.fadeOut))
        }
        let effectiveOpacity = max(0, min(1, clip.opacity * envAlpha))
        guard effectiveOpacity > 0.01 else { return baseImage }

        let animTime = clip.isLooping
            ? (localT * clip.speed)
            : min(clip.duration * clip.speed, localT * clip.speed)

        // Render lớp hạt / ánh sáng VFX ở độ phân giải tối ưu (giữ độ sắc nét cao nhưng mượt trên iPhone)
        let maxSide: CGFloat = canvasSize.width > 1200 ? 1280 : 720
        let scaleDown = min(1.0, maxSide / max(canvasSize.width, canvasSize.height))
        let renderSize = CGSize(
            width: max(64, (canvasSize.width * scaleDown).rounded()),
            height: max(64, (canvasSize.height * scaleDown).rounded())
        )

        let overlayUIImage = renderOverlayImage(
            clip: clip,
            time: animTime,
            renderSize: renderSize,
            effectiveOpacity: effectiveOpacity
        )

        guard var overlayCI = CIImage(image: overlayUIImage) else { return baseImage }
        if renderSize != canvasSize {
            let sx = canvasSize.width / renderSize.width
            let sy = canvasSize.height / renderSize.height
            overlayCI = overlayCI.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
        }

        let rect = CGRect(origin: .zero, size: canvasSize)

        // Hậu kỳ GPU CoreImage: Motion Blur + Soft Depth Blur + Additive Bloom Glow
        if clip.motionBlur > 0.05 {
            let mb = CIFilter.motionBlur()
            mb.inputImage = overlayCI.clampedToExtent()
            mb.radius = Float(clip.motionBlur * 14.0 * (canvasSize.width / 720.0))
            mb.angle = Float(atan2(clip.gravity, clip.windDirection + 0.001))
            if let out = mb.outputImage?.cropped(to: rect) {
                overlayCI = out
            }
        }

        if clip.blur > 0.05 {
            let gb = CIFilter.gaussianBlur()
            gb.inputImage = overlayCI.clampedToExtent()
            gb.radius = Float(clip.blur * 7.5 * (canvasSize.width / 720.0))
            if let out = gb.outputImage?.cropped(to: rect) {
                overlayCI = out
            }
        }

        if clip.glow > 0.08 {
            let bloom = CIFilter.bloom()
            bloom.inputImage = overlayCI.clampedToExtent()
            bloom.intensity = Float(clip.glow * 1.1)
            bloom.radius = Float(10.0 * (canvasSize.width / 720.0))
            if let out = bloom.outputImage?.cropped(to: rect) {
                overlayCI = out
            }
        }

        // Trộn lớp VFX lên video gốc (dùng Addition cho các hiệu ứng ánh sáng/phép thuật, SourceOver cho hạt vật lý)
        if usesAdditiveBlending(clip.effectType) {
            let add = CIFilter.additionCompositing()
            add.inputImage = overlayCI
            add.backgroundImage = baseImage
            return add.outputImage?.cropped(to: rect) ?? baseImage
        } else {
            let comp = CIFilter.sourceOverCompositing()
            comp.inputImage = overlayCI
            comp.backgroundImage = baseImage
            return comp.outputImage?.cropped(to: rect) ?? baseImage
        }
    }

    private func usesAdditiveBlending(_ type: VideoEffectType) -> Bool {
        switch type {
        case .pinkGlow, .fairyDust, .goldenDust, .magicSparkles, .magicalAura,
             .glowingStars, .lightTrails, .volumetricLight, .lensFlare, .goldenBokeh, .lightLeaks, .fireflies:
            return true
        default:
            return false
        }
    }

    // MARK: - CoreGraphics Particle & Volumetric Renderer

    func renderOverlayImage(
        clip: EffectTimelineClip,
        time: Double,
        renderSize: CGSize,
        effectiveOpacity: Double
    ) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: renderSize, format: format)

        return renderer.image { ctx in
            self.drawVFX(
                clip: clip,
                in: ctx.cgContext,
                size: renderSize,
                t: time,
                alphaMaster: CGFloat(effectiveOpacity)
            )
        }
    }

    private func drawVFX(
        clip: EffectTimelineClip,
        in cg: CGContext,
        size: CGSize,
        t: Double,
        alphaMaster: CGFloat
    ) {
        switch clip.effectType {
        // 1. NATURE
        case .flyingSnow:
            drawSnowSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, baseCount: 70, windBoost: 0.9, stormMode: false)
        case .realisticSnowfall:
            drawSnowSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, baseCount: 90, windBoost: 0.25, stormMode: false)
        case .snowstorm:
            drawSnowSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, baseCount: 150, windBoost: 1.8, stormMode: true)
        case .rosePetals:
            drawPetalOrLeafSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, kind: .rose, baseCount: 38)
        case .sakuraPetals:
            drawPetalOrLeafSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, kind: .sakura, baseCount: 44)
        case .autumnLeaves:
            drawPetalOrLeafSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, kind: .leaf, baseCount: 32)
        case .fallingFlowers:
            drawPetalOrLeafSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, kind: .flower, baseCount: 36)
        case .flyingFeathers:
            drawFeatherSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster)
        case .butterflies:
            drawButterflySystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster)
        case .fireflies:
            drawGlowingParticleSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, style: .fireflies)

        // 2. ROMANTIC
        case .floatingHearts:
            drawHeartSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, shower: false)
        case .heartShower:
            drawHeartSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, shower: true)
        case .roseShower:
            drawPetalOrLeafSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, kind: .rose, baseCount: 82)
        case .pinkGlow:
            drawAtmosphereSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, style: .pinkGlow)
        case .dreamyParticles:
            drawGlowingParticleSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, style: .dreamy)

        // 3. MAGIC
        case .fairyDust:
            drawGlowingParticleSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, style: .fairy)
        case .goldenDust:
            drawGlowingParticleSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, style: .golden)
        case .magicSparkles:
            drawStarSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, baseCount: 48, golden: false)
        case .magicalAura:
            drawAtmosphereSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, style: .magicalAura)
        case .glowingStars:
            drawStarSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, baseCount: 36, golden: true)
        case .lightTrails:
            drawLightTrailsSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster)

        // 4. CINEMATIC
        case .floatingDust:
            drawGlowingParticleSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, style: .floatingDust)
        case .volumetricLight:
            drawAtmosphereSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, style: .volumetric)
        case .lensFlare:
            drawAtmosphereSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, style: .lensFlare)
        case .goldenBokeh:
            drawBokehSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster)
        case .smoke:
            drawAtmosphereSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, style: .smoke)
        case .fog:
            drawAtmosphereSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, style: .fog)
        case .lightLeaks:
            drawAtmosphereSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, style: .lightLeaks)

        // 5. WEATHER
        case .rain:
            drawRainSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, heavy: false)
        case .heavyRain:
            drawRainSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, heavy: true)
        case .snow:
            drawSnowSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster, baseCount: 50, windBoost: 0.1, stormMode: false)
        case .wind:
            drawWindSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster)
        case .lightning:
            drawLightningSystem(clip: clip, cg: cg, size: size, t: t, alpha: alphaMaster)
        }
    }

    // MARK: - Helper tính tọa độ 3D Depth + Spawn + Wind + Gravity + Turbulence

    private func particleState(
        index i: Int,
        clip: EffectTimelineClip,
        size: CGSize,
        t: Double,
        defaultGravity: Double,
        defaultWind: Double
    ) -> (x: CGFloat, y: CGFloat, depthZ: CGFloat, angle: CGFloat, flutter: CGFloat, lifeAlpha: CGFloat) {
        let seed = Double(i * 157 + 31)
        let r0 = hash01(seed)
        let r1 = hash01(seed + 1.3)
        let r2 = hash01(seed + 2.7)
        let r3 = hash01(seed + 4.1)
        let r4 = hash01(seed + 5.9)

        // 3D Depth Z: từ xa (0.25) đến gần foreground (1.0)
        let rawZ = 0.25 + r2 * 0.75
        let depthZ = CGFloat(1.0 - clip.depth * (1.0 - rawZ))
        let parallax = Double(depthZ)

        let effGrav = defaultGravity * clip.gravity * (0.65 + r3 * 0.7 * clip.randomness) * parallax
        let effWind = (defaultWind + clip.windDirection * 0.45) * parallax

        var nx: Double
        var ny: Double

        switch clip.spawnPosition {
        case .fullScreen:
            nx = wrap01(r0 + t * effWind + sin(t * (1.2 + r4) + seed) * 0.045 * clip.randomness)
            ny = wrap01(r1 + t * effGrav)
        case .top:
            let age = wrap01(r1 + t * max(0.12, abs(effGrav)))
            nx = wrap01(r0 + age * effWind * 1.4 + sin(t * 1.6 + seed) * 0.04 * clip.randomness)
            ny = age * 1.15 - 0.08
        case .bottom:
            let age = wrap01(r1 + t * max(0.12, abs(effGrav)))
            nx = wrap01(r0 + age * effWind * 1.4 + sin(t * 1.6 + seed) * 0.04 * clip.randomness)
            ny = 1.08 - age * 1.16
        case .center:
            let age = wrap01(r1 + t * (0.22 + r3 * 0.2))
            let dir = r0 * .pi * 2.0
            nx = 0.5 + cos(dir) * age * 0.65 + effWind * age * 0.3
            ny = 0.5 + sin(dir) * age * 0.65 + effGrav * age * 0.2
        case .left:
            let age = wrap01(r0 + t * max(0.18, abs(effWind) + 0.25))
            nx = age * 1.15 - 0.08
            ny = wrap01(r1 + age * effGrav * 0.7 + sin(t * 2.0 + seed) * 0.05 * clip.randomness)
        case .right:
            let age = wrap01(r0 + t * max(0.18, abs(effWind) + 0.25))
            nx = 1.08 - age * 1.15
            ny = wrap01(r1 + age * effGrav * 0.7 + sin(t * 2.0 + seed) * 0.05 * clip.randomness)
        }

        let angle = CGFloat((r4 * .pi * 2.0) + t * (0.8 + r3 * 1.8) * clip.rotationSpeed * (i % 2 == 0 ? 1 : -1))
        // Hệ số lật 3D (flutter) giúp cánh hoa/lá/lông vũ nghiêng xoay trong không gian 3D
        let flutter = CGFloat(0.28 + 0.72 * abs(cos(t * (1.8 + r2 * 2.2) * max(0.3, clip.rotationSpeed) + seed)))
        let edgeFadeY = min(1.0, min(ny * 8.0, (1.0 - ny) * 8.0))
        let lifeAlpha = CGFloat(max(0.0, min(1.0, edgeFadeY))) * (0.45 + 0.55 * depthZ)

        return (CGFloat(nx) * size.width, CGFloat(ny) * size.height, depthZ, angle, flutter, lifeAlpha)
    }

    // MARK: - 1. Tuyết 3D tinh thể 6 cánh (Flying Snow / Realistic Snowfall / Snowstorm / Snow)

    private func drawSnowSystem(
        clip: EffectTimelineClip, cg: CGContext, size: CGSize, t: Double, alpha: CGFloat,
        baseCount: Int, windBoost: Double, stormMode: Bool
    ) {
        let count = max(12, Int(Double(baseCount) * clip.intensity))
        let unit = size.width / 720.0

        for i in 0..<count {
            let st = particleState(index: i, clip: clip, size: size, t: t, defaultGravity: stormMode ? 0.52 : 0.22, defaultWind: windBoost * 0.35)
            let r = CGFloat(3.5 + hash01(Double(i) * 9.1) * 7.5) * st.depthZ * CGFloat(clip.particleSize) * unit
            let a = st.lifeAlpha * alpha

            cg.saveGState()
            cg.translateBy(x: st.x, y: st.y)
            cg.rotate(by: st.angle)

            // Hào quang mềm xung quanh bông tuyết
            drawRadialGlow(in: cg, center: .zero, radius: r * 1.8, color: .white, alpha: a * 0.45)

            // Bông tuyết foreground vẽ tinh thể 6 cánh sắc nét
            if st.depthZ > 0.55 && r > 4.5 {
                cg.setStrokeColor(UIColor.white.withAlphaComponent(a * 0.92).cgColor)
                cg.setLineWidth(max(1.0, r * 0.14))
                cg.setLineCap(.round)
                for arm in 0..<6 {
                    let ang = CGFloat(arm) * (.pi / 3.0)
                    let ex = cos(ang) * r
                    let ey = sin(ang) * r
                    cg.move(to: .zero)
                    cg.addLine(to: CGPoint(x: ex, y: ey))
                }
                cg.strokePath()
            } else {
                cg.setFillColor(UIColor.white.withAlphaComponent(a * 0.85).cgColor)
                cg.fillEllipse(in: CGRect(x: -r * 0.55, y: -r * 0.55, width: r * 1.1, height: r * 1.1))
            }
            cg.restoreGState()
        }
    }

    // MARK: - 2. Cánh hoa hồng, Sakura, Lá thu, Hoa rơi 3D (Bezier + Gradient + Lật 3D)

    private enum OrganicKind { case rose, sakura, leaf, flower }

    private func drawPetalOrLeafSystem(
        clip: EffectTimelineClip, cg: CGContext, size: CGSize, t: Double, alpha: CGFloat,
        kind: OrganicKind, baseCount: Int
    ) {
        let count = max(10, Int(Double(baseCount) * clip.intensity))
        let unit = size.width / 720.0

        for i in 0..<count {
            let st = particleState(index: i, clip: clip, size: size, t: t, defaultGravity: 0.24, defaultWind: 0.12)
            let s = CGFloat(11.0 + hash01(Double(i) * 7.3) * 14.0) * st.depthZ * CGFloat(clip.particleSize) * unit
            let a = st.lifeAlpha * alpha

            cg.saveGState()
            cg.translateBy(x: st.x, y: st.y)
            cg.rotate(by: st.angle)
            cg.scaleBy(x: 1.0, y: st.flutter) // Hiệu ứng lật 3D theo trục ngang

            switch kind {
            case .rose:
                let col1 = (i % 2 == 0) ? UIColor(red: 0.90, green: 0.10, blue: 0.22, alpha: a) : UIColor(red: 0.74, green: 0.05, blue: 0.16, alpha: a)
                let col2 = UIColor(red: 1.0, green: 0.36, blue: 0.45, alpha: a)
                let path = UIBezierPath()
                path.move(to: CGPoint(x: 0, y: -s * 0.7))
                path.addCurve(to: CGPoint(x: s * 0.65, y: s * 0.2), controlPoint1: CGPoint(x: s * 0.75, y: -s * 0.6), controlPoint2: CGPoint(x: s * 0.85, y: -s * 0.1))
                path.addCurve(to: CGPoint(x: 0, y: s * 0.75), controlPoint1: CGPoint(x: s * 0.45, y: s * 0.65), controlPoint2: CGPoint(x: s * 0.18, y: s * 0.8))
                path.addCurve(to: CGPoint(x: -s * 0.65, y: s * 0.2), controlPoint1: CGPoint(x: -s * 0.18, y: s * 0.8), controlPoint2: CGPoint(x: -s * 0.45, y: s * 0.65))
                path.addCurve(to: CGPoint(x: 0, y: -s * 0.7), controlPoint1: CGPoint(x: -s * 0.85, y: -s * 0.1), controlPoint2: CGPoint(x: -s * 0.75, y: -s * 0.6))
                fillGradientPath(path, in: cg, startColor: col2, endColor: col1, bounds: CGRect(x: -s, y: -s, width: s * 2, height: s * 2))

            case .sakura:
                let col1 = UIColor(red: 1.0, green: 0.72, blue: 0.82, alpha: a)
                let col2 = UIColor(red: 1.0, green: 0.94, blue: 0.96, alpha: a)
                let path = UIBezierPath()
                path.move(to: CGPoint(x: 0, y: s * 0.7))
                path.addCurve(to: CGPoint(x: s * 0.55, y: -s * 0.35), controlPoint1: CGPoint(x: s * 0.55, y: s * 0.35), controlPoint2: CGPoint(x: s * 0.7, y: 0))
                path.addLine(to: CGPoint(x: s * 0.18, y: -s * 0.65))
                path.addLine(to: CGPoint(x: 0, y: -s * 0.38)) // Khía chữ V đặc trưng của hoa anh đào
                path.addLine(to: CGPoint(x: -s * 0.18, y: -s * 0.65))
                path.addLine(to: CGPoint(x: -s * 0.55, y: -s * 0.35))
                path.addCurve(to: CGPoint(x: 0, y: s * 0.7), controlPoint1: CGPoint(x: -s * 0.7, y: 0), controlPoint2: CGPoint(x: -s * 0.55, y: s * 0.35))
                fillGradientPath(path, in: cg, startColor: col2, endColor: col1, bounds: CGRect(x: -s, y: -s, width: s * 2, height: s * 2))

            case .leaf:
                let palette: [(UIColor, UIColor)] = [
                    (UIColor(red: 1.0, green: 0.72, blue: 0.14, alpha: a), UIColor(red: 0.85, green: 0.36, blue: 0.06, alpha: a)),
                    (UIColor(red: 0.95, green: 0.42, blue: 0.12, alpha: a), UIColor(red: 0.68, green: 0.16, blue: 0.06, alpha: a)),
                    (UIColor(red: 0.98, green: 0.84, blue: 0.25, alpha: a), UIColor(red: 0.78, green: 0.52, blue: 0.10, alpha: a))
                ]
                let pair = palette[i % palette.count]
                let path = UIBezierPath()
                path.move(to: CGPoint(x: 0, y: -s * 0.9))
                path.addQuadCurve(to: CGPoint(x: 0, y: s * 0.9), controlPoint: CGPoint(x: s * 0.85, y: 0))
                path.addQuadCurve(to: CGPoint(x: 0, y: -s * 0.9), controlPoint: CGPoint(x: -s * 0.85, y: 0))
                fillGradientPath(path, in: cg, startColor: pair.0, endColor: pair.1, bounds: CGRect(x: -s, y: -s, width: s * 2, height: s * 2))
                // Sống lá ở giữa
                cg.setStrokeColor(UIColor.white.withAlphaComponent(a * 0.35).cgColor)
                cg.setLineWidth(max(0.8, s * 0.07))
                cg.move(to: CGPoint(x: 0, y: -s * 0.75))
                cg.addLine(to: CGPoint(x: 0, y: s * 0.85))
                cg.strokePath()

            case .flower:
                let colors: [UIColor] = [
                    UIColor(red: 1.0, green: 0.62, blue: 0.78, alpha: a),
                    UIColor(red: 1.0, green: 0.86, blue: 0.42, alpha: a),
                    UIColor(red: 0.82, green: 0.72, blue: 1.0, alpha: a),
                    UIColor(red: 1.0, green: 0.96, blue: 0.98, alpha: a)
                ]
                let petalCol = colors[i % colors.count]
                cg.setFillColor(petalCol.cgColor)
                for p in 0..<5 {
                    cg.saveGState()
                    cg.rotate(by: CGFloat(p) * (.pi * 2.0 / 5.0))
                    cg.fillEllipse(in: CGRect(x: -s * 0.24, y: -s * 0.72, width: s * 0.48, height: s * 0.68))
                    cg.restoreGState()
                }
                cg.setFillColor(UIColor(red: 1.0, green: 0.82, blue: 0.22, alpha: a).cgColor)
                cg.fillEllipse(in: CGRect(x: -s * 0.18, y: -s * 0.18, width: s * 0.36, height: s * 0.36))
            }

            cg.restoreGState()
        }
    }

    // MARK: - 3. Lông vũ bay lơ lửng (Flying Feathers)

    private func drawFeatherSystem(clip: EffectTimelineClip, cg: CGContext, size: CGSize, t: Double, alpha: CGFloat) {
        let count = max(8, Int(24.0 * clip.intensity))
        let unit = size.width / 720.0

        for i in 0..<count {
            let st = particleState(index: i, clip: clip, size: size, t: t, defaultGravity: 0.14, defaultWind: 0.10)
            let s = CGFloat(18.0 + hash01(Double(i) * 5.7) * 18.0) * st.depthZ * CGFloat(clip.particleSize) * unit
            let a = st.lifeAlpha * alpha

            cg.saveGState()
            cg.translateBy(x: st.x, y: st.y)
            cg.rotate(by: st.angle)
            cg.scaleBy(x: 1.0, y: 0.45 + 0.55 * st.flutter)

            let body = UIBezierPath()
            body.move(to: CGPoint(x: -s, y: 0))
            body.addQuadCurve(to: CGPoint(x: s, y: 0), controlPoint: CGPoint(x: 0, y: -s * 0.45))
            body.addQuadCurve(to: CGPoint(x: -s, y: 0), controlPoint: CGPoint(x: 0, y: s * 0.45))
            fillGradientPath(
                body,
                in: cg,
                startColor: UIColor.white.withAlphaComponent(a * 0.92),
                endColor: UIColor(red: 0.86, green: 0.92, blue: 1.0, alpha: a * 0.65),
                bounds: CGRect(x: -s, y: -s * 0.5, width: s * 2, height: s)
            )

            // Cuống lông ở giữa
            cg.setStrokeColor(UIColor.white.withAlphaComponent(a * 0.8).cgColor)
            cg.setLineWidth(max(1.0, s * 0.05))
            cg.move(to: CGPoint(x: -s * 1.15, y: 0))
            cg.addLine(to: CGPoint(x: s * 0.95, y: 0))
            cg.strokePath()
            cg.restoreGState()
        }
    }

    // MARK: - 4. Bướm vỗ cánh 3D bay tự nhiên (Butterflies)

    private func drawButterflySystem(clip: EffectTimelineClip, cg: CGContext, size: CGSize, t: Double, alpha: CGFloat) {
        let count = max(6, Int(18.0 * clip.intensity))
        let unit = size.width / 720.0
        let wingColors: [(UIColor, UIColor)] = [
            (UIColor(red: 1.0, green: 0.72, blue: 0.20, alpha: 1), UIColor(red: 0.95, green: 0.35, blue: 0.15, alpha: 1)),
            (UIColor(red: 0.42, green: 0.85, blue: 1.0, alpha: 1), UIColor(red: 0.25, green: 0.45, blue: 0.98, alpha: 1)),
            (UIColor(red: 1.0, green: 0.55, blue: 0.85, alpha: 1), UIColor(red: 0.75, green: 0.25, blue: 0.90, alpha: 1))
        ]

        for i in 0..<count {
            let st = particleState(index: i, clip: clip, size: size, t: t, defaultGravity: -0.14, defaultWind: 0.16)
            let s = CGFloat(14.0 + hash01(Double(i) * 4.9) * 14.0) * st.depthZ * CGFloat(clip.particleSize) * unit
            let a = st.lifeAlpha * alpha
            let flap = CGFloat(0.22 + 0.78 * abs(sin(t * (7.5 + Double(i % 4) * 1.4) + Double(i))))
            let cols = wingColors[i % wingColors.count]

            cg.saveGState()
            cg.translateBy(x: st.x, y: st.y)
            cg.rotate(by: CGFloat(sin(t * 1.5 + Double(i)) * 0.45))

            // Cánh trái & cánh phải vỗ đối xứng
            for side in [-1.0, 1.0] {
                cg.saveGState()
                cg.scaleBy(x: CGFloat(side) * flap, y: 1.0)
                let upperWing = UIBezierPath(ovalIn: CGRect(x: 0, y: -s * 0.85, width: s * 0.95, height: s * 0.85))
                let lowerWing = UIBezierPath(ovalIn: CGRect(x: 0, y: -s * 0.08, width: s * 0.72, height: s * 0.72))
                cg.setFillColor(cols.0.withAlphaComponent(a * 0.92).cgColor)
                cg.addPath(upperWing.cgPath)
                cg.fillPath()
                cg.setFillColor(cols.1.withAlphaComponent(a * 0.85).cgColor)
                cg.addPath(lowerWing.cgPath)
                cg.fillPath()
                cg.restoreGState()
            }

            // Thân bướm
            cg.setFillColor(UIColor.black.withAlphaComponent(a * 0.8).cgColor)
            cg.fillEllipse(in: CGRect(x: -s * 0.08, y: -s * 0.45, width: s * 0.16, height: s * 0.9))
            cg.restoreGState()
        }
    }

    // MARK: - 5. Trái tim 3D (Floating Hearts / Heart Shower)

    private func drawHeartSystem(clip: EffectTimelineClip, cg: CGContext, size: CGSize, t: Double, alpha: CGFloat, shower: Bool) {
        let count = max(12, Int((shower ? 65.0 : 32.0) * clip.intensity))
        let unit = size.width / 720.0
        let grav = shower ? 0.34 : -0.22

        for i in 0..<count {
            let st = particleState(index: i, clip: clip, size: size, t: t, defaultGravity: grav, defaultWind: 0.06)
            let s = CGFloat(10.0 + hash01(Double(i) * 8.3) * 14.0) * st.depthZ * CGFloat(clip.particleSize) * unit
            let a = st.lifeAlpha * alpha

            cg.saveGState()
            cg.translateBy(x: st.x, y: st.y)
            cg.rotate(by: CGFloat(sin(t * 1.8 + Double(i)) * 0.25))

            let path = UIBezierPath()
            path.move(to: CGPoint(x: 0, y: s * 0.75))
            path.addCurve(to: CGPoint(x: -s * 0.85, y: -s * 0.15), controlPoint1: CGPoint(x: -s * 0.45, y: s * 0.45), controlPoint2: CGPoint(x: -s * 0.95, y: s * 0.15))
            path.addCurve(to: CGPoint(x: 0, y: -s * 0.25), controlPoint1: CGPoint(x: -s * 0.85, y: -s * 0.75), controlPoint2: CGPoint(x: -s * 0.1, y: -s * 0.75))
            path.addCurve(to: CGPoint(x: s * 0.85, y: -s * 0.15), controlPoint1: CGPoint(x: s * 0.1, y: -s * 0.75), controlPoint2: CGPoint(x: s * 0.85, y: -s * 0.75))
            path.addCurve(to: CGPoint(x: 0, y: s * 0.75), controlPoint1: CGPoint(x: s * 0.95, y: s * 0.15), controlPoint2: CGPoint(x: s * 0.45, y: s * 0.45))

            let c1 = (i % 2 == 0) ? UIColor(red: 1.0, green: 0.24, blue: 0.48, alpha: a) : UIColor(red: 1.0, green: 0.52, blue: 0.72, alpha: a)
            let c2 = UIColor(red: 0.85, green: 0.05, blue: 0.28, alpha: a)
            fillGradientPath(path, in: cg, startColor: c1, endColor: c2, bounds: CGRect(x: -s, y: -s, width: s * 2, height: s * 2))

            // Điểm bóng sáng 3D
            cg.setFillColor(UIColor.white.withAlphaComponent(a * 0.55).cgColor)
            cg.fillEllipse(in: CGRect(x: -s * 0.48, y: -s * 0.42, width: s * 0.28, height: s * 0.18))
            cg.restoreGState()
        }
    }

    // MARK: - 6. Hạt phát sáng đa tầng (Fireflies / Dreamy / Fairy Dust / Golden Dust / Floating Dust)

    private enum GlowStyle { case fireflies, dreamy, fairy, golden, floatingDust }

    private func drawGlowingParticleSystem(clip: EffectTimelineClip, cg: CGContext, size: CGSize, t: Double, alpha: CGFloat, style: GlowStyle) {
        let baseCount: Double
        switch style {
        case .fireflies: baseCount = 34
        case .dreamy: baseCount = 46
        case .fairy: baseCount = 72
        case .golden: baseCount = 80
        case .floatingDust: baseCount = 64
        }
        let count = max(14, Int(baseCount * clip.intensity))
        let unit = size.width / 720.0

        for i in 0..<count {
            let grav: Double = (style == .fireflies || style == .floatingDust) ? -0.04 : (style == .golden ? 0.12 : -0.10)
            let st = particleState(index: i, clip: clip, size: size, t: t, defaultGravity: grav, defaultWind: 0.06)
            let pulse = CGFloat(0.25 + 0.75 * abs(sin(t * (2.2 + hash01(Double(i) * 3.7) * 3.0) + Double(i))))
            let r = CGFloat(4.0 + hash01(Double(i) * 6.1) * 12.0) * st.depthZ * CGFloat(clip.particleSize) * unit
            let a = st.lifeAlpha * alpha * pulse

            let color: UIColor
            switch style {
            case .fireflies: color = UIColor(red: 0.92, green: 1.0, blue: 0.35, alpha: 1.0)
            case .dreamy: color = (i % 2 == 0) ? UIColor(red: 1.0, green: 0.72, blue: 0.92, alpha: 1.0) : UIColor(red: 0.72, green: 0.85, blue: 1.0, alpha: 1.0)
            case .fairy: color = (i % 3 == 0) ? UIColor(red: 0.65, green: 0.92, blue: 1.0, alpha: 1.0) : UIColor(red: 1.0, green: 0.75, blue: 0.98, alpha: 1.0)
            case .golden: color = UIColor(red: 1.0, green: 0.84, blue: 0.32, alpha: 1.0)
            case .floatingDust: color = UIColor(red: 1.0, green: 0.96, blue: 0.88, alpha: 1.0)
            }

            drawRadialGlow(in: cg, center: CGPoint(x: st.x, y: st.y), radius: r * 1.6, color: color, alpha: a * 0.85)
            cg.setFillColor(UIColor.white.withAlphaComponent(a * 0.95).cgColor)
            cg.fillEllipse(in: CGRect(x: st.x - r * 0.25, y: st.y - r * 0.25, width: r * 0.5, height: r * 0.5))
        }
    }

    // MARK: - 7. Ngôi sao 4 cánh lấp lánh (Magic Sparkles / Glowing Stars)

    private func drawStarSystem(clip: EffectTimelineClip, cg: CGContext, size: CGSize, t: Double, alpha: CGFloat, baseCount: Int, golden: Bool) {
        let count = max(12, Int(Double(baseCount) * clip.intensity))
        let unit = size.width / 720.0

        for i in 0..<count {
            let st = particleState(index: i, clip: clip, size: size, t: t, defaultGravity: 0.04, defaultWind: 0.04)
            let twinkle = CGFloat(pow(abs(sin(t * (2.6 + hash01(Double(i) * 4.3) * 2.5) + Double(i))), 2.0))
            let r = CGFloat(8.0 + hash01(Double(i) * 9.7) * 16.0) * st.depthZ * CGFloat(clip.particleSize) * unit * (0.5 + 0.6 * twinkle)
            let a = st.lifeAlpha * alpha * (0.25 + 0.75 * twinkle)

            let col = golden
                ? UIColor(red: 1.0, green: 0.88, blue: 0.42, alpha: 1.0)
                : ((i % 2 == 0) ? UIColor(red: 0.75, green: 0.92, blue: 1.0, alpha: 1.0) : UIColor.white)

            cg.saveGState()
            cg.translateBy(x: st.x, y: st.y)
            cg.rotate(by: st.angle * 0.35)
            drawRadialGlow(in: cg, center: .zero, radius: r * 1.4, color: col, alpha: a * 0.65)

            // Vẽ ngôi sao 4 cánh nhọn sắc nét
            let path = UIBezierPath()
            let inner = r * 0.18
            path.move(to: CGPoint(x: 0, y: -r))
            path.addQuadCurve(to: CGPoint(x: r, y: 0), controlPoint: CGPoint(x: inner, y: -inner))
            path.addQuadCurve(to: CGPoint(x: 0, y: r), controlPoint: CGPoint(x: inner, y: inner))
            path.addQuadCurve(to: CGPoint(x: -r, y: 0), controlPoint: CGPoint(x: -inner, y: inner))
            path.addQuadCurve(to: CGPoint(x: 0, y: -r), controlPoint: CGPoint(x: -inner, y: -inner))
            cg.setFillColor(UIColor.white.withAlphaComponent(a).cgColor)
            cg.addPath(path.cgPath)
            cg.fillPath()
            cg.restoreGState()
        }
    }

    // MARK: - 8. Vệt sáng chuyển động có đuôi (Light Trails)

    private func drawLightTrailsSystem(clip: EffectTimelineClip, cg: CGContext, size: CGSize, t: Double, alpha: CGFloat) {
        let count = max(5, Int(14.0 * clip.intensity))
        let unit = size.width / 720.0

        for i in 0..<count {
            let seed = Double(i) * 3.17
            let col = (i % 2 == 0)
                ? UIColor(red: 1.0, green: 0.45, blue: 0.85, alpha: 1.0)
                : UIColor(red: 0.35, green: 0.85, blue: 1.0, alpha: 1.0)

            var prevPt: CGPoint? = nil
            let steps = 16
            for s in 0..<steps {
                let dt = t - Double(s) * 0.035
                let px = CGFloat(wrap01(hash01(seed) + dt * (0.28 + clip.windDirection * 0.25) + sin(dt * 2.2 + seed) * 0.14)) * size.width
                let py = CGFloat(wrap01(hash01(seed + 1.9) + dt * 0.14 * clip.gravity + cos(dt * 1.9 + seed) * 0.18)) * size.height
                let pt = CGPoint(x: px, y: py)
                if let p0 = prevPt, hypot(pt.x - p0.x, pt.y - p0.y) < size.width * 0.3 {
                    let tailFrac = CGFloat(1.0 - Double(s) / Double(steps))
                    cg.setStrokeColor(col.withAlphaComponent(alpha * tailFrac * 0.85).cgColor)
                    cg.setLineWidth(max(1.2, 6.0 * tailFrac * CGFloat(clip.particleSize) * unit))
                    cg.setLineCap(.round)
                    cg.move(to: p0)
                    cg.addLine(to: pt)
                    cg.strokePath()
                }
                if s == 0 {
                    drawRadialGlow(in: cg, center: pt, radius: 14.0 * CGFloat(clip.particleSize) * unit, color: col, alpha: alpha * 0.9)
                }
                prevPt = pt
            }
        }
    }

    // MARK: - 9. Golden Bokeh đa tầng (Golden Bokeh)

    private func drawBokehSystem(clip: EffectTimelineClip, cg: CGContext, size: CGSize, t: Double, alpha: CGFloat) {
        let count = max(10, Int(28.0 * clip.intensity))
        let unit = size.width / 720.0

        for i in 0..<count {
            let st = particleState(index: i, clip: clip, size: size, t: t, defaultGravity: -0.05, defaultWind: 0.04)
            let r = CGFloat(18.0 + hash01(Double(i) * 11.3) * 44.0) * st.depthZ * CGFloat(clip.particleSize) * unit
            let pulse = CGFloat(0.55 + 0.45 * sin(t * 1.5 + Double(i)))
            let a = st.lifeAlpha * alpha * pulse * 0.52

            let col = (i % 3 == 0)
                ? UIColor(red: 1.0, green: 0.78, blue: 0.25, alpha: 1.0)
                : UIColor(red: 1.0, green: 0.90, blue: 0.55, alpha: 1.0)

            drawRadialGlow(in: cg, center: CGPoint(x: st.x, y: st.y), radius: r, color: col, alpha: a)
            // Viền bokeh mỏng đặc trưng ống kính
            cg.setStrokeColor(col.withAlphaComponent(a * 0.7).cgColor)
            cg.setLineWidth(max(1.0, 1.8 * unit))
            cg.strokeEllipse(in: CGRect(x: st.x - r * 0.72, y: st.y - r * 0.72, width: r * 1.44, height: r * 1.44))
        }
    }

    // MARK: - 10. Hiệu ứng Ánh sáng, Hào quang, Khói, Sương mù, Light Leaks (Atmosphere)

    private enum AtmosphereStyle { case pinkGlow, magicalAura, volumetric, lensFlare, smoke, fog, lightLeaks }

    private func drawAtmosphereSystem(clip: EffectTimelineClip, cg: CGContext, size: CGSize, t: Double, alpha: CGFloat, style: AtmosphereStyle) {
        let w = size.width
        let h = size.height

        switch style {
        case .pinkGlow:
            let p = CGFloat(0.65 + 0.35 * sin(t * 1.6))
            drawRadialGlow(in: cg, center: CGPoint(x: w * 0.2, y: h * 0.2), radius: w * 0.75, color: UIColor(red: 1.0, green: 0.42, blue: 0.74, alpha: 1), alpha: alpha * 0.45 * p)
            drawRadialGlow(in: cg, center: CGPoint(x: w * 0.85, y: h * 0.82), radius: w * 0.8, color: UIColor(red: 1.0, green: 0.58, blue: 0.82, alpha: 1), alpha: alpha * 0.42 * p)
            drawGlowingParticleSystem(clip: clip, cg: cg, size: size, t: t, alpha: alpha * 0.75, style: .dreamy)

        case .magicalAura:
            let cx = w * 0.5
            let cy = h * 0.5
            let baseR = min(w, h) * 0.42 * CGFloat(clip.particleSize)
            for ring in 0..<3 {
                let rot = CGFloat(t * (0.9 + Double(ring) * 0.4) * (ring % 2 == 0 ? 1 : -1))
                let col = (ring == 0) ? UIColor.cyan : (ring == 1 ? UIColor.magenta : UIColor.yellow)
                let rx = cx + cos(rot) * baseR * 0.25
                let ry = cy + sin(rot) * baseR * 0.25
                drawRadialGlow(in: cg, center: CGPoint(x: rx, y: ry), radius: baseR * 0.85, color: col, alpha: alpha * 0.38)
            }
            drawStarSystem(clip: clip, cg: cg, size: size, t: t, alpha: alpha, baseCount: 28, golden: false)

        case .volumetric:
            let origin = CGPoint(x: w * (0.15 + 0.1 * sin(t * 0.5)), y: -h * 0.08)
            for i in 0..<7 {
                let ang = CGFloat(0.28 + Double(i) * 0.16 + sin(t * 0.6 + Double(i)) * 0.04)
                let spread: CGFloat = 0.09 * CGFloat(clip.particleSize)
                let len = hypot(w, h) * 1.35
                let p = UIBezierPath()
                p.move(to: origin)
                p.addLine(to: CGPoint(x: origin.x + cos(ang - spread) * len, y: origin.y + sin(ang - spread) * len))
                p.addLine(to: CGPoint(x: origin.x + cos(ang + spread) * len, y: origin.y + sin(ang + spread) * len))
                p.close()
                let rayAlpha = alpha * CGFloat(0.14 + 0.08 * abs(sin(t * 1.1 + Double(i))))
                cg.setFillColor(UIColor(red: 1.0, green: 0.94, blue: 0.72, alpha: rayAlpha).cgColor)
                cg.addPath(p.cgPath)
                cg.fillPath()
            }
            drawRadialGlow(in: cg, center: CGPoint(x: w * 0.18, y: h * 0.05), radius: w * 0.55, color: UIColor(red: 1.0, green: 0.95, blue: 0.78, alpha: 1), alpha: alpha * 0.55)

        case .lensFlare:
            let cx = w * CGFloat(0.22 + 0.56 * (sin(t * 0.7) * 0.5 + 0.5))
            let cy = h * CGFloat(0.25 + 0.25 * cos(t * 0.55))
            drawRadialGlow(in: cg, center: CGPoint(x: cx, y: cy), radius: w * 0.42, color: UIColor(red: 1.0, green: 0.88, blue: 0.62, alpha: 1), alpha: alpha * 0.78)
            // Vệt lóe ngang anamorphic
            let streakRect = CGRect(x: 0, y: cy - 4, width: w, height: 8)
            cg.setFillColor(UIColor(red: 0.65, green: 0.85, blue: 1.0, alpha: alpha * 0.45).cgColor)
            cg.fill(streakRect)
            // Các vòng phản xạ đối xứng qua tâm khung hình
            for k in 1...4 {
                let frac = CGFloat(k) * 0.35
                let fx = cx + (w * 0.5 - cx) * (1.0 + frac)
                let fy = cy + (h * 0.5 - cy) * (1.0 + frac)
                let r = CGFloat(14 + k * 10) * CGFloat(clip.particleSize)
                let col = (k % 2 == 0) ? UIColor.cyan : UIColor.orange
                drawRadialGlow(in: cg, center: CGPoint(x: fx, y: fy), radius: r, color: col, alpha: alpha * 0.38)
            }

        case .smoke, .fog:
            let isFog = (style == .fog)
            let puffs = max(6, Int((isFog ? 12.0 : 16.0) * clip.intensity))
            for i in 0..<puffs {
                let seed = Double(i) * 4.7
                let px = CGFloat(wrap01(hash01(seed) + t * (isFog ? 0.04 : 0.07) * (clip.windDirection >= 0 ? 1 : -1))) * (w + 180) - 90
                let py = isFog
                    ? h * CGFloat(0.55 + hash01(seed + 1) * 0.45)
                    : CGFloat(wrap01(hash01(seed + 1) - t * 0.09)) * h
                let r = w * CGFloat(0.28 + hash01(seed + 2) * 0.28) * CGFloat(clip.particleSize)
                let col = isFog ? UIColor(white: 0.92, alpha: 1) : UIColor(white: 0.78, alpha: 1)
                drawRadialGlow(in: cg, center: CGPoint(x: px, y: py), radius: r, color: col, alpha: alpha * (isFog ? 0.28 : 0.24))
            }

        case .lightLeaks:
            let p1 = CGFloat(sin(t * 1.1) * 0.5 + 0.5)
            let p2 = CGFloat(cos(t * 0.85) * 0.5 + 0.5)
            drawRadialGlow(in: cg, center: CGPoint(x: w * (0.1 + 0.3 * p1), y: h * 0.2), radius: w * 0.78, color: UIColor(red: 1.0, green: 0.42, blue: 0.12, alpha: 1), alpha: alpha * 0.65 * (0.5 + 0.5 * p1))
            drawRadialGlow(in: cg, center: CGPoint(x: w * (0.9 - 0.3 * p2), y: h * 0.78), radius: w * 0.82, color: UIColor(red: 1.0, green: 0.18, blue: 0.48, alpha: 1), alpha: alpha * 0.58 * (0.5 + 0.5 * p2))
        }
    }

    // MARK: - 11. Mưa / Mưa rào / Gió / Sấm chớp (Weather)

    private func drawRainSystem(clip: EffectTimelineClip, cg: CGContext, size: CGSize, t: Double, alpha: CGFloat, heavy: Bool) {
        let count = max(24, Int((heavy ? 180.0 : 95.0) * clip.intensity))
        let unit = size.width / 720.0
        cg.setLineCap(.round)

        for i in 0..<count {
            let st = particleState(index: i, clip: clip, size: size, t: t, defaultGravity: heavy ? 1.8 : 1.15, defaultWind: heavy ? 0.35 : 0.14)
            let len = CGFloat((heavy ? 42.0 : 26.0) * (0.7 + hash01(Double(i) * 6.3) * 0.6)) * st.depthZ * CGFloat(clip.particleSize) * unit
            let slant = CGFloat((heavy ? 9.0 : 4.0) + clip.windDirection * 18.0) * st.depthZ * unit
            let a = st.lifeAlpha * alpha * (heavy ? 0.72 : 0.55)

            cg.setStrokeColor(UIColor(red: 0.82, green: 0.92, blue: 1.0, alpha: a).cgColor)
            cg.setLineWidth(max(0.8, (heavy ? 2.2 : 1.4) * st.depthZ * unit))
            cg.move(to: CGPoint(x: st.x, y: st.y))
            cg.addLine(to: CGPoint(x: st.x + slant, y: st.y + len))
            cg.strokePath()
        }
    }

    private func drawWindSystem(clip: EffectTimelineClip, cg: CGContext, size: CGSize, t: Double, alpha: CGFloat) {
        let count = max(8, Int(22.0 * clip.intensity))
        let unit = size.width / 720.0
        cg.setLineCap(.round)

        for i in 0..<count {
            let seed = Double(i) * 5.3
            let dir: Double = clip.windDirection >= 0 ? 1.0 : -1.0
            let startX = CGFloat(wrap01(hash01(seed) + t * 0.95 * dir)) * (size.width + 240) - 120
            let baseY = CGFloat(hash01(seed + 2.1)) * size.height
            let len = CGFloat(120 + hash01(seed + 3.7) * 180) * CGFloat(clip.particleSize) * unit

            let path = UIBezierPath()
            path.move(to: CGPoint(x: startX, y: baseY))
            path.addCurve(
                to: CGPoint(x: startX + len * CGFloat(dir), y: baseY + CGFloat(sin(t * 3.0 + seed) * 18)),
                controlPoint1: CGPoint(x: startX + len * 0.35 * CGFloat(dir), y: baseY - 14),
                controlPoint2: CGPoint(x: startX + len * 0.7 * CGFloat(dir), y: baseY + 14)
            )
            cg.setStrokeColor(UIColor.white.withAlphaComponent(alpha * 0.42).cgColor)
            cg.setLineWidth(max(1.2, 2.5 * unit))
            cg.addPath(path.cgPath)
            cg.strokePath()
        }
    }

    private func drawLightningSystem(clip: EffectTimelineClip, cg: CGContext, size: CGSize, t: Double, alpha: CGFloat) {
        let cycle = t.truncatingRemainder(dividingBy: 2.1)
        guard cycle < 0.28 || (cycle > 0.34 && cycle < 0.44) else { return }

        let flashStrength: CGFloat = (cycle < 0.28) ? CGFloat(1.0 - cycle / 0.28) : 0.65
        // Lóe sáng toàn bầu trời
        cg.setFillColor(UIColor(red: 0.85, green: 0.92, blue: 1.0, alpha: alpha * 0.38 * flashStrength).cgColor)
        cg.fill(CGRect(origin: .zero, size: size))

        // Tia sét chính + nhánh phụ phân nhánh
        let boltSeed = floor(t / 2.1) * 13.7
        var x = size.width * CGFloat(0.25 + hash01(boltSeed) * 0.5)
        var y: CGFloat = 0
        let mainPath = UIBezierPath()
        mainPath.move(to: CGPoint(x: x, y: y))

        let segments = 10
        for seg in 1...segments {
            y = size.height * CGFloat(seg) / CGFloat(segments) * 0.88
            x += CGFloat((hash01(boltSeed + Double(seg) * 3.1) - 0.5) * 90.0)
            mainPath.addLine(to: CGPoint(x: x, y: y))

            if seg == 3 || seg == 6 {
                let branch = UIBezierPath()
                branch.move(to: CGPoint(x: x, y: y))
                branch.addLine(to: CGPoint(x: x + CGFloat(seg == 3 ? -55 : 65), y: y + size.height * 0.14))
                cg.setStrokeColor(UIColor(red: 0.72, green: 0.88, blue: 1.0, alpha: alpha * 0.85 * flashStrength).cgColor)
                cg.setLineWidth(2.2)
                cg.addPath(branch.cgPath)
                cg.strokePath()
            }
        }

        // Hào quang xanh dương bên ngoài tia sét
        cg.setStrokeColor(UIColor(red: 0.55, green: 0.82, blue: 1.0, alpha: alpha * 0.65 * flashStrength).cgColor)
        cg.setLineWidth(8.5)
        cg.addPath(mainPath.cgPath)
        cg.strokePath()

        // Lõi trắng rực bên trong tia sét
        cg.setStrokeColor(UIColor.white.withAlphaComponent(alpha * flashStrength).cgColor)
        cg.setLineWidth(2.8)
        cg.addPath(mainPath.cgPath)
        cg.strokePath()
    }

    // MARK: - Drawing Primitives

    private func fillGradientPath(_ path: UIBezierPath, in cg: CGContext, startColor: UIColor, endColor: UIColor, bounds: CGRect) {
        cg.saveGState()
        cg.addPath(path.cgPath)
        cg.clip()
        let colors = [startColor.cgColor, endColor.cgColor] as CFArray
        if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            cg.drawLinearGradient(grad, start: CGPoint(x: bounds.minX, y: bounds.minY), end: CGPoint(x: bounds.maxX, y: bounds.maxY), options: [])
        }
        cg.restoreGState()
    }

    private func drawRadialGlow(in cg: CGContext, center: CGPoint, radius: CGFloat, color: UIColor, alpha: CGFloat) {
        guard radius > 0.5, alpha > 0.005 else { return }
        let colors = [color.withAlphaComponent(alpha).cgColor, color.withAlphaComponent(0).cgColor] as CFArray
        if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            cg.drawRadialGradient(grad, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
        }
    }

    private func hash01(_ v: Double) -> Double {
        let s = sin(v * 12.9898 + 78.233) * 43758.5453
        return s - floor(s)
    }

    private func wrap01(_ v: Double) -> Double {
        let r = v.truncatingRemainder(dividingBy: 1.0)
        return r < 0 ? r + 1.0 : r
    }
}
