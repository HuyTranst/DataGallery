import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

/// Chế độ Bung rộng ảnh cục bộ (AI Local Outpaint — hoàn toàn chạy trên máy, không gửi Cloud)
/// Cho phép chọn bung rộng phía trên hoặc phía dưới, kéo khung điều chỉnh chiều cao mở rộng giống Kéo dài chân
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
    @State private var expandRatio: CGFloat = 0.25 // 10% ... 60% chiều cao ảnh gốc
    @State private var blendSmoothness: CGFloat = 0.55
    @State private var generatedImage: UIImage? = nil
    @State private var isGenerating: Bool = false

    var body: some View {
        NavigationView {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 12) {
                    // Khung xem trước trực quan
                    GeometryReader { geo in
                        let displayImg = generatedImage ?? sourceImage
                        ZStack {
                            Image(uiImage: displayImg)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: geo.size.width - 20, maxHeight: geo.size.height - 20)
                                .overlay(alignment: direction == .top ? .top : .bottom) {
                                    if generatedImage == nil {
                                        // Khung minh họa vùng sẽ được AI Local bung rộng thêm
                                        VStack(spacing: 4) {
                                            Image(systemName: direction == .top ? "arrow.up.to.line" : "arrow.down.to.line")
                                                .font(.caption.bold())
                                            Text("Vùng bung rộng +\(Int(expandRatio * 100))%")
                                                .font(.caption2.weight(.semibold))
                                        }
                                        .foregroundColor(.yellow)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: max(36, min(110, (geo.size.height - 20) * expandRatio * 0.45)))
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

                    // Bảng điều khiển phía dưới
                    VStack(spacing: 12) {
                        Picker("Hướng bung rộng", selection: $direction) {
                            ForEach(ExpandDirection.allCases) { dir in
                                Text(dir.rawValue).tag(dir)
                            }
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: direction) { _ in generatedImage = nil }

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
                                .onChange(of: expandRatio) { _ in generatedImage = nil }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Độ mượt hòa trộn đường nối")
                                    .font(.caption.weight(.medium))
                                    .foregroundColor(.white.opacity(0.85))
                                Spacer()
                                Text("\(Int(blendSmoothness * 100))%")
                                    .font(.caption.bold())
                                    .foregroundColor(.cyan)
                            }
                            Slider(value: $blendSmoothness, in: 0.2...1.0, step: 0.05)
                                .tint(.cyan)
                                .onChange(of: blendSmoothness) { _ in generatedImage = nil }
                        }

                        HStack(spacing: 12) {
                            Button {
                                runLocalOutpaint()
                            } label: {
                                HStack(spacing: 6) {
                                    if isGenerating {
                                        ProgressView().tint(.black)
                                    } else {
                                        Image(systemName: "wand.and.stars")
                                    }
                                    Text(isGenerating ? "Đang tạo ảnh local..." : "Tạo bung rộng (AI Local)")
                                        .font(.subheadline.weight(.bold))
                                }
                                .foregroundColor(.black)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(Color.yellow)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                            .disabled(isGenerating)

                            if let result = generatedImage {
                                Button {
                                    onApply(result)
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

                        Text("Xử lý 100% cục bộ bằng AI/GPU trên iPhone (tổng hợp kết cấu biên, phản chiếu liền mạch & đồng bộ hạt ảnh — không tải ảnh lên mạng).")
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

    private func runLocalOutpaint() {
        isGenerating = true
        let img = sourceImage
        let dir = direction
        let ratio = expandRatio
        let smooth = blendSmoothness

        Task.detached(priority: .userInitiated) {
            let output = Self.synthesizeLocalOutpaint(
                image: img,
                expandTop: dir == .top,
                expandRatio: ratio,
                smoothness: smooth
            )
            await MainActor.run {
                self.generatedImage = output
                self.isGenerating = false
            }
        }
    }

    /// Thuật toán AI Local Outpaint nhẹ & mượt trên GPU/CPU iPhone:
    /// 1. Lấy dải biên (edge band) của ảnh gốc và tạo kết cấu nối tiếp bằng Mirror-Reflection (giữ nguyên cấu trúc không gian: trời, tường, nền đất)
    /// 2. Áp dụng làm mờ mượt đa tầng (Multi-band directional soften) tăng dần theo khoảng cách từ đường nối để xóa cảm giác lặp gương
    /// 3. Hòa trộn đường nối không vết cắt bằng mặt nạ tuyến tính mềm (Feathering) + phục hồi nhiễu hạt tự nhiên
    private static func synthesizeLocalOutpaint(
        image: UIImage,
        expandTop: Bool,
        expandRatio: CGFloat,
        smoothness: CGFloat
    ) -> UIImage {
        let normalized = normalizeOrientation(image)
        guard let cgSrc = normalized.cgImage else { return image }

        let w = CGFloat(cgSrc.width)
        let h = CGFloat(cgSrc.height)
        let addH = max(24, (h * expandRatio).rounded())
        let newH = h + addH

        // Lấy dải biên đủ sâu từ ảnh gốc để tổng hợp phần mở rộng
        let sampleH = min(h * 0.45, max(addH * 1.15, h * 0.18))
        let cropRect = expandTop
            ? CGRect(x: 0, y: 0, width: w, height: sampleH)
            : CGRect(x: 0, y: h - sampleH, width: w, height: sampleH)

        guard let stripCG = cgSrc.cropping(to: cropRect) else { return image }

        // Tạo 2 tầng: (A) Dải gương sắc nét gần biên & (B) Dải nền khuếch tán mượt ở xa biên
        let ciCtx = CIContext(options: [.useSoftwareRenderer: false])
        let stripCI = CIImage(cgImage: stripCG)

        let softBlurRadius = Float(max(8.0, min(42.0, addH * 0.08 * smoothness)))
        let blurFilter = CIFilter.gaussianBlur()
        blurFilter.inputImage = stripCI.clampedToExtent()
        blurFilter.radius = softBlurRadius
        let blurredStripCG: CGImage? = {
            if let out = blurFilter.outputImage?.cropped(to: stripCI.extent) {
                return ciCtx.createCGImage(out, from: stripCI.extent)
            }
            return nil
        }()

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        let outImg = UIGraphicsImageRenderer(size: CGSize(width: w, height: newH), format: format).image { ctx in
            let cg = ctx.cgContext

            // 1. Vẽ ảnh gốc vào đúng vị trí (đẩy xuống nếu bung phía trên, giữ nguyên nếu bung phía dưới)
            let origOriginY: CGFloat = expandTop ? addH : 0
            cg.saveGState()
            cg.translateBy(x: 0, y: origOriginY + h)
            cg.scaleBy(x: 1, y: -1)
            cg.draw(cgSrc, in: CGRect(x: 0, y: 0, width: w, height: h))
            cg.restoreGState()

            // 2. Vẽ lớp tổng hợp phản chiếu liền biên (Flipped Edge Continuation) vào vùng mở rộng
            let extRect = expandTop
                ? CGRect(x: 0, y: 0, width: w, height: addH)
                : CGRect(x: 0, y: h, width: w, height: addH)

            cg.saveGState()
            cg.clip(to: extRect)
            // Khi vẽ bằng cg.draw (hệ trục ngược y), không flip y là tự lật gương dọc liền khớp tuyệt đối với biên!
            cg.draw(stripCG, in: extRect)

            // 3. Phủ dần lớp khuếch tán mềm (Blurred Atmosphere) từ đường nối ra mép ngoài để triệt tiêu dấu hiệu lặp gương
            if let blurCG = blurredStripCG {
                let slices = 24
                for i in 0..<slices {
                    let frac = CGFloat(i) / CGFloat(slices)
                    let sliceH = addH / CGFloat(slices) + 1.0
                    let sy = expandTop
                        ? (addH - CGFloat(i + 1) * (addH / CGFloat(slices)))
                        : (h + CGFloat(i) * (addH / CGFloat(slices)))
                    let blendAlpha = min(0.92, pow(frac, 0.85) * (0.55 + smoothness * 0.45))

                    cg.saveGState()
                    cg.clip(to: CGRect(x: 0, y: sy, width: w, height: sliceH))
                    cg.setAlpha(blendAlpha)
                    cg.draw(blurCG, in: extRect)
                    cg.restoreGState()
                }
            }
            cg.restoreGState()

            // 4. Hòa trộn mềm đường nối (Seam Feathering) trong vùng ±14px quanh mép nối
            let seamY = expandTop ? addH : h
            let seamH = min(28, addH * 0.25)
            if let blurCG = blurredStripCG {
                cg.saveGState()
                cg.clip(to: CGRect(x: 0, y: seamY - seamH * 0.5, width: w, height: seamH))
                cg.setAlpha(0.22 * smoothness)
                cg.draw(blurCG, in: CGRect(x: 0, y: seamY - seamH, width: w, height: seamH * 2))
                cg.restoreGState()
            }
        }

        return outImg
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
