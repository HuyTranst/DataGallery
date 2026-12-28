import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

/// Bung rộng ảnh thông minh (AI Local Content-Aware Outpaint — KHÔNG lật gương xấu, 100% chạy trên máy)
/// - Tự tách chủ thể người bằng Vision AI để không bao giờ kéo nhòe đầu/tóc/chân
/// - Tổng hợp nền trời / tường / sàn liền mạch theo chiều sâu + kết cấu hữu cơ ngẫu nhiên theo seed
/// - Hỗ trợ đầy đủ Undo / Redo và tạo lại biến thể mới nếu chưa ưng
struct ImageOutpaintView: View {
    @Environment(\.dismiss) private var dismiss

    let sourceImage: UIImage
    var onApply: (UIImage) -> Void

    enum ExpandDirection: String, CaseIterable, Identifiable {
        case top = "Bung rộng phía trên"
        case bottom = "Bung rộng phía dưới"
        var id: String { rawValue }
    }

    @State private var direction: ExpandDirection = .top
    @State private var expandRatio: CGFloat = 0.25 // 10% ... 60%
    @State private var textureDetail: CGFloat = 0.55
    @State private var variationSeed: Int = 1

    // Lịch sử Undo / Redo
    @State private var history: [UIImage] = []
    @State private var historyIndex: Int = -1
    @State private var isGenerating: Bool = false

    private var currentDisplayImage: UIImage {
        if historyIndex >= 0 && historyIndex < history.count {
            return history[historyIndex]
        }
        return sourceImage
    }

    private var canUndo: Bool { historyIndex >= 0 }
    private var canRedo: Bool { historyIndex < history.count - 1 }

    var body: some View {
        NavigationView {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 10) {
                    // Khung xem trước ảnh
                    GeometryReader { geo in
                        ZStack {
                            Image(uiImage: currentDisplayImage)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: geo.size.width - 20, maxHeight: geo.size.height - 20)
                                .overlay(alignment: direction == .top ? .top : .bottom) {
                                    if historyIndex < 0 {
                                        VStack(spacing: 4) {
                                            Image(systemName: direction == .top ? "arrow.up.to.line" : "arrow.down.to.line")
                                                .font(.caption.bold())
                                            Text("Vùng AI Local tạo thêm +\(Int(expandRatio * 100))%")
                                                .font(.caption2.weight(.semibold))
                                        }
                                        .foregroundColor(.yellow)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: max(38, min(110, (geo.size.height - 20) * expandRatio * 0.45)))
                                        .background(Color.yellow.opacity(0.18))
                                        .overlay(
                                            Rectangle()
                                                .stroke(style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                                                .foregroundColor(.yellow)
                                        )
                                    }
                                }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }

                    // Thanh Undo / Redo / Tạo phương án khác
                    HStack(spacing: 12) {
                        Button {
                            if historyIndex >= 0 {
                                historyIndex -= 1
                            }
                        } label: {
                            Label("Hoàn tác", systemImage: "arrow.uturn.backward")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color.white.opacity(canUndo ? 0.18 : 0.07))
                                .foregroundColor(canUndo ? .white : .white.opacity(0.35))
                                .clipShape(Capsule())
                        }
                        .disabled(!canUndo)

                        Button {
                            if historyIndex < history.count - 1 {
                                historyIndex += 1
                            }
                        } label: {
                            Label("Làm lại (Redo)", systemImage: "arrow.uturn.forward")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color.white.opacity(canRedo ? 0.18 : 0.07))
                                .foregroundColor(canRedo ? .white : .white.opacity(0.35))
                                .clipShape(Capsule())
                        }
                        .disabled(!canRedo)

                        if historyIndex >= 0 {
                            Button {
                                variationSeed += 1
                                runContentAwareOutpaint()
                            } label: {
                                Label("Tạo mẫu khác", systemImage: "arrow.clockwise")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(Color.cyan.opacity(0.25))
                                    .foregroundColor(.cyan)
                                    .clipShape(Capsule())
                            }
                            .disabled(isGenerating)
                        }
                    }

