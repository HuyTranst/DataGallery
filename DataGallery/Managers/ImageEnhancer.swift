import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreML

/// Bộ thông số chỉnh sửa ảnh
struct ImageEditSettings: Equatable {
    var sharpness: Double = 0.0      // 0.0 ... 2.0
    var denoise: Double = 0.0        // 0.0 ... 1.0
    var brightness: Double = 0.0     // -0.3 ... 0.3
    var contrast: Double = 1.0       // 0.6 ... 1.6
    var saturation: Double = 1.0     // 0.0 ... 1.8
    var upscaleFactor: Double = 1.0  // 1.0, 2.0, 4.0
    var autoEnhance: Bool = false
    var useCoreMLRealESRGAN: Bool = false
}

/// Bộ xử lý ảnh tốc độ cao bằng Core Image (Metal GPU) và CoreML Real-ESRGAN (Neural Engine) chạy 100% local trên iPhone
final class ImageEnhancer {
    static let shared = ImageEnhancer()

    private let context: CIContext
    private var cachedESRGANModel: MLModel?

    private init() {
        self.context = CIContext(options: [.useSoftwareRenderer: false])
    }

    var isRealESRGANAvailable: Bool {
        Bundle.main.url(forResource: "RealESRGANx4v3", withExtension: "mlmodelc") != nil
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

        if settings.useCoreMLRealESRGAN && isRealESRGANAvailable {
            let maxIn: CGFloat = (maxPreviewDimension != nil) ? 384 : 1024
            if let aiUpscaled = try? await upscaleWithRealESRGAN(image: image, maxInputDimension: maxIn) {
                baseImage = aiUpscaled
            }
        }

        return await Task.detached(priority: .userInitiated) {
            guard var ciImage = CIImage(image: baseImage) else { return nil }

            let orientation = Self.cgImagePropertyOrientation(from: baseImage.imageOrientation)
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

            guard let cgImage = self.context.createCGImage(ciImage, from: ciImage.extent) else {
                return nil
            }
            return UIImage(cgImage: cgImage, scale: 1.0, orientation: .up)
        }.value
    }

    // MARK: - Helpers cho CoreML PixelBuffer & Orientation

    private static func normalizedUpImage(_ image: UIImage) -> UIImage {
        if image.imageOrientation == .up { return image }
        let renderer = UIGraphicsImageRenderer(size: image.size)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }

    private static func resizeIfNeeded(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let currentMax = max(size.width, size.height)
        guard currentMax > maxDimension, currentMax > 0 else { return image }
        let ratio = maxDimension / currentMax
        let newSize = CGSize(width: floor(size.width * ratio), height: floor(size.height * ratio))
        let renderer = UIGraphicsImageRenderer(size: newSize)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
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

        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent?key=\(trimmedKey)") else {
            throw NSError(domain: "GeminiAI", code: -3, userInfo: [NSLocalizedDescriptionKey: "URL không hợp lệ."])
        }

        let prompt = """
        Analyze this image's lighting, sharpness, noise, and colors. Return ONLY a JSON object with optimal enhancement parameters in these exact ranges:
        - "sharpness": number from 0.0 to 1.5
        - "denoise": number from 0.0 to 0.8
        - "brightness": number from -0.15 to 0.15
        - "contrast": number from 0.85 to 1.35
        - "saturation": number from 0.85 to 1.35
        Example: {"sharpness": 0.7, "denoise": 0.25, "brightness": 0.03, "contrast": 1.12, "saturation": 1.08}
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
