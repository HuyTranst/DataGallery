import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreML
import Vision

/// Điểm cần xóa mụn / nốt ruồi / vết dơ (tọa độ chuẩn hóa 0...1 tính từ góc trên-trái)
struct HealingSpot: Equatable, Identifiable {
    let id = UUID()
    let normalizedX: CGFloat
    let normalizedY: CGFloat
    let radiusRatio: CGFloat // Tỷ lệ bán kính so với cạnh nhỏ của ảnh
}

/// Cấu hình kéo dài chân (chia 3 vùng dọc: giữ nguyên phần trên & dưới, kéo giãn vùng giữa)
struct LegStretchConfig: Equatable {
    var topY: CGFloat = 0.50       // Mép trên vùng kéo (0...1), mặc định nửa dưới
    var bottomY: CGFloat = 0.95    // Mép dưới vùng kéo (0...1)
    var stretchAmount: Double = 0.0 // 0.0 ... 0.5 (+0% đến +50% chiều cao vùng chọn)

    var isActive: Bool {
        stretchAmount > 0.005 && bottomY > topY + 0.05
    }
}

/// Bộ thông số chỉnh sửa ảnh
struct ImageEditSettings: Equatable {
    var sharpness: Double = 0.0      // 0.0 ... 2.0
    var denoise: Double = 0.0        // 0.0 ... 1.0
    var skinSmooth: Double = 0.0     // 0.0 ... 1.0 (Mịn da chỉ vùng da, giữ nét mắt/môi/nền)
    var beauty: Double = 0.0         // 0.0 ... 1.0 (Làm đẹp tổng thể: sáng trong, tươi tắn, nét mắt/tóc)
    var brightness: Double = 0.0     // -0.3 ... 0.3
    var contrast: Double = 1.0       // 0.6 ... 1.6
    var saturation: Double = 1.0     // 0.0 ... 1.8
    var upscaleFactor: Double = 1.0  // 1.0, 2.0, 4.0
    var autoEnhance: Bool = false
    var useCoreMLRealESRGAN: Bool = false
    var adjustPersonOnly: Bool = false // Tự nhận diện thân người (Vision AI), chỉ chỉnh sáng/màu/làm đẹp trên người, giữ nguyên nền
    var healingSpots: [HealingSpot] = []
    var cropRectNormalized: CGRect? = nil
    var legStretch: LegStretchConfig = LegStretchConfig()
}

/// Bộ xử lý ảnh tốc độ cao bằng Core Image (Metal GPU) và CoreML Real-ESRGAN (Neural Engine) chạy 100% local trên iPhone
final class ImageEnhancer {
    static let shared = ImageEnhancer()

    private let context: CIContext
    private let renderQueue = DispatchQueue(label: "com.huytranst.datagallery.imageenhancer.serial", qos: .userInitiated)
    private var cachedESRGANModel: MLModel?