                    // Bảng điều khiển phía dưới
                    VStack(spacing: 12) {
                        Picker("Hướng bung rộng", selection: $direction) {
                            ForEach(ExpandDirection.allCases) { dir in
                                Text(dir.rawValue).tag(dir)
                            }
                        }
                        .pickerStyle(.segmented)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Mức độ bung rộng")
                                    .font(.caption.weight(.medium))
                                    .foregroundColor(.white.opacity(0.85))
                                Spacer()
                                Text("+\(Int(expandRatio * 100))%")
                                    .font(.caption.bold())
                                    .foregroundColor(.yellow)
                            }
                            Slider(value: $expandRatio, in: 0.10...0.60, step: 0.02)
                                .tint(.yellow)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Độ chi tiết kết cấu nền (AI Texture)")
                                    .font(.caption.weight(.medium))
                                    .foregroundColor(.white.opacity(0.85))
                                Spacer()
                                Text("\(Int(textureDetail * 100))%")
                                    .font(.caption.bold())
                                    .foregroundColor(.cyan)
                            }
                            Slider(value: $textureDetail, in: 0.15...1.0, step: 0.05)
                                .tint(.cyan)
                        }

                        HStack(spacing: 12) {
                            Button {
                                variationSeed += 1
                                runContentAwareOutpaint()
                            } label: {
                                HStack(spacing: 6) {
                                    if isGenerating {
                                        ProgressView().tint(.black)
                                    } else {
                                        Image(systemName: "wand.and.stars")
                                    }
                                    Text(isGenerating ? "AI Local đang tổng hợp..." : "Bung rộng (AI Local)")
                                        .font(.subheadline.weight(.bold))
                                }
                                .foregroundColor(.black)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(Color.yellow)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                            .disabled(isGenerating)

                            if historyIndex >= 0 {
                                Button {
                                    onApply(currentDisplayImage)
                                    dismiss()
                                } label: {
                                    Text("Áp dụng")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 20)
                                        .padding(.vertical, 11)
                                        .background(Color.green)
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                }
                            }
                        }

                        Text("AI Local tự tách người khỏi nền bằng Vision AI, nội suy nền liền mạch không lật gương và đồng bộ ánh sáng/hạt ảnh hoàn toàn trên máy.")
                            .font(.caption2)
                            .foregroundColor(.white.opacity(0.55))
                            .multilineTextAlignment(.center)
                    }
                    .padding(16)
                    .background(Color(white: 0.11))
                }
            }
            .navigationTitle("Bung rộng ảnh (AI Local)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .navigationViewStyle(.stack)
    }

    private func runContentAwareOutpaint() {
        isGenerating = true
        let baseImg = sourceImage
        let expandTop = (direction == .top)
        let ratio = expandRatio
        let detail = textureDetail
        let seed = variationSeed

        Task.detached(priority: .userInitiated) {
            let output = Self.synthesizeContentAwareOutpaint(
                image: baseImg,
                expandTop: expandTop,
                expandRatio: ratio,
                textureDetail: detail,
                seed: seed
            )
            await MainActor.run {
                if historyIndex < history.count - 1 {
                    history = Array(history.prefix(historyIndex + 1))
                }
                history.append(output)
                historyIndex = history.count - 1
                isGenerating = false
            }
        }
    }

    /// Thuật toán Content-Aware Outpaint cục bộ (KHÔNG lật gương!):
    /// 1. Chạy Apple Vision `VNGeneratePersonSegmentationRequest` để nhận diện pixel thuộc thân người sát mép
    /// 2. Trích hồ sơ màu nền sạch (Clean Background Edge Profile) theo từng cột ngang, tự động lấp vùng có đầu/tóc/chân bằng nền 2 bên
    /// 3. Nội suy mở rộng nền có chuyển sắc không gian (atmospheric depth) + tổng hợp kết cấu hữu cơ (fractal texture patches theo seed) + hạt ảnh tự nhiên
    private static func synthesizeContentAwareOutpaint(
        image: UIImage,
        expandTop: Bool,
        expandRatio: CGFloat,
        textureDetail: CGFloat,
        seed: Int
    ) -> UIImage {
        let normalized = normalizeOrientation(image)
        guard let cgSrc = normalized.cgImage else { return image }

        let w = cgSrc.width
        let h = cgSrc.height
        let addH = max(24, Int((CGFloat(h) * expandRatio).rounded()))
        let newH = h + addH

        // Đọc pixel RGBA của dải mép (24 hàng sát biên) để phân tích nền sạch
        let bandH = min(24, h)
        let bandStartY = expandTop ? 0 : (h - bandH)
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        guard let bandCtx = CGContext(
            data: nil,
            width: w,
            height: bandH,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }

        if let subCG = cgSrc.cropping(to: CGRect(x: 0, y: bandStartY, width: w, height: bandH)) {
            bandCtx.draw(subCG, in: CGRect(x: 0, y: 0, width: w, height: bandH))
        }
        guard let bandData = bandCtx.data else { return image }
        let bandPtr = bandData.assumingMemoryBound(to: UInt8.self)
        let bandBPR = bandCtx.bytesPerRow

        // Chạy Vision Person Segmentation để biết cột nào ở mép đang chạm người -> loại bỏ khỏi mẫu nền!
        var personMaskRow = [Bool](repeating: false, count: w)
        if let personMaskCG = computePersonMaskCGImage(from: cgSrc, width: w, height: h) {
            if let mCtx = CGContext(
                data: nil,
                width: w,
                height: bandH,
                bitsPerComponent: 8,
                bytesPerRow: w,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ), let subMask = personMaskCG.cropping(to: CGRect(x: 0, y: bandStartY, width: w, height: bandH)) {
                mCtx.draw(subMask, in: CGRect(x: 0, y: 0, width: w, height: bandH))
                if let mData = mCtx.data {
                    let mPtr = mData.assumingMemoryBound(to: UInt8.self)
                    let mBPR = mCtx.bytesPerRow
                    let checkRow = expandTop ? 0 : (bandH - 1)
                    for x in 0..<w {
                        if mPtr[checkRow * mBPR + x] > 100 {
                            personMaskRow[x] = true
                        }
                    }
                }
            }
        }

        // Tính màu nền sạch cho từng cột x (và độ dốc ánh sáng dọc dyR/dyG/dyB của nền)
        var colR = [Float](repeating: 0, count: w)
        var colG = [Float](repeating: 0, count: w)
        var colB = [Float](repeating: 0, count: w)
        var gradR = [Float](repeating: 0, count: w)
        var gradG = [Float](repeating: 0, count: w)
        var gradB = [Float](repeating: 0, count: w)

        let edgeRow = expandTop ? 0 : (bandH - 1)
        let innerRow = expandTop ? (bandH - 1) : 0

        for x in 0..<w {
            let eIdx = edgeRow * bandBPR + x * 4
            let iIdx = innerRow * bandBPR + x * 4
            colR[x] = Float(bandPtr[eIdx])
            colG[x] = Float(bandPtr[eIdx + 1])
            colB[x] = Float(bandPtr[eIdx + 2])
            // Hướng biến thiên ánh sáng từ trong ra ngoài biên (nhẹ, giữ tự nhiên)
            gradR[x] = (colR[x] - Float(bandPtr[iIdx])) * 0.35
            gradG[x] = (colG[x] - Float(bandPtr[iIdx + 1])) * 0.35
            gradB[x] = (colB[x] - Float(bandPtr[iIdx + 2])) * 0.35
        }

        // Lấp các cột dính người bằng nội suy tuyến tính mượt từ nền trái & phải
        var x = 0
        while x < w {
            if personMaskRow[x] {
                let start = x
                while x < w && personMaskRow[x] { x += 1 }
                let end = x
                let leftX = max(0, start - 1)
                let rightX = min(w - 1, end)
                for k in start..<end {
                    let frac = Float(k - start + 1) / Float(max(1, end - start + 1))
                    colR[k] = colR[leftX] * (1 - frac) + colR[rightX] * frac
                    colG[k] = colG[leftX] * (1 - frac) + colG[rightX] * frac
                    colB[k] = colB[leftX] * (1 - frac) + colB[rightX] * frac
                    gradR[k] = gradR[leftX] * (1 - frac) + gradR[rightX] * frac
                    gradG[k] = gradG[leftX] * (1 - frac) + gradG[rightX] * frac
                    gradB[k] = gradB[leftX] * (1 - frac) + gradB[rightX] * frac
                }
            } else {
                x += 1
            }
        }

        // Tạo buffer ảnh mở rộng (w x addH) bằng nội suy không gian + kết cấu hữu cơ đa tần (KHÔNG lật gương)
        guard let extCtx = CGContext(
            data: nil,
            width: w,
            height: addH,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let extData = extCtx.data else {
            return image
        }
        let extPtr = extData.assumingMemoryBound(to: UInt8.self)
        let extBPR = extCtx.bytesPerRow
        let seedF = Float(seed) * 19.37
        let detailAmt = Float(textureDetail)

        for row in 0..<addH {
            // distFrac = 0 ngay tại đường nối với ảnh gốc, tăng dần tới 1 ở mép ngoài cùng
            let distFrac = expandTop
                ? Float(addH - 1 - row) / Float(max(1, addH - 1))
                : Float(row) / Float(max(1, addH - 1))

            // Làm mịn ngang tăng dần khi càng xa mép (giống độ sâu trường ảnh tự nhiên)
            let smoothRadius = Int(distFrac * 18.0)

            for col in 0..<w {
                let cL = max(0, col - smoothRadius)
                let cR = min(w - 1, col + smoothRadius)
                let baseR = (colR[col] * 0.5 + colR[cL] * 0.25 + colR[cR] * 0.25)
                let baseG = (colG[col] * 0.5 + colG[cL] * 0.25 + colG[cR] * 0.25)
                let baseB = (colB[col] * 0.5 + colB[cL] * 0.25 + colB[cR] * 0.25)

                // Kết cấu mây/tường hữu cơ nhẹ đa tần (2 octave sin/cos theo seed) + hạt ảnh tự nhiên
                let nx = Float(col) / Float(max(1, w))
                let ny = distFrac
                let wave1 = sin(nx * 9.5 + seedF + ny * 3.2) * cos(ny * 6.4 - seedF * 0.7)
                let wave2 = sin(nx * 23.0 - seedF * 1.3 + ny * 11.0) * 0.5
                let organic = (wave1 + wave2) * 10.5 * detailAmt * pow(distFrac, 0.75)

                let grainSeed = sin(Float(col) * 12.9898 + Float(row) * 78.233 + seedF) * 43758.5453
                let grain = (grainSeed - floor(grainSeed) - 0.5) * 7.5 * detailAmt

                let r = min(255, max(0, baseR + gradR[col] * distFrac + organic + grain))
                let g = min(255, max(0, baseG + gradG[col] * distFrac + organic + grain))
                let b = min(255, max(0, baseB + gradB[col] * distFrac + organic + grain))

                let idx = row * extBPR + col * 4
                extPtr[idx] = UInt8(r)
                extPtr[idx + 1] = UInt8(g)
                extPtr[idx + 2] = UInt8(b)
                extPtr[idx + 3] = 255
            }
        }

        guard let extCG = extCtx.makeImage() else {
            return image
        }

        // Ghép ảnh gốc + vùng mở rộng thành ảnh hoàn chỉnh (dùng UIImage.draw trong UIGraphicsImageRenderer để đúng hệ tọa độ UIKit)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        let extUI = UIImage(cgImage: extCG)
        let srcUI = UIImage(cgImage: cgSrc)

        return UIGraphicsImageRenderer(size: CGSize(width: w, height: newH), format: format).image { _ in
            let extY = expandTop ? 0 : h
            extUI.draw(in: CGRect(x: 0, y: extY, width: w, height: addH))

            let origY = expandTop ? addH : 0
            srcUI.draw(in: CGRect(x: 0, y: origY, width: w, height: h))
        }
    }

    private static func computePersonMaskCGImage(from cgImage: CGImage, width: Int, height: Int) -> CGImage? {
        let req = VNGeneratePersonSegmentationRequest()
        req.qualityLevel = .balanced
        req.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([req])
            guard let pb = req.results?.first?.pixelBuffer else { return nil }
            let ci = CIImage(cvPixelBuffer: pb)
            let sx = CGFloat(width) / max(1, ci.extent.width)
            let sy = CGFloat(height) / max(1, ci.extent.height)
            let scaled = ci.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            let ctx = CIContext(options: [.useSoftwareRenderer: false])
            return ctx.createCGImage(scaled, from: CGRect(x: 0, y: 0, width: width, height: height))
        } catch {
            return nil
        }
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
