import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

/// Công cụ Làm liền lạc ảnh ghép (AI Local):
/// Tự động phát hiện khớp nối ở cổ / thân, cân bằng chênh lệch màu da & độ sáng giữa 2 phần ghép,
/// và xóa mờ vết khớp cứng chỉ trên thân người (không làm đổi màu nền phía sau).
struct SeamlessBodyBlendView: View {
    @Environment(\.dismiss) private var dismiss

    let sourceImage: UIImage
    var onApply: (UIImage) -> Void

    enum MatchDirection: String, CaseIterable, Identifiable {
        case bodyToFace = "Khớp thân theo mặt"
        case faceToBody = "Khớp mặt theo thân"
        case averageBoth = "Hòa trung bình 2 bên"
        var id: String { rawValue }
    }

    @State private var neckSeamY: CGFloat = 0.34       // Vị trí đường khớp cổ (0...1 từ trên xuống)
    @State private var enableSecondSeam: Bool = false  // Bật thêm khớp thứ 2 ở thân dưới (nếu ảnh có 2 khớp)
    @State private var lowerSeamY: CGFloat = 0.62
    @State private var colorMatchStrength: CGFloat = 0.85
    @State private var seamFeatherWidth: CGFloat = 0.08
    @State private var matchDirection: MatchDirection = .bodyToFace

    @State private var history: [UIImage] = []
    @State private var historyIndex: Int = -1
    @State private var isProcessing: Bool = false
    @State private var isComparingOriginal: Bool = false
    @State private var statusText: String? = nil

    private var currentImage: UIImage {
        if isComparingOriginal { return sourceImage }
        if historyIndex >= 0 && historyIndex < history.count {
            return history[historyIndex]
        }
        return sourceImage
    }