    private init() {
        self.context = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])
    }

    var isRealESRGANAvailable: Bool {
        Bundle.main.url(forResource: "RealESRGANx4v3", withExtension: "mlmodelc") != nil
    }

    /// Tự động tách toàn bộ thân người khỏi nền bằng Apple Vision AI (chạy 100% local trên Neural Engine iOS 15+)
    static func generatePersonMask(for ciImage: CIImage, context: CIContext) -> CIImage? {
        guard let cgImg = context.createCGImage(ciImage, from: ciImage.extent) else { return nil }
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .accurate
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8

        let handler = VNImageRequestHandler(cgImage: cgImg, options: [:])
        do {
            try handler.perform([request])
            guard let pixelBuffer = request.results?.first?.pixelBuffer else { return nil }
            let rawMask = CIImage(cvPixelBuffer: pixelBuffer)
            let sx = ciImage.extent.width / max(1, rawMask.extent.width)
            let sy = ciImage.extent.height / max(1, rawMask.extent.height)
            var scaled = rawMask.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            scaled = scaled.transformed(by: CGAffineTransform(translationX: ciImage.extent.minX - scaled.extent.minX,
                                                              y: ciImage.extent.minY - scaled.extent.minY))
            // Làm mềm biên mask nhẹ để chuyển tiếp giữa người và nền tự nhiên, không lộ răng cưa
            let blur = CIFilter.gaussianBlur()
            blur.inputImage = scaled.clampedToExtent()
            blur.radius = Float(max(1.5, min(6.0, ciImage.extent.width * 0.0025)))
            return blur.outputImage?.cropped(to: ciImage.extent) ?? scaled.cropped(to: ciImage.extent)
        } catch {
            return nil
        }
    }

    private func loadESRGANModel() throws -> MLModel {
        if let cached = cachedESRGANModel {
            return cached
        }
        guard let modelURL = Bundle.main.url(forResource: "RealESRGANx4v3", withExtension: "mlmodelc") else {
            throw NSError(domain: "RealESRGAN", code: -1, userInfo: [NSLocalizedDescriptionKey: "Không tìm thấy model CoreML RealESRGANx4v3 trong ứng dụng."])
        }
        let config = MLModelConfiguration()
        config.computeUnits = .all
        let model = try MLModel(contentsOf: modelURL, configuration: config)
        cachedESRGANModel = model
        return model
    }

    /// Chạy AI Real-ESRGAN 4x hoàn toàn local trên Neural Engine/GPU theo cơ chế chia ô (tiled inference) tránh tràn RAM
    func upscaleWithRealESRGAN(image: UIImage, maxInputDimension: CGFloat = 1024) async throws -> UIImage {
        let model = try loadESRGANModel()

        return try await Task.detached(priority: .userInitiated) {
            let normalized = Self.normalizedUpImage(image)
            let prepared = Self.resizeIfNeeded(normalized, maxDimension: maxInputDimension)
            guard let cgInput = prepared.cgImage else {
                throw NSError(domain: "RealESRGAN", code: -2, userInfo: [NSLocalizedDescriptionKey: "Không đọc được dữ liệu CGImage."])
            }

            let inW = cgInput.width
            let inH = cgInput.height
            let scale = 4
            let tileSize = 256
            let overlap = 16
            let step = tileSize - overlap * 2 // 224

            let outW = inW * scale
            let outH = inH * scale

            let colorSpace = CGColorSpaceCreateDeviceRGB()
            guard let outContext = CGContext(
                data: nil,
                width: outW,
                height: outH,
                bitsPerComponent: 8,
                bytesPerRow: outW * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                throw NSError(domain: "RealESRGAN", code: -3, userInfo: [NSLocalizedDescriptionKey: "Không tạo được vùng nhớ đầu ra."])
            }

            let xTiles = max(1, Int(ceil(Double(max(0, inW - tileSize)) / Double(step))) + (inW > tileSize ? 1 : 0))
            let yTiles = max(1, Int(ceil(Double(max(0, inH - tileSize)) / Double(step))) + (inH > tileSize ? 1 : 0))

            for ty in 0..<yTiles {
                for tx in 0..<xTiles {
                    let startX = min(tx * step, max(0, inW - tileSize))
                    let startY = min(ty * step, max(0, inH - tileSize))
                    let cropW = min(tileSize, inW - startX)
                    let cropH = min(tileSize, inH - startY)

                    let cropRect = CGRect(x: startX, y: startY, width: cropW, height: cropH)
                    guard let tileCG = cgInput.cropping(to: cropRect) else { continue }

                    // Tạo buffer 256x256 (pad nếu ảnh nhỏ hơn 256)
                    guard let inputBuffer = Self.makePixelBuffer(from: tileCG, width: tileSize, height: tileSize) else {
                        continue
                    }

                    let provider = try MLDictionaryFeatureProvider(dictionary: [
                        "input": MLFeatureValue(pixelBuffer: inputBuffer)
                    ])
                    let prediction = try model.prediction(from: provider)
                    guard let outBuffer = prediction.featureValue(for: "output")?.imageBufferValue,
                          let outTileCG = Self.cgImage(from: outBuffer) else {
                        continue
                    }

                    // Tính phần cắt bỏ viền overlap để ghép liền mạch không lộ vết nối
                    let padLeft = (tx == 0) ? 0 : overlap
                    let padTop = (ty == 0) ? 0 : overlap
                    let validW = cropW - padLeft
                    let validH = cropH - padTop

                    let srcRect = CGRect(
                        x: padLeft * scale,
                        y: padTop * scale,
                        width: validW * scale,
                        height: validH * scale
                    )
                    guard let croppedOutCG = outTileCG.cropping(to: srcRect) else { continue }

                    // CGContext có gốc tọa độ ở góc dưới-trái, nên đảo trục Y khi vẽ
                    let destX = (startX + padLeft) * scale
                    let destYTop = (startY + padTop) * scale
                    let destRect = CGRect(
                        x: destX,
                        y: outH - destYTop - validH * scale,
                        width: validW * scale,
                        height: validH * scale
                    )
                    outContext.draw(croppedOutCG, in: destRect)
                }
            }

            guard let finalCG = outContext.makeImage() else {
                throw NSError(domain: "RealESRGAN", code: -4, userInfo: [NSLocalizedDescriptionKey: "Không ghép được ảnh đầu ra."])
            }
            return UIImage(cgImage: finalCG, scale: 1.0, orientation: .up)
        }.value
    }

    /// Xử lý ảnh theo cấu hình (chạy trên background thread để mượt UI)
    func process(image: UIImage, settings: ImageEditSettings, maxPreviewDimension: CGFloat? = nil) async -> UIImage? {
        var baseImage = image

        // Nếu có vùng crop, cắt ảnh gốc trước
        if let normCrop = settings.cropRectNormalized {
            baseImage = Self.cropUIImage(baseImage, normalizedRect: normCrop)
        }

        // Nếu có kéo dài chân, áp dụng trước khi chạy bộ lọc
        if settings.legStretch.isActive {
            baseImage = Self.applyLegStretch(settings.legStretch, to: baseImage)
        }

        if settings.useCoreMLRealESRGAN && isRealESRGANAvailable {
            let maxIn: CGFloat = (maxPreviewDimension != nil) ? 384 : 1024
            if let aiUpscaled = try? await upscaleWithRealESRGAN(image: baseImage, maxInputDimension: maxIn) {
                baseImage = aiUpscaled
            }
        }

        let inputForRender = baseImage
        return await withCheckedContinuation { (continuation: CheckedContinuation<UIImage?, Never>) in
            renderQueue.async {
                autoreleasepool {
                    guard var ciImage = CIImage(image: inputForRender) else {
                        continuation.resume(returning: nil)
                        return
                    }

                    let orientation = Self.cgImagePropertyOrientation(from: inputForRender.imageOrientation)
                    ciImage = ciImage.oriented(orientation)

                    if let maxDim = maxPreviewDimension {
                        let extent = ciImage.extent
                        let currentMax = max(extent.width, extent.height)
                        if currentMax > maxDim && currentMax > 0 {
                            let scale = maxDim / currentMax
                            let lanczos = CIFilter.lanczosScaleTransform()
                            lanczos.inputImage = ciImage
                            lanczos.scale = Float(scale)
                            lanczos.aspectRatio = 1.0
                            if let out = lanczos.outputImage {
                                ciImage = out
                            }
                        }
                    } else if !settings.useCoreMLRealESRGAN && settings.upscaleFactor > 1.0 {
                        let extent = ciImage.extent
                        let maxAllowedOutput: CGFloat = 6000
                        let targetMax = max(extent.width, extent.height) * settings.upscaleFactor
                        let effectiveScale = targetMax > maxAllowedOutput
                            ? (maxAllowedOutput / max(extent.width, extent.height))
                            : settings.upscaleFactor

                        if effectiveScale > 1.01 {
                            let lanczos = CIFilter.lanczosScaleTransform()
                            lanczos.inputImage = ciImage
                            lanczos.scale = Float(effectiveScale)
                            lanczos.aspectRatio = 1.0
                            if let out = lanczos.outputImage {
                                ciImage = out
                            }
                        }
                    }

                    let baseBeforeAdjust = ciImage
                    let personMaskForAdjust: CIImage? = settings.adjustPersonOnly
                        ? Self.generatePersonMask(for: baseBeforeAdjust, context: self.context)
                        : nil

                    if settings.autoEnhance {
                        let filters = ciImage.autoAdjustmentFilters(options: [
                            .enhance: true,
                            .redEye: false
                        ])
                        for filter in filters {
                            filter.setValue(ciImage, forKey: kCIInputImageKey)
                            if let out = filter.outputImage {
                                ciImage = out
                            }
                        }
                    }

                    if !settings.healingSpots.isEmpty {
                        ciImage = Self.applyHealingSpots(settings.healingSpots, to: ciImage)
                    }

                    if settings.skinSmooth > 0.01 {
                        ciImage = Self.applySkinSmoothing(amount: settings.skinSmooth, to: ciImage, context: self.context)
                    }

                    if settings.beauty > 0.01 {
                        ciImage = Self.applyBeautyEnhancement(amount: settings.beauty, to: ciImage)
                    }

                    if settings.denoise > 0.01 {
                        let nr = CIFilter.noiseReduction()
                        nr.inputImage = ciImage
                        nr.noiseLevel = Float(settings.denoise * 0.04)
                        nr.sharpness = 0.4
                        if let out = nr.outputImage {
                            ciImage = out
                        }
                    }

                    if abs(settings.brightness) > 0.005 || abs(settings.contrast - 1.0) > 0.005 || abs(settings.saturation - 1.0) > 0.005 {
                        let colorControls = CIFilter.colorControls()
                        colorControls.inputImage = ciImage
                        colorControls.brightness = Float(settings.brightness)
                        colorControls.contrast = Float(settings.contrast)
                        colorControls.saturation = Float(settings.saturation)
                        if let out = colorControls.outputImage {
                            ciImage = out
                        }
                    }

                    if settings.sharpness > 0.01 {
                        let sharpen = CIFilter.sharpenLuminance()
                        sharpen.inputImage = ciImage
                        sharpen.sharpness = Float(settings.sharpness * 0.8)
                        if let out = sharpen.outputImage {
                            ciImage = out
                        }

                        let unsharp = CIFilter.unsharpMask()
                        unsharp.inputImage = ciImage
                        unsharp.radius = 1.8
                        unsharp.intensity = Float(settings.sharpness * 0.45)
                        if let out = unsharp.outputImage {
                            ciImage = out
                        }
                    }

                    // Nếu bật "Chỉ chỉnh người": trộn ảnh đã chỉnh với nền gốc bằng Person Segmentation Mask mềm
                    if settings.adjustPersonOnly, let mask = personMaskForAdjust {
                        let blend = CIFilter.blendWithMask()
                        blend.inputImage = ciImage
                        blend.backgroundImage = baseBeforeAdjust
                        blend.maskImage = mask
                        if let out = blend.outputImage?.cropped(to: baseBeforeAdjust.extent) {
                            ciImage = out
                        }
                    }

                    guard let cgImage = self.context.createCGImage(ciImage, from: ciImage.extent) else {
                        continuation.resume(returning: nil)
                        return
                    }
                    continuation.resume(returning: UIImage(cgImage: cgImage, scale: 1.0, orientation: .up))
                }
            }
        }
    }

    // MARK: - Xóa mụn / vết dơ & Làm đẹp mịn da (CoreImage GPU)

    /// Xóa mụn, nốt ruồi, vết dơ bằng cách lấy mẫu vùng sạch xung quanh và hòa trộn viền mượt (radial feather)
    private static func applyHealingSpots(_ spots: [HealingSpot], to input: CIImage) -> CIImage {
        let extent = input.extent
        guard extent.width > 0, extent.height > 0 else { return input }
        let minDim = min(extent.width, extent.height)
        var current = input

        for spot in spots {
            let cx = extent.minX + spot.normalizedX * extent.width
            // CIImage có trục Y hướng lên, ngược với UIKit/SwiftUI
            let cy = extent.minY + (1.0 - spot.normalizedY) * extent.height
            let radius = max(6.0, spot.radiusRatio * minDim)
            let sampleOffset = radius * 1.45

            // Pha trộn 4 hướng xung quanh (trên, dưới, trái, phải) để lấy nền da/môi trường tự nhiên nhất
            let offsets: [(CGFloat, CGFloat)] = [
                (sampleOffset, 0),
                (-sampleOffset, 0),
                (0, sampleOffset),
                (0, -sampleOffset)
            ]

            var blendedPatch: CIImage?
            for (idx, (dx, dy)) in offsets.enumerated() {
                let sampleX = min(max(cx + dx, extent.minX + radius), extent.maxX - radius)
                let sampleY = min(max(cy + dy, extent.minY + radius), extent.maxY - radius)
                let shiftX = cx - sampleX
                let shiftY = cy - sampleY

                let shifted = current
                    .clampedToExtent()
                    .transformed(by: CGAffineTransform(translationX: shiftX, y: shiftY))
                    .cropped(to: extent)

                if let existing = blendedPatch {
                    let dissolve = CIFilter.dissolveTransition()
                    dissolve.inputImage = existing
                    dissolve.targetImage = shifted
                    dissolve.time = Float(1.0 / Double(idx + 1))
                    blendedPatch = dissolve.outputImage?.cropped(to: extent) ?? existing
                } else {
                    blendedPatch = shifted
                }
            }

            guard let patch = blendedPatch else { continue }

            // Mặt nạ tròn mờ dần ở viền để hòa nhập mượt vào vùng xung quanh
            let radial = CIFilter.radialGradient()
            radial.center = CGPoint(x: cx, y: cy)
            radial.radius0 = Float(radius * 0.45)
            radial.radius1 = Float(radius * 1.15)
            radial.color0 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)
            radial.color1 = CIColor(red: 0, green: 0, blue: 0, alpha: 0)

            guard let maskImage = radial.outputImage?.cropped(to: extent) else { continue }

            let blend = CIFilter.blendWithMask()
            blend.inputImage = patch
            blend.backgroundImage = current
            blend.maskImage = maskImage
            if let out = blend.outputImage?.cropped(to: extent) {
                current = out
            }
        }
        return current
    }

    /// Bảng màu 3D LUT (32x32x32) nhận diện chính xác tông màu da người (YCbCr) để chỉ làm mịn vùng da, không làm mờ nền/tóc/áo
    private static let skinMaskCubeData: Data = {
        let size = 32
        var cube = [Float](repeating: 0, count: size * size * size * 4)
        var offset = 0
        for bIdx in 0..<size {
            let b = Float(bIdx) / Float(size - 1)
            for gIdx in 0..<size {
                let g = Float(gIdx) / Float(size - 1)
                for rIdx in 0..<size {
                    let r = Float(rIdx) / Float(size - 1)
                    let cb = 128.0 - 37.797 * r - 74.203 * g + 112.0 * b
                    let cr = 128.0 + 112.0 * r - 93.786 * g - 18.214 * b

                    // Smooth falloff quanh vùng màu da chuẩn Cb [77..127], Cr [133..173]
                    let cbScore = smoothRange(cb, minVal: 76, maxVal: 128, feather: 10)
                    let crScore = smoothRange(cr, minVal: 132, maxVal: 174, feather: 10)
                    let lum = 0.299 * r + 0.587 * g + 0.114 * b
                    let lumScore = smoothRange(lum, minVal: 0.12, maxVal: 0.96, feather: 0.08)

                    let maskVal = cbScore * crScore * lumScore
                    cube[offset] = maskVal
                    cube[offset + 1] = maskVal
                    cube[offset + 2] = maskVal
                    cube[offset + 3] = 1.0
                    offset += 4
                }
            }
        }
        return Data(bytes: cube, count: cube.count * MemoryLayout<Float>.size)
    }()

    private static func smoothRange(_ x: Float, minVal: Float, maxVal: Float, feather: Float) -> Float {
        if x <= minVal - feather || x >= maxVal + feather { return 0 }
        if x >= minVal && x <= maxVal { return 1 }
        if x < minVal { return (x - (minVal - feather)) / feather }
        return ((maxVal + feather) - x) / feather
    }

    /// Làm mịn da tự nhiên:
    /// 1. Tạo mặt nạ vùng da theo màu da (3D LUT) + loại trừ vùng mắt/lông mày/môi bằng Apple Vision.
    /// 2. Làm mịn nhẹ nhàng vùng da, giữ lại độ nét mắt/môi/tóc/áo/nền 100%.
    private static func applySkinSmoothing(amount: Double, to input: CIImage, context: CIContext) -> CIImage {
        let extent = input.extent
        let minDim = min(extent.width, extent.height)

        // 1. Tạo Skin-Tone Mask bằng 3D Color Cube
        let cubeFilter = CIFilter.colorCube()
        cubeFilter.inputImage = input
        cubeFilter.cubeDimension = 32
        cubeFilter.cubeData = skinMaskCubeData
        guard var skinMask = cubeFilter.outputImage?.cropped(to: extent) else { return input }

        // Làm mềm viền mặt nạ da
        let maskBlur = CIFilter.gaussianBlur()
        maskBlur.inputImage = skinMask.clampedToExtent()
        maskBlur.radius = Float(max(2.0, min(8.0, minDim * 0.008)))
        if let softMask = maskBlur.outputImage?.cropped(to: extent) {
            skinMask = softMask
        }

        // 2. Dùng Vision phát hiện khuôn mặt để bảo vệ tuyệt đối mắt, lông mày, môi (đục lỗ đen trên mask)
        if let cgForVision = context.createCGImage(input, from: extent) {
            let request = VNDetectFaceLandmarksRequest()
            let handler = VNImageRequestHandler(cgImage: cgForVision, orientation: .up, options: [:])
            if (try? handler.perform([request])) != nil,
               let observations = request.results, !observations.isEmpty {
                if let protectionMask = Self.buildFacialFeaturesProtectionMask(
                    observations: observations,
                    size: extent.size
                ), let ciProtection = CIImage(image: protectionMask) {
                    let positionedProtection = ciProtection.transformed(
                        by: CGAffineTransform(translationX: extent.minX, y: extent.minY)
                    )
                    let multiply = CIFilter.multiplyCompositing()
                    multiply.inputImage = positionedProtection
                    multiply.backgroundImage = skinMask
                    if let protectedMask = multiply.outputImage?.cropped(to: extent) {
                        skinMask = protectedMask
                    }
                }
            }
        }

        // 3. Tạo lớp da mịn giữ kết cấu tự nhiên (không dùng blur quá lớn gây bệt)
        let smoothRadius = max(1.5, min(5.5, (minDim / 300.0) * amount * 1.8))
        var smoothed = input.clampedToExtent()

        let nr = CIFilter.noiseReduction()
        nr.inputImage = smoothed
        nr.noiseLevel = Float(0.025 * amount)
        nr.sharpness = 0.35
        if let nrOut = nr.outputImage {
            smoothed = nrOut
        }

        let blur = CIFilter.gaussianBlur()
        blur.inputImage = smoothed
        blur.radius = Float(smoothRadius)
        guard let blurredSkin = blur.outputImage?.cropped(to: extent) else { return input }

        // Pha trộn vừa phải (tối đa 58%) để da vẫn còn độ thật, không bị nhựa
        let mixSkin = CIFilter.dissolveTransition()
        mixSkin.inputImage = input
        mixSkin.targetImage = blurredSkin
        mixSkin.time = Float(min(0.58, amount * 0.58))
        guard let naturalSmoothSkin = mixSkin.outputImage?.cropped(to: extent) else { return input }

        // Chỉ áp dụng lên đúng vùng mặt nạ da
        let blend = CIFilter.blendWithMask()
        blend.inputImage = naturalSmoothSkin
        blend.backgroundImage = input
        blend.maskImage = skinMask
        return blend.outputImage?.cropped(to: extent) ?? input
    }

    /// Vẽ mặt nạ nền trắng, tô đen (bảo vệ) vùng mắt, lông mày và môi để giữ nguyên độ sắc nét gốc
    private static func buildFacialFeaturesProtectionMask(observations: [VNFaceObservation], size: CGSize) -> UIImage? {
        guard size.width > 0, size.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)

        return renderer.image { ctx in
            let cgCtx = ctx.cgContext
            cgCtx.setFillColor(UIColor.white.cgColor)
            cgCtx.fill(CGRect(origin: .zero, size: size))

            cgCtx.setFillColor(UIColor.black.cgColor)

            for face in observations {
                let bbox = face.boundingBox
                let faceRect = CGRect(
                    x: bbox.minX * size.width,
                    y: (1.0 - bbox.maxY) * size.height,
                    width: bbox.width * size.width,
                    height: bbox.height * size.height
                )

                guard let landmarks = face.landmarks else { continue }
                let regions: [VNFaceLandmarkRegion2D?] = [
                    landmarks.leftEye,
                    landmarks.rightEye,
                    landmarks.leftEyebrow,
                    landmarks.rightEyebrow,
                    landmarks.outerLips
                ]

                for region in regions {
                    guard let region, region.pointCount >= 3 else { continue }
                    let pts = region.normalizedPoints.map { pt in
                        CGPoint(
                            x: faceRect.minX + pt.x * faceRect.width,
                            y: faceRect.minY + (1.0 - pt.y) * faceRect.height
                        )
                    }
                    let path = UIBezierPath()
                    path.move(to: pts[0])
                    for p in pts.dropFirst() { path.addLine(to: p) }
                    path.close()
                    cgCtx.addPath(path.cgPath)
                    cgCtx.fillPath()
                }
            }
        }
    }

    /// Làm đẹp tổng thể bức ảnh: sáng trong trẻo, cứu vùng tối, màu sắc rạng rỡ và tăng nét chi tiết
    private static func applyBeautyEnhancement(amount: Double, to input: CIImage) -> CIImage {
        let extent = input.extent
        var current = input

        // 1. Cân bằng vùng sáng/tối (nâng sáng vùng mặt ngược sáng)
        let shadowHighlight = CIFilter.highlightShadowAdjust()
        shadowHighlight.inputImage = current
        shadowHighlight.shadowAmount = Float(0.28 * amount)
        shadowHighlight.highlightAmount = Float(1.0 - 0.12 * amount)
        if let out = shadowHighlight.outputImage?.cropped(to: extent) {
            current = out
        }

        // 2. Tăng độ rạng rỡ, trong trẻo (Vibrance)
        let vibrance = CIFilter.vibrance()
        vibrance.inputImage = current
        vibrance.amount = Float(0.28 * amount)
        if let out = vibrance.outputImage?.cropped(to: extent) {
            current = out
        }

        // 3. Tương phản & sáng nhẹ
        let color = CIFilter.colorControls()
        color.inputImage = current
        color.brightness = Float(0.03 * amount)
        color.contrast = Float(1.0 + 0.08 * amount)
        color.saturation = Float(1.0 + 0.06 * amount)
        if let out = color.outputImage?.cropped(to: extent) {
            current = out
        }

        // 4. Làm nét chi tiết mắt, tóc, cảnh vật
        let sharpen = CIFilter.sharpenLuminance()
        sharpen.inputImage = current
        sharpen.sharpness = Float(0.45 * amount)
        if let out = sharpen.outputImage?.cropped(to: extent) {
            current = out
        }

        return current
    }

    // MARK: - Helpers cho CoreML PixelBuffer & Orientation

    static func normalizedUpImage(_ image: UIImage) -> UIImage {
        if image.imageOrientation == .up && image.scale == 1.0 { return image }
        let pixelW = image.size.width * image.scale
        let pixelH = image.size.height * image.scale
        let targetSize = CGSize(width: pixelW, height: pixelH)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    private static func cropUIImage(_ image: UIImage, normalizedRect: CGRect) -> UIImage {
        let normalized = normalizedUpImage(image)
        guard let cg = normalized.cgImage else { return image }
        let w = CGFloat(cg.width)
        let h = CGFloat(cg.height)
        let minX = min(max(normalizedRect.minX, 0), 1)
        let minY = min(max(normalizedRect.minY, 0), 1)
        let maxX = min(max(normalizedRect.maxX, 0), 1)
        let maxY = min(max(normalizedRect.maxY, 0), 1)
        let rect = CGRect(
            x: minX * w,
            y: minY * h,
            width: max(1, (maxX - minX) * w),
            height: max(1, (maxY - minY) * h)
        ).integral.intersection(CGRect(x: 0, y: 0, width: w, height: h))
        guard !rect.isNull, rect.width > 1, rect.height > 1, let cropped = cg.cropping(to: rect) else {
            return normalized
        }
        return UIImage(cgImage: cropped, scale: 1.0, orientation: .up)
    }

    static func resizeIfNeeded(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let currentMax = max(size.width, size.height)
        guard currentMax > maxDimension, currentMax > 0 else { return image }
        let ratio = maxDimension / currentMax
        let newSize = CGSize(width: floor(size.width * ratio), height: floor(size.height * ratio))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }

    /// Kéo dài chân theo 3 vùng dọc: giữ nguyên tỷ lệ phần trên & dưới, chỉ kéo giãn vùng nằm trong khung chọn
    static func applyLegStretch(_ config: LegStretchConfig, to image: UIImage) -> UIImage {
        guard config.isActive else { return image }
        let normalized = normalizedUpImage(image)
        guard let cg = normalized.cgImage else { return image }

        let w = CGFloat(cg.width)
        let h = CGFloat(cg.height)
        let topRatio = min(max(config.topY, 0.05), 0.90)
        let bottomRatio = min(max(config.bottomY, topRatio + 0.05), 1.0)

        let topH = floor(topRatio * h)
        let midH = floor((bottomRatio - topRatio) * h)
        let botH = max(0, h - topH - midH)
        guard midH > 2 else { return normalized }

        let stretchedMidH = floor(midH * CGFloat(1.0 + config.stretchAmount))
        let newTotalH = topH + stretchedMidH + botH

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: w, height: newTotalH), format: format)

        return renderer.image { ctx in
            ctx.cgContext.interpolationQuality = .high

            // 1. Phần trên (đầu, mặt, thân trên) giữ nguyên 100%
            if topH > 0, let topCG = cg.cropping(to: CGRect(x: 0, y: 0, width: w, height: topH)) {
                UIImage(cgImage: topCG, scale: 1.0, orientation: .up)
                    .draw(in: CGRect(x: 0, y: 0, width: w, height: topH))
            }

            // 2. Phần chân trong khung chọn được kéo dãn xuống dưới
            if let midCG = cg.cropping(to: CGRect(x: 0, y: topH, width: w, height: midH)) {
                UIImage(cgImage: midCG, scale: 1.0, orientation: .up)
                    .draw(in: CGRect(x: 0, y: topH, width: w, height: stretchedMidH))
            }

            // 3. Phần dưới khung (bàn chân, giày, nền đất) giữ nguyên 100%
            if botH > 0, let botCG = cg.cropping(to: CGRect(x: 0, y: topH + midH, width: w, height: botH)) {
                UIImage(cgImage: botCG, scale: 1.0, orientation: .up)
                    .draw(in: CGRect(x: 0, y: topH + stretchedMidH, width: w, height: botH))
            }
        }
    }

    private static func makePixelBuffer(from cgImage: CGImage, width: Int, height: Int) -> CVPixelBuffer? {
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true
        ]
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let buffer = pixelBuffer else { return nil }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        guard let ctx = CGContext(
            data: baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else {
            return nil
        }

        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        // Vẽ vào phần trên-trái (trong CGContext trục Y hướng lên, nên đặt ở height - cgImage.height)
        ctx.draw(
            cgImage,
            in: CGRect(x: 0, y: height - cgImage.height, width: cgImage.width, height: cgImage.height)
        )
        return buffer
    }

    private static func cgImage(from pixelBuffer: CVPixelBuffer) -> CGImage? {
        let ciImg = CIImage(cvPixelBuffer: pixelBuffer)
        let ctx = CIContext(options: [.useSoftwareRenderer: false])
        return ctx.createCGImage(ciImg, from: ciImg.extent)
    }

    /// Gọi Gemini Vision API (nếu có key) để phân tích ảnh và gợi ý bộ thông số làm nét/màu sắc tối ưu nhất
    func suggestSettingsWithGemini(image: UIImage, apiKey: String) async throws -> ImageEditSettings {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw NSError(domain: "GeminiAI", code: -1, userInfo: [NSLocalizedDescriptionKey: "Chưa nhập Gemini API Key trong Cài đặt."])
        }

        let resized = Self.resizeIfNeeded(image, maxDimension: 768)
        guard let jpegData = resized.jpegData(compressionQuality: 0.75) else {
            throw NSError(domain: "GeminiAI", code: -2, userInfo: [NSLocalizedDescriptionKey: "Không đọc được dữ liệu ảnh."])
        }
        let base64Str = jpegData.base64EncodedString()

        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.8-flash:generateContent?key=\(trimmedKey)") else {
            throw NSError(domain: "GeminiAI", code: -3, userInfo: [NSLocalizedDescriptionKey: "URL không hợp lệ."])
        }

        let prompt = """
        Analyze this image's lighting, sharpness, noise, skin/portrait quality, and colors. Return ONLY a JSON object with optimal enhancement parameters in these exact ranges:
        - "sharpness": number from 0.0 to 1.5
        - "denoise": number from 0.0 to 0.8
        - "skinSmooth": number from 0.0 to 0.85 (use 0.35-0.7 if there is a human face/skin, 0.0 otherwise)
        - "brightness": number from -0.15 to 0.15
        - "contrast": number from 0.85 to 1.35
        - "saturation": number from 0.85 to 1.35
        Example: {"sharpness": 0.7, "denoise": 0.25, "skinSmooth": 0.5, "brightness": 0.03, "contrast": 1.12, "saturation": 1.08}
        """

        let body: [String: Any] = [
            "contents": [
                [
                    "parts": [
                        ["text": prompt],
                        ["inline_data": ["mime_type": "image/jpeg", "data": base64Str]]
                    ]
                ]
            ],
            "generationConfig": [
                "response_mime_type": "application/json"
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        if let httpResp = response as? HTTPURLResponse, !(200...299).contains(httpResp.statusCode) {
            let msg = String(data: data, encoding: .utf8) ?? "Mã lỗi \(httpResp.statusCode)"
            throw NSError(domain: "GeminiAI", code: httpResp.statusCode, userInfo: [NSLocalizedDescriptionKey: "Gemini lỗi: \(msg)"])
        }

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = root["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let text = parts.first?["text"] as? String,
              let jsonData = text.data(using: .utf8),
              let parsed = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw NSError(domain: "GeminiAI", code: -4, userInfo: [NSLocalizedDescriptionKey: "Không phân tích được phản hồi từ Gemini."])
        }

        var result = ImageEditSettings()
        result.sharpness = clamp((parsed["sharpness"] as? Double) ?? 0.6, min: 0.0, max: 2.0)
        result.denoise = clamp((parsed["denoise"] as? Double) ?? 0.2, min: 0.0, max: 1.0)
        result.skinSmooth = clamp((parsed["skinSmooth"] as? Double) ?? 0.0, min: 0.0, max: 1.0)
        result.brightness = clamp((parsed["brightness"] as? Double) ?? 0.0, min: -0.3, max: 0.3)
        result.contrast = clamp((parsed["contrast"] as? Double) ?? 1.08, min: 0.6, max: 1.6)
        result.saturation = clamp((parsed["saturation"] as? Double) ?? 1.05, min: 0.0, max: 1.8)
        result.upscaleFactor = 2.0
        result.autoEnhance = false
        return result
    }

    private func clamp(_ value: Double, min minVal: Double, max maxVal: Double) -> Double {
        Swift.max(minVal, Swift.min(maxVal, value))
    }

    private static func cgImagePropertyOrientation(from uiOrientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch uiOrientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}
