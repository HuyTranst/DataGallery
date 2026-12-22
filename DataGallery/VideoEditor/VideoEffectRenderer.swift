import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreGraphics

/// Bộ render hợp nhất (CoreImage Metal GPU + CoreGraphics) dùng chung cho cả Preview và Xuất MP4:
/// - Biến đổi & chỉnh màu clip (Crop, Rotate, Flip, Zoom, Pan, Brightness, Contrast, Saturation, Temp, Sharpness, Opacity)
/// - 26 hiệu ứng chuyển cảnh (4 nhóm)
/// - 23 hiệu ứng phủ thời tiết / thiên nhiên / điện ảnh
/// - Lớp văn bản tiếng Việt động (Animation In/Out, Stroke, Shadow, Background)
final class VideoEffectRenderer {
    static let shared = VideoEffectRenderer()

    let ciContext: CIContext
    private let renderQueue = DispatchQueue(label: "com.huytranst.datagallery.videoeditor.render", qos: .userInitiated)
    private var effectThumbCache: [VideoEffectType: UIImage] = [:]

    private init() {
        self.ciContext = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])
    }

    // MARK: - 1. Biến đổi & Bộ lọc màu Clip

    func prepareClipImage(_ rawImage: CIImage, clip: VideoTimelineClip, canvasSize: CGSize) -> CIImage {
        var img = rawImage
        let origExtent = img.extent
        guard origExtent.width > 1, origExtent.height > 1 else {
            return CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: canvasSize))
        }

        // Đưa về gốc (0, 0)
        img = img.transformed(by: CGAffineTransform(translationX: -origExtent.minX, y: -origExtent.minY))

        // Crop tương đối
        if clip.cropLeft > 0 || clip.cropRight > 0 || clip.cropTop > 0 || clip.cropBottom > 0 {
            let w = img.extent.width
            let h = img.extent.height
            let cLeft = min(max(clip.cropLeft, 0), 0.45) * w
            let cRight = min(max(clip.cropRight, 0), 0.45) * w
            let cTop = min(max(clip.cropTop, 0), 0.45) * h
            let cBottom = min(max(clip.cropBottom, 0), 0.45) * h
            let cropRect = CGRect(
                x: cLeft,
                y: cBottom,
                width: max(4, w - cLeft - cRight),
                height: max(4, h - cTop - cBottom)
            )
            img = img.cropped(to: cropRect)
                .transformed(by: CGAffineTransform(translationX: -cropRect.minX, y: -cropRect.minY))
        }

        // Xoay 90 / 180 / 270
        let rot = ((clip.rotationDegrees % 360) + 360) % 360
        if rot == 90 {
            img = img.oriented(.right)
        } else if rot == 180 {
            img = img.oriented(.down)
        } else if rot == 270 {
            img = img.oriented(.left)
        }

        // Đưa về gốc (0, 0)
        img = img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))

        // Flip ngang / dọc
        if clip.flipHorizontal {
            img = img.transformed(by: CGAffineTransform(scaleX: -1, y: 1)
                .translatedBy(x: -img.extent.width, y: 0))
        }
        if clip.flipVertical {
            img = img.transformed(by: CGAffineTransform(scaleX: 1, y: -1)
                .translatedBy(x: 0, y: -img.extent.height))
        }

        // Căn tỷ lệ vào canvas (Aspect Fit * zoom + offset)
        let iw = max(1, img.extent.width)
        let ih = max(1, img.extent.height)
        let fitScale = min(canvasSize.width / iw, canvasSize.height / ih)
        let totalScale = fitScale * CGFloat(max(0.2, clip.zoom))

        let scaledW = iw * totalScale
        let scaledH = ih * totalScale
        let tx = (canvasSize.width - scaledW) * 0.5 + CGFloat(clip.offsetX) * canvasSize.width
        let ty = (canvasSize.height - scaledH) * 0.5 - CGFloat(clip.offsetY) * canvasSize.height

        img = img.transformed(by: CGAffineTransform(scaleX: totalScale, y: totalScale))
            .transformed(by: CGAffineTransform(translationX: tx, y: ty))

        // Màu sắc: Brightness, Contrast, Saturation
        if abs(clip.brightness) > 0.005 || abs(clip.contrast - 1.0) > 0.005 || abs(clip.saturation - 1.0) > 0.005 {
            let color = CIFilter.colorControls()
            color.inputImage = img
            color.brightness = Float(clip.brightness)
            color.contrast = Float(clip.contrast)
            color.saturation = Float(clip.saturation)
            if let out = color.outputImage { img = out }
        }

        // Nhiệt độ màu (Temperature)
        if abs(clip.temperature) > 0.01 {
            let temp = CIFilter.temperatureAndTint()
            temp.inputImage = img
            temp.neutral = CIVector(x: 6500, y: 0)
            temp.targetNeutral = CIVector(x: 6500 - CGFloat(clip.temperature) * 2400, y: 0)
            if let out = temp.outputImage { img = out }
        }

        // Độ nét (Sharpness)
        if clip.sharpness > 0.01 {
            let sharp = CIFilter.sharpenLuminance()
            sharp.inputImage = img
            sharp.sharpness = Float(clip.sharpness * 0.8)
            if let out = sharp.outputImage { img = out }
        }

        // Opacity
        if clip.opacity < 0.995 {
            img = applyAlpha(CGFloat(max(0, clip.opacity)), to: img)
        }

        let canvasRect = CGRect(origin: .zero, size: canvasSize)
        let bg = CIImage(color: .black).cropped(to: canvasRect)
        return img.composited(over: bg).cropped(to: canvasRect)
    }

    // MARK: - 2. Hiệu ứng chuyển cảnh (26 loại)

    func applyTransition(
        from imgA: CIImage,
        to imgB: CIImage,
        transition: ClipTransition,
        progress rawProgress: Double,
        canvasSize: CGSize
    ) -> CIImage {
        let t = min(max(rawProgress, 0.0), 1.0)
        let intensity = min(max(transition.intensity, 0.1), 1.0)
        let rect = CGRect(origin: .zero, size: canvasSize)
        let ease = t * t * (3.0 - 2.0 * t) // smoothstep

        switch transition.type {
        case .fade, .crossfade, .dissolve:
            let dissolve = CIFilter.dissolveTransition()
            dissolve.inputImage = imgA
            dissolve.targetImage = imgB
            dissolve.time = Float(ease)
            return dissolve.outputImage?.cropped(to: rect) ?? imgB

        case .blackFade:
            let black = CIImage(color: .black).cropped(to: rect)
            if t < 0.5 {
                return mix(imgA, black, t: t * 2.0, rect: rect)
            } else {
                return mix(black, imgB, t: (t - 0.5) * 2.0, rect: rect)
            }

        case .whiteFade, .flash:
            let white = CIImage(color: .white).cropped(to: rect)
            let peak = transition.type == .flash ? 0.45 : 0.5
            if t < peak {
                return mix(imgA, white, t: (t / peak) * intensity, rect: rect)
            } else {
                return mix(white, imgB, t: (t - peak) / (1.0 - peak), rect: rect)
            }

        case .blur, .softBlur, .dreamy, .bokeh:
            let maxBlur = (transition.type == .softBlur ? 18.0 : 34.0) * intensity
            let blurPeak = sin(t * .pi) * maxBlur
            let blurredA = gaussianBlur(imgA, radius: blurPeak, rect: rect)
            let blurredB = gaussianBlur(imgB, radius: blurPeak, rect: rect)
            var out = mix(blurredA, blurredB, t: ease, rect: rect)
            if transition.type == .dreamy || transition.type == .bokeh {
                let bloom = CIFilter.bloom()
                bloom.inputImage = out
                bloom.intensity = Float(sin(t * .pi) * 0.8 * intensity)
                bloom.radius = 12
                out = bloom.outputImage?.cropped(to: rect) ?? out
            }
            return out

        case .glow, .lightLeak, .filmBurn:
            let base = mix(imgA, imgB, t: ease, rect: rect)
            let flareColor: CIColor = transition.type == .filmBurn
                ? CIColor(red: 1.0, green: 0.35, blue: 0.08, alpha: CGFloat(sin(t * .pi) * 0.85 * intensity))
                : CIColor(red: 1.0, green: 0.85, blue: 0.55, alpha: CGFloat(sin(t * .pi) * 0.75 * intensity))
            let flare = CIImage(color: flareColor).cropped(to: rect)
            let add = CIFilter.additionCompositing()
            add.inputImage = flare
            add.backgroundImage = base
            return add.outputImage?.cropped(to: rect) ?? base

        case .zoomIn, .smoothZoom:
            let scaleA = 1.0 + ease * 0.45 * intensity
            let scaleB = (1.0 + 0.35 * intensity) - ease * 0.35 * intensity
            let scaledA = scaleCentered(imgA, scale: scaleA, canvasSize: canvasSize)
            let scaledB = scaleCentered(imgB, scale: scaleB, canvasSize: canvasSize)
            return mix(scaledA, scaledB, t: ease, rect: rect)

        case .zoomOut, .pull:
            let scaleA = max(0.4, 1.0 - ease * 0.35 * intensity)
            let scaleB = max(0.5, 0.7 + ease * 0.3)
            let scaledA = scaleCentered(imgA, scale: scaleA, canvasSize: canvasSize)
            let scaledB = scaleCentered(imgB, scale: scaleB, canvasSize: canvasSize)
            return mix(scaledA, scaledB, t: ease, rect: rect)

        case .slideLeft, .push:
            let dx = -CGFloat(ease) * canvasSize.width
            let a = imgA.transformed(by: CGAffineTransform(translationX: dx, y: 0))
            let b = imgB.transformed(by: CGAffineTransform(translationX: dx + canvasSize.width, y: 0))
            return b.composited(over: a).cropped(to: rect)

        case .slideRight:
            let dx = CGFloat(ease) * canvasSize.width
            let a = imgA.transformed(by: CGAffineTransform(translationX: dx, y: 0))
            let b = imgB.transformed(by: CGAffineTransform(translationX: dx - canvasSize.width, y: 0))
            return b.composited(over: a).cropped(to: rect)

        case .slideUp:
            let dy = CGFloat(ease) * canvasSize.height
            let a = imgA.transformed(by: CGAffineTransform(translationX: 0, y: dy))
            let b = imgB.transformed(by: CGAffineTransform(translationX: 0, y: dy - canvasSize.height))
            return b.composited(over: a).cropped(to: rect)

        case .slideDown:
            let dy = -CGFloat(ease) * canvasSize.height
            let a = imgA.transformed(by: CGAffineTransform(translationX: 0, y: dy))
            let b = imgB.transformed(by: CGAffineTransform(translationX: 0, y: dy + canvasSize.height))
            return b.composited(over: a).cropped(to: rect)

        case .wipe:
            let splitX = CGFloat(ease) * canvasSize.width
            let leftPart = imgB.cropped(to: CGRect(x: 0, y: 0, width: splitX, height: canvasSize.height))
            return leftPart.composited(over: imgA).cropped(to: rect)

        case .spin:
            let angleA = CGFloat(ease * .pi * 0.6 * intensity)
            let angleB = CGFloat(-(1.0 - ease) * .pi * 0.6 * intensity)
            let rotA = rotateCentered(imgA, angle: angleA, canvasSize: canvasSize)
            let rotB = rotateCentered(imgB, angle: angleB, canvasSize: canvasSize)
            return mix(rotA, rotB, t: ease, rect: rect)

        case .motionBlur, .radialBlur:
            let blurAmt = sin(t * .pi) * 28.0 * intensity
            let motion = CIFilter.motionBlur()
            motion.inputImage = mix(imgA, imgB, t: ease, rect: rect)
            motion.radius = Float(blurAmt)
            motion.angle = 0
            return motion.outputImage?.cropped(to: rect) ?? imgB

        case .distortion:
            let twirl = CIFilter.twirlDistortion()
            twirl.inputImage = mix(imgA, imgB, t: ease, rect: rect)
            twirl.center = CGPoint(x: canvasSize.width * 0.5, y: canvasSize.height * 0.5)
            twirl.radius = Float(min(canvasSize.width, canvasSize.height) * 0.5)
            twirl.angle = Float(sin(t * .pi) * 2.2 * intensity)
            return twirl.outputImage?.cropped(to: rect) ?? imgB
        }
    }

    // MARK: - 3. Hiệu ứng phủ Track 3 (23 hiệu ứng)

    func applyEffect(_ clip: EffectTimelineClip, to input: CIImage, time: Double, canvasSize: CGSize) -> CIImage {
        let rect = CGRect(origin: .zero, size: canvasSize)
        let localTime = max(0, time - clip.startTime) * clip.speed
        let intensity = min(max(clip.intensity, 0.1), 1.0)
        let opacity = min(max(clip.opacity, 0.05), 1.0)

        switch clip.effectType {
        // Nhóm bộ lọc CoreImage trực tiếp
        case .vintage:
            let sepia = CIFilter.sepiaTone()
            sepia.inputImage = input
            sepia.intensity = Float(0.75 * intensity)
            let vign = CIFilter.vignette()
            vign.inputImage = sepia.outputImage ?? input
            vign.intensity = Float(1.2 * intensity)
            vign.radius = 2.0
            let styled = vign.outputImage?.cropped(to: rect) ?? input
            return mix(input, styled, t: opacity, rect: rect)

        case .glow:
            let bloom = CIFilter.bloom()
            bloom.inputImage = input
            bloom.intensity = Float(0.85 * intensity)
            bloom.radius = Float(12.0 * intensity)
            let styled = bloom.outputImage?.cropped(to: rect) ?? input
            return mix(input, styled, t: opacity, rect: rect)

        case .blur:
            let blurred = gaussianBlur(input, radius: 14.0 * intensity, rect: rect)
            return mix(input, blurred, t: opacity, rect: rect)

        case .vignette:
            let vign = CIFilter.vignette()
            vign.inputImage = input
            vign.intensity = Float(2.2 * intensity)
            vign.radius = Float(max(0.6, 2.0 - intensity))
            let styled = vign.outputImage?.cropped(to: rect) ?? input
            return mix(input, styled, t: opacity, rect: rect)

        case .filmGrain:
            let noise = CIFilter.randomGenerator().outputImage?.cropped(to: rect)
            let mono = CIFilter.colorControls()
            mono.inputImage = noise
            mono.saturation = 0
            mono.contrast = 1.4
            guard let grain = mono.outputImage?.cropped(to: rect) else { return input }
            let grainAlpha = applyAlpha(CGFloat(0.18 * intensity * opacity), to: grain)
            return grainAlpha.composited(over: input).cropped(to: rect)

        default:
            // Nhóm hiệu ứng hạt & ánh sáng procedural vẽ bằng CoreGraphics (deterministic theo localTime)
            guard let overlayUI = drawProceduralOverlay(
                type: clip.effectType,
                time: localTime,
                intensity: intensity,
                opacity: opacity,
                size: canvasSize
            ), let overlayCI = CIImage(image: overlayUI) else {
                return input
            }
            return overlayCI.composited(over: input).cropped(to: rect)
        }
    }

    /// Vẽ các hiệu ứng hạt & ánh sáng động (Tuyết, Mưa, Lá rơi, Cánh hoa, Bong bóng, Đom đóm, Tia nắng, Sấm chớp, Bokeh, Light Leak...)
    private func drawProceduralOverlay(
        type: VideoEffectType,
        time: Double,
        intensity: Double,
        opacity: Double,
        size: CGSize
    ) -> UIImage? {
        let scaleFactor: CGFloat = min(1.0, 720.0 / max(1, max(size.width, size.height)))
        let renderSize = CGSize(width: max(64, floor(size.width * scaleFactor)), height: max(64, floor(size.height * scaleFactor)))

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: renderSize, format: format)

        let img = renderer.image { ctx in
            self.drawParticleEffect(
                type: type,
                in: ctx.cgContext,
                renderSize: renderSize,
                time: time,
                intensity: intensity,
                opacity: opacity
            )
        }

        if renderSize == size {
            return img
        }
        let upFormat = UIGraphicsImageRendererFormat()
        upFormat.scale = 1.0
        upFormat.opaque = false
        return UIGraphicsImageRenderer(size: size, format: upFormat).image { _ in
            img.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private func drawParticleEffect(
        type: VideoEffectType,
        in cg: CGContext,
        renderSize: CGSize,
        time: Double,
        intensity: Double,
        opacity: Double
    ) {
        let w = renderSize.width
        let h = renderSize.height
        let alphaScale = CGFloat(opacity)

        switch type {
            case .snow:
                let count = Int(55 * intensity) + 15
                for i in 0..<count {
                    let seed = Double(i * 137 + 19)
                    let baseX = hash01(seed)
                    let baseY = hash01(seed + 1)
                    let speedY = 0.14 + hash01(seed + 2) * 0.18
                    let radius = CGFloat(2.0 + hash01(seed + 3) * 4.5)
                    let y = CGFloat((baseY + time * speedY).truncatingRemainder(dividingBy: 1.0)) * h
                    let sway = sin(time * 2.0 + seed) * 14.0
                    let x = CGFloat(baseX) * w + CGFloat(sway)
                    cg.setFillColor(UIColor.white.withAlphaComponent((0.55 + CGFloat(hash01(seed + 4)) * 0.4) * alphaScale).cgColor)
                    cg.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
                }

            case .rain, .drizzle:
                let isDrizzle = (type == .drizzle)
                let count = Int((isDrizzle ? 70 : 120) * intensity) + 20
                cg.setLineCap(.round)
                for i in 0..<count {
                    let seed = Double(i * 97 + 7)
                    let baseX = hash01(seed)
                    let baseY = hash01(seed + 1)
                    let speedY = (isDrizzle ? 0.8 : 1.5) + hash01(seed + 2) * 0.7
                    let len = CGFloat(isDrizzle ? 12 : 26) * CGFloat(0.7 + hash01(seed + 3) * 0.6)
                    let y = CGFloat((baseY + time * speedY).truncatingRemainder(dividingBy: 1.0)) * (h + len) - len
                    let x = CGFloat(baseX) * w
                    cg.setStrokeColor(UIColor(red: 0.85, green: 0.93, blue: 1.0, alpha: (isDrizzle ? 0.35 : 0.55) * alphaScale).cgColor)
                    cg.setLineWidth(isDrizzle ? 1.0 : 1.6)
                    cg.move(to: CGPoint(x: x, y: y))
                    cg.addLine(to: CGPoint(x: x - (isDrizzle ? 2 : 5), y: y + len))
                    cg.strokePath()
                }

            case .fog, .smoke:
                let count = Int(10 * intensity) + 5
                for i in 0..<count {
                    let seed = Double(i * 53 + 11)
                    let baseX = hash01(seed)
                    let baseY = (type == .fog ? 0.45 : 0.15) + hash01(seed + 1) * 0.55
                    let x = CGFloat((baseX + time * 0.04 * (i % 2 == 0 ? 1 : -1) + 10).truncatingRemainder(dividingBy: 1.0)) * w
                    let y = CGFloat(baseY) * h
                    let r = w * CGFloat(0.28 + hash01(seed + 2) * 0.22)
                    let color = type == .fog ? UIColor.white : UIColor(white: 0.82, alpha: 1.0)
                    drawSoftRadialGlow(in: cg, center: CGPoint(x: x, y: y), radius: r, color: color, alpha: 0.22 * CGFloat(intensity) * alphaScale)
                }

            case .sunbeams, .sunlight, .lensFlare, .lightLeak:
                let cx = w * (type == .lightLeak ? CGFloat(0.15 + 0.1 * sin(time)) : 0.82)
                let cy = h * 0.12
                let tint: UIColor
                switch type {
                case .lightLeak: tint = UIColor(red: 1.0, green: 0.45, blue: 0.15, alpha: 1.0)
                case .lensFlare: tint = UIColor(red: 0.95, green: 0.88, blue: 1.0, alpha: 1.0)
                default: tint = UIColor(red: 1.0, green: 0.92, blue: 0.65, alpha: 1.0)
                }
                drawSoftRadialGlow(in: cg, center: CGPoint(x: cx, y: cy), radius: w * 0.65, color: tint, alpha: 0.45 * CGFloat(intensity) * alphaScale)
                if type == .sunbeams || type == .sunlight {
                    let rayCount = 7
                    for r in 0..<rayCount {
                        let angle = CGFloat(Double(r) * 0.16 + 0.35 + sin(time * 0.7) * 0.04)
                        cg.saveGState()
                        cg.translateBy(x: cx, y: cy)
                        cg.rotate(by: angle)
                        cg.setFillColor(tint.withAlphaComponent(0.11 * CGFloat(intensity) * alphaScale).cgColor)
                        cg.fill(CGRect(x: -18, y: 0, width: 36, height: h * 1.4))
                        cg.restoreGState()
                    }
                }

            case .lightning:
                let cycle = time.truncatingRemainder(dividingBy: 2.8)
                if cycle < 0.22 {
                    let flashAlpha = CGFloat((1.0 - cycle / 0.22) * 0.55 * intensity) * alphaScale
                    cg.setFillColor(UIColor(red: 0.88, green: 0.94, blue: 1.0, alpha: flashAlpha).cgColor)
                    cg.fill(CGRect(origin: .zero, size: renderSize))
                    // Tia sét zigzag
                    cg.setStrokeColor(UIColor.white.withAlphaComponent(min(1.0, flashAlpha * 2.0)).cgColor)
                    cg.setLineWidth(3.0)
                    var bx = w * CGFloat(0.25 + hash01(floor(time / 2.8) * 31) * 0.5)
                    var by: CGFloat = 0
                    cg.move(to: CGPoint(x: bx, y: by))
                    for seg in 1...8 {
                        bx += CGFloat((hash01(Double(seg * 17) + floor(time)) - 0.5) * 55)
                        by += h * 0.1
                        cg.addLine(to: CGPoint(x: bx, y: by))
                    }
                    cg.strokePath()
                }

            case .fallingLeaves, .fallingPetals, .flyingPetals:
                let count = Int(30 * intensity) + 12
                let isLeaf = (type == .fallingLeaves)
                let isFlying = (type == .flyingPetals)
                for i in 0..<count {
                    let seed = Double(i * 113 + 5)
                    let baseX = hash01(seed)
                    let baseY = hash01(seed + 1)
                    let spY = (isFlying ? 0.10 : 0.20) + hash01(seed + 2) * 0.16
                    let spX = isFlying ? (0.22 + hash01(seed + 5) * 0.15) : 0.0
                    let y = CGFloat((baseY + time * spY).truncatingRemainder(dividingBy: 1.0)) * h
                    let x = CGFloat((baseX + time * spX + sin(time * 1.8 + seed) * 0.05 + 10).truncatingRemainder(dividingBy: 1.0)) * w
                    let sz = CGFloat(8.0 + hash01(seed + 3) * 10.0)
                    let angle = CGFloat(time * 1.6 + seed)

                    let color: UIColor = isLeaf
                        ? (i % 2 == 0 ? UIColor(red: 0.85, green: 0.42, blue: 0.12, alpha: 0.85 * alphaScale)
                                      : UIColor(red: 0.92, green: 0.65, blue: 0.15, alpha: 0.85 * alphaScale))
                        : (i % 2 == 0 ? UIColor(red: 1.0, green: 0.58, blue: 0.68, alpha: 0.82 * alphaScale)
                                      : UIColor(red: 1.0, green: 0.78, blue: 0.84, alpha: 0.82 * alphaScale))

                    cg.saveGState()
                    cg.translateBy(x: x, y: y)
                    cg.rotate(by: angle)
                    cg.setFillColor(color.cgColor)
                    cg.fillEllipse(in: CGRect(x: -sz * 0.65, y: -sz * 0.35, width: sz * 1.3, height: sz * 0.7))
                    cg.restoreGState()
                }

            case .bubbles:
                let count = Int(24 * intensity) + 10
                for i in 0..<count {
                    let seed = Double(i * 71 + 3)
                    let baseX = hash01(seed)
                    let baseY = hash01(seed + 1)
                    let speedY = 0.12 + hash01(seed + 2) * 0.14
                    let y = h - CGFloat((baseY + time * speedY).truncatingRemainder(dividingBy: 1.0)) * h
                    let x = CGFloat(baseX) * w + CGFloat(sin(time * 1.5 + seed) * 16.0)
                    let r = CGFloat(6.0 + hash01(seed + 3) * 16.0)
                    cg.setFillColor(UIColor(red: 0.8, green: 0.95, blue: 1.0, alpha: 0.18 * alphaScale).cgColor)
                    cg.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                    cg.setStrokeColor(UIColor.white.withAlphaComponent(0.55 * alphaScale).cgColor)
                    cg.setLineWidth(1.3)
                    cg.strokeEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                }

            case .lightDust, .fireflies, .sparkles, .bokeh:
                let count = Int((type == .bokeh ? 22 : 42) * intensity) + 12
                for i in 0..<count {
                    let seed = Double(i * 89 + 13)
                    let x = CGFloat(hash01(seed)) * w + CGFloat(sin(time * 0.9 + seed) * 18.0)
                    let y = CGFloat(hash01(seed + 1)) * h + CGFloat(cos(time * 0.8 + seed) * 18.0)
                    let pulse = CGFloat(0.35 + 0.65 * abs(sin(time * 2.2 + seed)))
                    let r: CGFloat = (type == .bokeh)
                        ? CGFloat(16.0 + hash01(seed + 2) * 26.0)
                        : CGFloat(2.5 + hash01(seed + 2) * 6.0)
                    let color: UIColor
                    switch type {
                    case .fireflies: color = UIColor(red: 0.95, green: 1.0, blue: 0.45, alpha: 1.0)
                    case .bokeh: color = (i % 2 == 0) ? UIColor(red: 1.0, green: 0.82, blue: 0.55, alpha: 1.0) : UIColor(red: 0.7, green: 0.85, blue: 1.0, alpha: 1.0)
                    default: color = UIColor(red: 1.0, green: 0.96, blue: 0.82, alpha: 1.0)
                    }
                    drawSoftRadialGlow(in: cg, center: CGPoint(x: x, y: y), radius: r, color: color, alpha: (type == .bokeh ? 0.32 : 0.75) * pulse * alphaScale)
                }

            default:
                break
            }
    }

    private func drawSoftRadialGlow(in cg: CGContext, center: CGPoint, radius: CGFloat, color: UIColor, alpha: CGFloat) {
        let colors = [color.withAlphaComponent(alpha).cgColor, color.withAlphaComponent(0).cgColor] as CFArray
        let locs: [CGFloat] = [0.0, 1.0]
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locs) else { return }
        cg.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }

    private func hash01(_ value: Double) -> Double {
        let s = sin(value * 12.9898 + 78.233) * 43758.5453
        return s - floor(s)
    }

    // MARK: - 4. Render lớp Văn bản (Track 4 - Hỗ trợ Bo viền, Chữ nổi, Chữ 3D, Neon, Khung nhãn, Chữ chạy, Chữ gợn sóng)

    func renderTextOverlay(_ clip: TextTimelineClip, at time: Double, canvasSize: CGSize) -> CIImage? {
        let localT = time - clip.startTime
        guard localT >= 0, localT <= clip.duration, !clip.text.isEmpty else { return nil }

        let animDuration = min(0.5, clip.duration * 0.3)
        var alpha: CGFloat = 1.0
        var offsetX: CGFloat = 0.0
        var offsetY: CGFloat = 0.0
        var animScale: CGFloat = 1.0

        let isMarquee = (clip.animationIn == .marquee || clip.animationOut == .marquee)
        let isWave = (clip.animationIn == .wave || clip.animationOut == .wave)

        // Animation In
        if localT < animDuration && animDuration > 0.01 {
            let p = CGFloat(localT / animDuration)
            switch clip.animationIn {
            case .none, .marquee, .wave: break
            case .fade: alpha *= p
            case .slideLeftToRight: offsetX -= (1.0 - p) * canvasSize.width * 0.35; alpha *= p
            case .slideBottomUp: offsetY += (1.0 - p) * canvasSize.height * 0.18; alpha *= p
            case .zoomIn: animScale *= (0.4 + 0.6 * p); alpha *= p
            }
        }

        // Animation Out
        let timeLeft = clip.duration - localT
        if timeLeft < animDuration && animDuration > 0.01 {
            let p = CGFloat(timeLeft / animDuration)
            switch clip.animationOut {
            case .none, .marquee, .wave: break
            case .fade: alpha *= p
            case .slideLeftToRight: offsetX += (1.0 - p) * canvasSize.width * 0.35; alpha *= p
            case .slideBottomUp: offsetY -= (1.0 - p) * canvasSize.height * 0.18; alpha *= p
            case .zoomIn: animScale *= (0.5 + 0.5 * p); alpha *= p
            }
        }

        // Chữ chạy liên tục từ phải sang trái (Marquee)
        if isMarquee {
            let cycle = (localT * 0.42).truncatingRemainder(dividingBy: 1.0)
            offsetX += canvasSize.width * (0.65 - CGFloat(cycle) * 1.30)
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: canvasSize, format: format)

        let img = renderer.image { ctx in
            let cg = ctx.cgContext
            cg.setAlpha(alpha)

            let scaleFactor = canvasSize.width / 720.0
            let fontSize = CGFloat(clip.fontSize) * scaleFactor * CGFloat(clip.scale) * animScale
            let uiFont = resolveFont(name: clip.fontName, size: max(12, fontSize))

            let paragraph = NSMutableParagraphStyle()
            switch clip.alignment {
            case .left: paragraph.alignment = .left
            case .center: paragraph.alignment = .center
            case .right: paragraph.alignment = .right
            }

            let textColor = UIColor(hexString: clip.textColorHex)
            var attrs: [NSAttributedString.Key: Any] = [
                .font: uiFont,
                .foregroundColor: textColor,
                .paragraphStyle: paragraph
            ]

            // Áp dụng kiểu chữ (Visual Style)
            switch clip.visualStyle {
            case .normal:
                if clip.hasShadow {
                    let shadow = NSShadow()
                    shadow.shadowColor = UIColor.black.withAlphaComponent(0.75)
                    shadow.shadowBlurRadius = 6 * scaleFactor
                    shadow.shadowOffset = CGSize(width: 2 * scaleFactor, height: 2 * scaleFactor)
                    attrs[.shadow] = shadow
                }
                if clip.hasStroke {
                    attrs[.strokeColor] = UIColor(hexString: clip.strokeColorHex)
                    attrs[.strokeWidth] = -3.0
                }
            case .outlined:
                attrs[.strokeColor] = UIColor(hexString: clip.strokeColorHex)
                attrs[.strokeWidth] = -6.5
                let shadow = NSShadow()
                shadow.shadowColor = UIColor.black.withAlphaComponent(0.55)
                shadow.shadowBlurRadius = 4 * scaleFactor
                shadow.shadowOffset = CGSize(width: 0, height: 2 * scaleFactor)
                attrs[.shadow] = shadow
            case .embossed:
                attrs[.strokeColor] = UIColor.white.withAlphaComponent(0.45)
                attrs[.strokeWidth] = -1.5
                let shadow = NSShadow()
                shadow.shadowColor = UIColor.black.withAlphaComponent(0.92)
                shadow.shadowBlurRadius = 2 * scaleFactor
                shadow.shadowOffset = CGSize(width: 4 * scaleFactor, height: 5 * scaleFactor)
                attrs[.shadow] = shadow
            case .extruded3D:
                attrs[.strokeColor] = UIColor.black.withAlphaComponent(0.85)
                attrs[.strokeWidth] = -2.5
            case .neon:
                let shadow = NSShadow()
                shadow.shadowColor = textColor.withAlphaComponent(0.95)
                shadow.shadowBlurRadius = 18 * scaleFactor
                shadow.shadowOffset = .zero
                attrs[.shadow] = shadow
            case .badge:
                let shadow = NSShadow()
                shadow.shadowColor = UIColor.black.withAlphaComponent(0.4)
                shadow.shadowBlurRadius = 3 * scaleFactor
                shadow.shadowOffset = CGSize(width: 0, height: 1.5 * scaleFactor)
                attrs[.shadow] = shadow
            }

            let nsText = clip.text as NSString
            let maxWidth = canvasSize.width * 0.88
            let textBounds = nsText.boundingRect(
                with: CGSize(width: maxWidth, height: canvasSize.height * 0.8),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attrs,
                context: nil
            )

            let cx = CGFloat(clip.posX) * canvasSize.width + offsetX
            let cy = CGFloat(clip.posY) * canvasSize.height + offsetY

            cg.saveGState()
            cg.translateBy(x: cx, y: cy)
            cg.rotate(by: CGFloat(clip.rotationDegrees * .pi / 180.0))

            let drawRect = CGRect(
                x: -textBounds.width * 0.5,
                y: -textBounds.height * 0.5,
                width: textBounds.width,
                height: textBounds.height
            )

            // Nền khung nhãn (badge) hoặc màu nền tùy chọn
            let bgColor = UIColor(hexString: clip.backgroundColorHex)
            if clip.visualStyle == .badge {
                let pad: CGFloat = 16 * scaleFactor
                let bgRect = drawRect.insetBy(dx: -pad, dy: -pad * 0.6)
                let path = UIBezierPath(roundedRect: bgRect, cornerRadius: 14 * scaleFactor)
                let fillCol = bgColor.cgColor.alpha > 0.05 ? bgColor : UIColor(red: 0.96, green: 0.16, blue: 0.36, alpha: 0.92)
                fillCol.setFill()
                path.fill()
                UIColor.white.withAlphaComponent(0.85).setStroke()
                path.lineWidth = 2.0 * scaleFactor
                path.stroke()
            } else if bgColor.cgColor.alpha > 0.02 {
                let pad: CGFloat = 12 * scaleFactor
                let bgRect = drawRect.insetBy(dx: -pad, dy: -pad * 0.6)
                let path = UIBezierPath(roundedRect: bgRect, cornerRadius: 10 * scaleFactor)
                bgColor.setFill()
                path.fill()
            }

            // Vẽ chữ gợn sóng (từng ký tự nhấp nhô theo hình sin) hoặc vẽ nguyên khối (kèm đùn 3D / Neon)
            if isWave {
                let chars = Array(clip.text)
                var totalW: CGFloat = 0
                var charWidths: [CGFloat] = []
                for ch in chars {
                    let s = String(ch) as NSString
                    let w = s.size(withAttributes: attrs).width
                    charWidths.append(w)
                    totalW += w
                }
                var cursorX = -totalW * 0.5
                let amp = 9.0 * scaleFactor * CGFloat(clip.scale)
                for (i, ch) in chars.enumerated() {
                    let s = String(ch) as NSString
                    let w = charWidths[i]
                    let waveY = sin(localT * 6.0 + Double(i) * 0.65) * Double(amp)
                    let cRect = CGRect(x: cursorX, y: -textBounds.height * 0.5 + CGFloat(waveY), width: w + 4, height: textBounds.height + 6)
                    drawStyledText(s, in: cRect, style: clip.visualStyle, baseAttrs: attrs, scaleFactor: scaleFactor)
                    cursorX += w
                }
            } else {
                drawStyledText(nsText, in: drawRect, style: clip.visualStyle, baseAttrs: attrs, scaleFactor: scaleFactor)
            }
            cg.restoreGState()
        }

        return CIImage(image: img)
    }

    private func drawStyledText(
        _ text: NSString,
        in rect: CGRect,
        style: TextVisualStyle,
        baseAttrs: [NSAttributedString.Key: Any],
        scaleFactor: CGFloat
    ) {
        switch style {
        case .extruded3D:
            // Đùn 6 lớp bóng 3D tạo chiều sâu rõ nét
            var depthAttrs = baseAttrs
            depthAttrs[.strokeColor] = nil
            depthAttrs[.strokeWidth] = nil
            depthAttrs[.foregroundColor] = UIColor.black.withAlphaComponent(0.68)
            for step in stride(from: 6, through: 1, by: -1) {
                let d = CGFloat(step) * 1.45 * scaleFactor
                text.draw(in: rect.offsetBy(dx: d, dy: d), withAttributes: depthAttrs)
            }
            text.draw(in: rect, withAttributes: baseAttrs)
        case .neon:
            // Vẽ 2 lần để ánh sáng Neon rực rỡ rõ nét
            text.draw(in: rect, withAttributes: baseAttrs)
            text.draw(in: rect, withAttributes: baseAttrs)
        case .embossed:
            // Lớp highlight sáng mảnh phía trên trái + bóng sâu phía dưới phải
            var hiAttrs = baseAttrs
            hiAttrs[.shadow] = nil
            hiAttrs[.strokeColor] = nil
            hiAttrs[.foregroundColor] = UIColor.white.withAlphaComponent(0.65)
            text.draw(in: rect.offsetBy(dx: -1.5 * scaleFactor, dy: -1.5 * scaleFactor), withAttributes: hiAttrs)
            text.draw(in: rect, withAttributes: baseAttrs)
        default:
            text.draw(in: rect, withAttributes: baseAttrs)
        }
    }

    func resolveFont(name: String, size: CGFloat) -> UIFont {
        switch name {
        case "System Bold": return UIFont.systemFont(ofSize: size, weight: .bold)
        case "System Heavy": return UIFont.systemFont(ofSize: size, weight: .heavy)
        case "System Regular": return UIFont.systemFont(ofSize: size, weight: .regular)
        case "Serif Bold": return UIFont(name: "Georgia-Bold", size: size) ?? UIFont.boldSystemFont(ofSize: size)
        case "Rounded Bold":
            if let desc = UIFont.systemFont(ofSize: size, weight: .bold).fontDescriptor.withDesign(.rounded) {
                return UIFont(descriptor: desc, size: size)
            }
            return UIFont.boldSystemFont(ofSize: size)
        default:
            return UIFont(name: name, size: size) ?? UIFont.boldSystemFont(ofSize: size)
        }
    }

    // MARK: - 5. Thumbnail xem trước từng hiệu ứng

    func thumbnail(for effectType: VideoEffectType) -> UIImage {
        if let cached = effectThumbCache[effectType] { return cached }
        let size = CGSize(width: 120, height: 120)
        let baseImg = UIGraphicsImageRenderer(size: size).image { ctx in
            let colors = [UIColor(red: 0.14, green: 0.22, blue: 0.36, alpha: 1).cgColor,
                          UIColor(red: 0.07, green: 0.10, blue: 0.18, alpha: 1).cgColor] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                ctx.cgContext.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
        }
        guard let baseCI = CIImage(image: baseImg) else { return baseImg }
        let dummyClip = EffectTimelineClip(effectType: effectType, startTime: 0, duration: 5, intensity: 0.9, speed: 1.0, opacity: 0.95)
        let outCI = applyEffect(dummyClip, to: baseCI, time: 1.2, canvasSize: size)
        if let cg = ciContext.createCGImage(outCI, from: CGRect(origin: .zero, size: size)) {
            let result = UIImage(cgImage: cg)
            effectThumbCache[effectType] = result
            return result
        }
        return baseImg
    }

    // MARK: - CIImage Helpers

    func renderToUIImage(_ ciImage: CIImage, size: CGSize) -> UIImage? {
        renderQueue.sync {
            autoreleasepool {
                guard let cg = ciContext.createCGImage(ciImage, from: CGRect(origin: .zero, size: size)) else {
                    return nil
                }
                return UIImage(cgImage: cg, scale: 1.0, orientation: .up)
            }
        }
    }

    private func mix(_ a: CIImage, _ b: CIImage, t: Double, rect: CGRect) -> CIImage {
        let dissolve = CIFilter.dissolveTransition()
        dissolve.inputImage = a
        dissolve.targetImage = b
        dissolve.time = Float(min(max(t, 0), 1))
        return dissolve.outputImage?.cropped(to: rect) ?? b
    }

    private func gaussianBlur(_ input: CIImage, radius: Double, rect: CGRect) -> CIImage {
        guard radius > 0.2 else { return input }
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = input.clampedToExtent()
        blur.radius = Float(radius)
        return blur.outputImage?.cropped(to: rect) ?? input
    }

    private func applyAlpha(_ alpha: CGFloat, to input: CIImage) -> CIImage {
        let matrix = CIFilter.colorMatrix()
        matrix.inputImage = input
        matrix.aVector = CIVector(x: 0, y: 0, z: 0, w: alpha)
        return matrix.outputImage ?? input
    }

    private func scaleCentered(_ input: CIImage, scale: Double, canvasSize: CGSize) -> CIImage {
        let cx = canvasSize.width * 0.5
        let cy = canvasSize.height * 0.5
        let t = CGAffineTransform(translationX: cx, y: cy)
            .scaledBy(x: CGFloat(scale), y: CGFloat(scale))
            .translatedBy(x: -cx, y: -cy)
        return input.transformed(by: t).cropped(to: CGRect(origin: .zero, size: canvasSize))
    }

    private func rotateCentered(_ input: CIImage, angle: CGFloat, canvasSize: CGSize) -> CIImage {
        let cx = canvasSize.width * 0.5
        let cy = canvasSize.height * 0.5
        let t = CGAffineTransform(translationX: cx, y: cy)
            .rotated(by: angle)
            .translatedBy(x: -cx, y: -cy)
        return input.transformed(by: t).cropped(to: CGRect(origin: .zero, size: canvasSize))
    }
}
