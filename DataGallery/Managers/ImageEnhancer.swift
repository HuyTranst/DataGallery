import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// Bộ thông số chỉnh sửa ảnh
struct ImageEditSettings: Equatable {
    var sharpness: Double = 0.0      // 0.0 ... 2.0
    var denoise: Double = 0.0        // 0.0 ... 1.0
    var brightness: Double = 0.0     // -0.3 ... 0.3
    var contrast: Double = 1.0       // 0.6 ... 1.6
    var saturation: Double = 1.0     // 0.0 ... 1.8
    var upscaleFactor: Double = 1.0  // 1.0, 2.0, 4.0
    var autoEnhance: Bool = false
}

/// Bộ xử lý ảnh tốc độ cao bằng Core Image (Metal GPU) trên máy và tùy chọn phân tích tối ưu bằng Gemini API
final class ImageEnhancer {
    static let shared = ImageEnhancer()

    private let context: CIContext

    private init() {
        self.context = CIContext(options: [.useSoftwareRenderer: false])
    }

    /// Xử lý ảnh theo cấu hình (chạy trên background thread để mượt UI)
    func process(image: UIImage, settings: ImageEditSettings, maxPreviewDimension: CGFloat? = nil) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            guard var ciImage = CIImage(image: image) else { return nil }

            // Chuẩn hóa hướng xoay (orientation)
            let orientation = Self.cgImagePropertyOrientation(from: image.imageOrientation)
            ciImage = ciImage.oriented(orientation)

            // Nếu đang tạo ảnh xem trước (preview), thu nhỏ trước để phản hồi tức thì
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
            } else if settings.upscaleFactor > 1.0 {
                // Khi xuất/lưu thật: tăng độ phân giải bằng Lanczos chất lượng cao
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

            // 1. Tự động tối ưu của Apple (Auto Enhance)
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

            // 2. Khử nhiễu trước khi làm nét
            if settings.denoise > 0.01 {
                let nr = CIFilter.noiseReduction()
                nr.inputImage = ciImage
                nr.noiseLevel = Float(settings.denoise * 0.04)
                nr.sharpness = 0.4
                if let out = nr.outputImage {
                    ciImage = out
                }
            }

            // 3. Ánh sáng, tương phản, bão hòa màu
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

            // 4. Làm nét chi tiết (Sharpen Luminance + Unsharp Mask)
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

    /// Gọi Gemini Vision API (nếu có key) để phân tích ảnh và gợi ý bộ thông số làm nét/màu sắc tối ưu nhất
    func suggestSettingsWithGemini(image: UIImage, apiKey: String) async throws -> ImageEditSettings {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw NSError(domain: "GeminiAI", code: -1, userInfo: [NSLocalizedDescriptionKey: "Chưa nhập Gemini API Key trong Cài đặt."])
        }

        // Thu nhỏ ảnh gửi lên Gemini để phản hồi siêu nhanh (< 2s)
        let resized = resizeForAPI(image: image, maxDimension: 768)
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

    private func resizeForAPI(image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let currentMax = max(size.width, size.height)
        guard currentMax > maxDimension, currentMax > 0 else { return image }
        let ratio = maxDimension / currentMax
        let newSize = CGSize(width: size.width * ratio, height: size.height * ratio)
        let renderer = UIGraphicsImageRenderer(size: newSize)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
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