    var body: some View {
        NavigationView {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 8) {
                    // Khung xem ảnh kèm 1 hoặc 2 đường chỉ thị khớp nối
                    GeometryReader { geo in
                        ZStack {
                            Image(uiImage: currentImage)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: geo.size.width - 20, maxHeight: geo.size.height - 16)
                                .overlay {
                                    if !isComparingOriginal {
                                        GeometryReader { imgGeo in
                                            // Đường khớp 1 (Cổ)
                                            seamGuideLine(
                                                y: imgGeo.size.height * neckSeamY,
                                                width: imgGeo.size.width,
                                                label: "Khớp cổ",
                                                color: .yellow
                                            )
                                            // Đường khớp 2 (Thân dưới)
                                            if enableSecondSeam {
                                                seamGuideLine(
                                                    y: imgGeo.size.height * lowerSeamY,
                                                    width: imgGeo.size.width,
                                                    label: "Khớp thân dưới",
                                                    color: .cyan
                                                )
                                            }
                                        }
                                    }
                                }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .onLongPressGesture(minimumDuration: 0.15, pressing: { pressing in
                            isComparingOriginal = pressing
                        }, perform: {})
                    }

                    if let status = statusText {
                        Text(status)
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(.yellow)
                    }

                    // Thanh nút nhanh: Tự tìm cổ AI + Undo + Redo
                    HStack(spacing: 10) {
                        Button {
                            autoDetectNeckPosition()
                        } label: {
                            Label("Tự tìm cổ (AI)", systemImage: "faceid")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(Color.cyan.opacity(0.25))
                                .foregroundColor(.cyan)
                                .clipShape(Capsule())
                        }

                        Button {
                            if historyIndex >= 0 { historyIndex -= 1 }
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.caption.bold())
                                .padding(8)
                                .background(Color.white.opacity(historyIndex >= 0 ? 0.18 : 0.06))
                                .foregroundColor(historyIndex >= 0 ? .white : .white.opacity(0.35))
                                .clipShape(Circle())
                        }
                        .disabled(historyIndex < 0)

                        Button {
                            if historyIndex < history.count - 1 { historyIndex += 1 }
                        } label: {
                            Image(systemName: "arrow.uturn.forward")
                                .font(.caption.bold())
                                .padding(8)
                                .background(Color.white.opacity(historyIndex < history.count - 1 ? 0.18 : 0.06))
                                .foregroundColor(historyIndex < history.count - 1 ? .white : .white.opacity(0.35))
                                .clipShape(Circle())
                        }
                        .disabled(historyIndex >= history.count - 1)
                    }

                    // Bảng điều khiển chi tiết
                    ScrollView {
                        VStack(spacing: 10) {
                            Picker("Hướng khớp màu da", selection: $matchDirection) {
                                ForEach(MatchDirection.allCases) { d in
                                    Text(d.rawValue).tag(d)
                                }
                            }
                            .pickerStyle(.segmented)

                            sliderItem("Vị trí khớp cổ", "\(Int(neckSeamY * 100))%", $neckSeamY, 0.12...0.85, .yellow)

                            Toggle("Thêm khớp nối thứ 2 (phía dưới thân)", isOn: $enableSecondSeam)
                                .font(.caption.weight(.medium))
                                .foregroundColor(.white)
                                .tint(.cyan)

                            if enableSecondSeam {
                                sliderItem("Vị trí khớp thân dưới", "\(Int(lowerSeamY * 100))%", $lowerSeamY, 0.25...0.92, .cyan)
                            }

                            sliderItem("Cường độ khớp màu da", "\(Int(colorMatchStrength * 100))%", $colorMatchStrength, 0.1...1.0, .pink)
                            sliderItem("Độ rộng hòa mượt khớp", "\(Int(seamFeatherWidth * 100))%", $seamFeatherWidth, 0.02...0.20, .green)

                            HStack(spacing: 12) {
                                Button {
                                    runSeamlessFix()
                                } label: {
                                    HStack(spacing: 6) {
                                        if isProcessing {
                                            ProgressView().tint(.black)
                                        } else {
                                            Image(systemName: "wand.and.stars")
                                        }
                                        Text(isProcessing ? "Đang khớp màu & xóa vết..." : "Tự động làm liền lạc")
                                            .font(.subheadline.weight(.bold))
                                    }
                                    .foregroundColor(.black)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(Color.yellow)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                }
                                .disabled(isProcessing)

                                if historyIndex >= 0 {
                                    Button {
                                        onApply(currentImage)
                                        dismiss()
                                    } label: {
                                        Text("Áp dụng")
                                            .font(.subheadline.weight(.bold))
                                            .foregroundColor(.white)
                                            .padding(.horizontal, 18)
                                            .padding(.vertical, 11)
                                            .background(Color.green)
                                            .clipShape(RoundedRectangle(cornerRadius: 12))
                                    }
                                }
                            }
                        }
                        .padding(14)
                    }
                    .frame(height: 255)
                    .background(Color(white: 0.11))
                }
            }
            .navigationTitle("Làm liền lạc ảnh (AI Local)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                }
            }
            .onAppear {
                autoDetectNeckPosition()
            }
        }
        .preferredColorScheme(.dark)
        .navigationViewStyle(.stack)
    }

    private func seamGuideLine(y: CGFloat, width: CGFloat, label: String, color: Color) -> some View {
        ZStack(alignment: .leading) {
            Rectangle()
                .fill(color.opacity(0.85))
                .frame(width: width, height: 2)
            Text(label)
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(.black)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(color)
                .clipShape(Capsule())
                .padding(.leading, 6)
                .offset(y: -11)
        }
        .position(x: width * 0.5, y: y)
    }

    private func sliderItem(_ title: String, _ valText: String, _ binding: Binding<CGFloat>, _ range: ClosedRange<CGFloat>, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.caption).foregroundColor(.white.opacity(0.85))
                Spacer()
                Text(valText).font(.caption.bold()).foregroundColor(tint)
            }
            Slider(value: binding, in: range).tint(tint)
        }
    }

    private func autoDetectNeckPosition() {
        guard let cg = sourceImage.cgImage else { return }
        Task.detached(priority: .userInitiated) {
            let req = VNDetectFaceRectanglesRequest()
            let handler = VNImageRequestHandler(cgImage: cg, options: [:])
            if (try? handler.perform([req])) != nil, let face = req.results?.first {
                // Vision gốc tọa độ (0,0) ở dưới-trái -> đổi sang trên-trái: mép dưới cằm là (1 - face.boundingBox.minY)
                let chinY = 1.0 - face.boundingBox.minY
                let estimatedNeckY = min(0.82, max(0.15, chinY + face.boundingBox.height * 0.22))
                await MainActor.run {
                    self.neckSeamY = estimatedNeckY
                    self.statusText = "AI đã tự định vị vùng cổ (\(Int(estimatedNeckY * 100))%). Nhấn giữ ảnh để so sánh gốc."
                }
            }
        }
    }

    private func runSeamlessFix() {
        isProcessing = true
        let img = sourceImage
        var seams = [neckSeamY]
        if enableSecondSeam { seams.append(lowerSeamY) }
        seams.sort()

        let strength = colorMatchStrength
        let feather = seamFeatherWidth
        let dir = matchDirection

        Task.detached(priority: .userInitiated) {
            var working = img
            for seamY in seams {
                working = Self.fixSeamAndSkinTone(
                    image: working,
                    seamYNormalized: seamY,
                    strength: strength,
                    featherRatio: feather,
                    direction: dir
                )
            }
            await MainActor.run {
                if historyIndex < history.count - 1 {
                    history = Array(history.prefix(historyIndex + 1))
                }
                history.append(working)
                historyIndex = history.count - 1
                isProcessing = false
                statusText = "✓ Đã khớp màu da & làm mờ khớp nối! Nhấn giữ ảnh để so sánh."
            }
        }
    }

    /// Khớp màu da & xóa vết khớp cứng tại vị trí `seamYNormalized` (0...1 từ trên xuống),
    /// chỉ tác động lên phần thân người (bảo toàn 100% nền phía sau bằng Vision Person Mask)
    private static func fixSeamAndSkinTone(
        image: UIImage,
        seamYNormalized: CGFloat,
        strength: CGFloat,
        featherRatio: CGFloat,
        direction: MatchDirection
    ) -> UIImage {
        let normalized = normalizeOrientation(image)
        guard let cgSrc = normalized.cgImage else { return image }
        let w = cgSrc.width
        let h = cgSrc.height
        let extent = CGRect(x: 0, y: 0, width: w, height: h)

        let ciCtx = CIContext(options: [.useSoftwareRenderer: false])
        let srcCI = CIImage(cgImage: cgSrc)

        // 1. Lấy Person Mask bằng Vision AI để chỉ đo & chỉnh trên phần thân người
        let personMaskCI = ImageEnhancer.generatePersonMask(for: srcCI, context: ciCtx)

        // 2. Đo màu trung bình (R, G, B) của dải phía trên khớp & dải phía dưới khớp (chỉ trên pixel thuộc thân người)
        let seamPxY = Int(CGFloat(h) * seamYNormalized)
        let bandPx = max(12, Int(CGFloat(h) * 0.055))
        let upperRect = CGRect(x: 0, y: max(0, seamPxY - bandPx - 4), width: w, height: bandPx)
        let lowerRect = CGRect(x: 0, y: min(h - bandPx, seamPxY + 4), width: w, height: bandPx)

        let upperRGB = averageSkinRGB(in: cgSrc, maskCI: personMaskCI, ciCtx: ciCtx, rect: upperRect, fullHeight: h)
        let lowerRGB = averageSkinRGB(in: cgSrc, maskCI: personMaskCI, ciCtx: ciCtx, rect: lowerRect, fullHeight: h)

        // Tính hệ số cân bằng màu RGB mượt (giới hạn trong [0.72, 1.38] để tránh bệt/cháy màu)
        let targetUpper: (CGFloat, CGFloat, CGFloat)
        let targetLower: (CGFloat, CGFloat, CGFloat)
        switch direction {
        case .bodyToFace:
            targetUpper = upperRGB
            targetLower = upperRGB
        case .faceToBody:
            targetUpper = lowerRGB
            targetLower = lowerRGB
        case .averageBoth:
            let avg = ((upperRGB.0 + lowerRGB.0) * 0.5, (upperRGB.1 + lowerRGB.1) * 0.5, (upperRGB.2 + lowerRGB.2) * 0.5)
            targetUpper = avg
            targetLower = avg
        }

        let lowerGainR = clampGain(targetLower.0 / max(0.05, lowerRGB.0), strength: strength)
        let lowerGainG = clampGain(targetLower.1 / max(0.05, lowerRGB.1), strength: strength)
        let lowerGainB = clampGain(targetLower.2 / max(0.05, lowerRGB.2), strength: strength)

        let upperGainR = clampGain(targetUpper.0 / max(0.05, upperRGB.0), strength: strength)
        let upperGainG = clampGain(targetUpper.1 / max(0.05, upperRGB.1), strength: strength)
        let upperGainB = clampGain(targetUpper.2 / max(0.05, upperRGB.2), strength: strength)

        // Áp dụng cân bằng màu cho phần dưới & phần trên
        let adjustedLowerCI = applyColorGain(srcCI, r: lowerGainR, g: lowerGainG, b: lowerGainB)
        let adjustedUpperCI = applyColorGain(srcCI, r: upperGainR, g: upperGainG, b: upperGainB)

        // 3. Tạo mặt nạ chuyển tiếp dọc mềm qua đường khớp `seamYNormalized` (CI hệ trục y=0 ở dưới)
        let ciSeamY = CGFloat(h) * (1.0 - seamYNormalized)
        let halfFeather = max(10.0, CGFloat(h) * featherRatio * 0.5)

        let grad = CIFilter.linearGradient()
        grad.point0 = CGPoint(x: 0, y: ciSeamY - halfFeather) // phía dưới khớp -> màu trắng (dùng adjustedLower)
        grad.point1 = CGPoint(x: 0, y: ciSeamY + halfFeather) // phía trên khớp -> màu đen (dùng adjustedUpper)
        grad.color0 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)
        grad.color1 = CIColor(red: 0, green: 0, blue: 0, alpha: 1)
        let verticalMask = (grad.outputImage ?? CIImage(color: .white)).cropped(to: extent)

        let toneMatchedBody: CIImage
        let blendTone = CIFilter.blendWithMask()
        blendTone.inputImage = adjustedLowerCI
        blendTone.backgroundImage = adjustedUpperCI
        blendTone.maskImage = verticalMask
        toneMatchedBody = blendTone.outputImage?.cropped(to: extent) ?? srcCI

        // 4. Làm mềm xóa vết khớp cứng ngay tại dải đường khớp (Seam Band Smooth)
        let seamBlur = CIFilter.gaussianBlur()
        seamBlur.inputImage = toneMatchedBody.clampedToExtent()
        seamBlur.radius = Float(max(4.0, CGFloat(h) * featherRatio * 0.14))
        let blurredSeam = seamBlur.outputImage?.cropped(to: extent) ?? toneMatchedBody

        // Tạo dải mask hình chuông chỉ sáng đúng tại đường khớp cổ
        let seamBandMask = createSeamBandMask(width: w, height: h, seamYTopDown: seamYNormalized, bandHeightRatio: featherRatio)
        let seamBlended: CIImage
        if let sbMask = seamBandMask {
            let sb = CIFilter.blendWithMask()
            sb.inputImage = blurredSeam
            sb.backgroundImage = toneMatchedBody
            sb.maskImage = sbMask
            seamBlended = sb.outputImage?.cropped(to: extent) ?? toneMatchedBody
        } else {
            seamBlended = toneMatchedBody
        }

        // 5. Giới hạn toàn bộ hiệu chỉnh chỉ trên thân người (bảo toàn 100% nền gốc)
        let finalCI: CIImage
        if let pMask = personMaskCI {
            let finalBlend = CIFilter.blendWithMask()
            finalBlend.inputImage = seamBlended
            finalBlend.backgroundImage = srcCI
            finalBlend.maskImage = pMask
            finalCI = finalBlend.outputImage?.cropped(to: extent) ?? seamBlended
        } else {
            finalCI = seamBlended
        }

        if let outCG = ciCtx.createCGImage(finalCI, from: extent) {
            return UIImage(cgImage: outCG)
        }
        return image
    }

    private static func clampGain(_ raw: CGFloat, strength: CGFloat) -> CGFloat {
        let clamped = min(1.38, max(0.72, raw))
        return 1.0 + (clamped - 1.0) * strength
    }

    private static func applyColorGain(_ input: CIImage, r: CGFloat, g: CGFloat, b: CGFloat) -> CIImage {
        let m = CIFilter.colorMatrix()
        m.inputImage = input
        m.rVector = CIVector(x: r, y: 0, z: 0, w: 0)
        m.gVector = CIVector(x: 0, y: g, z: 0, w: 0)
        m.bVector = CIVector(x: 0, y: 0, z: b, w: 0)
        m.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        return m.outputImage?.cropped(to: input.extent) ?? input
    }

    private static func averageSkinRGB(
        in cgSrc: CGImage,
        maskCI: CIImage?,
        ciCtx: CIContext,
        rect: CGRect,
        fullHeight: Int
    ) -> (CGFloat, CGFloat, CGFloat) {
        let sw = 64
        let sh = 16
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var rgba = [UInt8](repeating: 0, count: sw * sh * 4)
        guard let ctx = CGContext(
            data: &rgba,
            width: sw,
            height: sh,
            bitsPerComponent: 8,
            bytesPerRow: sw * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let sub = cgSrc.cropping(to: rect) else {
            return (0.6, 0.5, 0.45)
        }
        ctx.draw(sub, in: CGRect(x: 0, y: 0, width: sw, height: sh))

        // Đọc mask tương ứng nếu có để chỉ tính pixel thuộc thân người
        var maskBytes = [UInt8](repeating: 255, count: sw * sh)
        if let mCI = maskCI {
            let ciRect = CGRect(x: rect.minX, y: CGFloat(fullHeight) - rect.maxY, width: rect.width, height: rect.height)
            if let mCG = ciCtx.createCGImage(mCI, from: ciRect),
               let mCtx = CGContext(
                data: &maskBytes,
                width: sw,
                height: sh,
                bitsPerComponent: 8,
                bytesPerRow: sw,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
               ) {
                mCtx.draw(mCG, in: CGRect(x: 0, y: 0, width: sw, height: sh))
            }
        }

        var sumR: CGFloat = 0, sumG: CGFloat = 0, sumB: CGFloat = 0, count: CGFloat = 0
        for i in 0..<(sw * sh) {
            if maskBytes[i] > 120 {
                let r = CGFloat(rgba[i * 4]) / 255.0
                let g = CGFloat(rgba[i * 4 + 1]) / 255.0
                let b = CGFloat(rgba[i * 4 + 2]) / 255.0
                // Ưu tiên pixel tông da (r > g > b nhẹ) nhưng vẫn fallback nếu không đủ
                let weight: CGFloat = (r > g * 0.95 && r > b * 1.02) ? 2.5 : 0.4
                sumR += r * weight
                sumG += g * weight
                sumB += b * weight
                count += weight
            }
        }
        guard count > 0.1 else { return (0.6, 0.5, 0.45) }
        return (sumR / count, sumG / count, sumB / count)
    }

    private static func createSeamBandMask(width: Int, height: Int, seamYTopDown: CGFloat, bandHeightRatio: CGFloat) -> CIImage? {
        let size = CGSize(width: 16, height: 256)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let img = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            cg.setFillColor(UIColor.black.cgColor)
            cg.fill(CGRect(origin: .zero, size: size))
            let centerY = size.height * seamYTopDown
            let halfH = max(4, size.height * bandHeightRatio * 0.55)
            let colors = [UIColor.black.cgColor, UIColor(white: 0.72, alpha: 1).cgColor, UIColor.black.cgColor] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 0.5, 1.0]) {
                cg.drawLinearGradient(
                    grad,
                    start: CGPoint(x: 0, y: centerY - halfH),
                    end: CGPoint(x: 0, y: centerY + halfH),
                    options: []
                )
            }
        }
        guard let ci = CIImage(image: img) else { return nil }
        let sx = CGFloat(width) / max(1, ci.extent.width)
        let sy = CGFloat(height) / max(1, ci.extent.height)
        return ci.transformed(by: CGAffineTransform(scaleX: sx, y: sy)).cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
    }

    private static func normalizeOrientation(_ image: UIImage) -> UIImage {
        if image.imageOrientation == .up { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }
}
