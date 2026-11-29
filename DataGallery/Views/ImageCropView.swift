import SwiftUI

enum CropAspectPreset: String, CaseIterable, Identifiable {
    case free = "Tự do"
    case phoneScreen = "Màn hình ĐT"
    case square = "1:1"
    case ratio4x3 = "4:3"
    case ratio16x9 = "16:9"

    var id: String { rawValue }

    /// Trả về tỷ lệ width / height mong muốn (nil nếu tự do)
    func aspectRatio(isLandscape: Bool) -> CGFloat? {
        let base: CGFloat?
        switch self {
        case .free:
            base = nil
        case .phoneScreen:
            let screen = UIScreen.main.bounds.size
            let minSide = min(screen.width, screen.height)
            let maxSide = max(screen.width, screen.height)
            base = minSide / max(1, maxSide)
        case .square:
            base = 1.0
        case .ratio4x3:
            base = 3.0 / 4.0
        case .ratio16x9:
            base = 9.0 / 16.0
        }

        guard let base else { return nil }
        if base == 1.0 { return 1.0 }
        return isLandscape ? (1.0 / base) : base
    }
}

/// Màn hình cắt (Crop) ảnh bằng tay hoặc theo tỷ lệ màn hình điện thoại
struct ImageCropView: View {
    @Environment(\.dismiss) private var dismiss

    let image: UIImage
    let initialNormalizedRect: CGRect?
    var onApplyCrop: (CGRect?) -> Void

    @State private var selectedPreset: CropAspectPreset = .free
    @State private var isLandscapeRatio: Bool = false

    /// Vùng crop chuẩn hóa 0...1 trên ảnh
    @State private var normRect: CGRect = CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
    @State private var dragStartRect: CGRect?

    private let minNormSize: CGFloat = 0.12

    var body: some View {
        NavigationView {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 0) {
                    GeometryReader { geo in
                        let imgRect = aspectFitRect(imageSize: image.size, containerSize: geo.size)
                        let cropFrame = CGRect(
                            x: imgRect.minX + normRect.minX * imgRect.width,
                            y: imgRect.minY + normRect.minY * imgRect.height,
                            width: normRect.width * imgRect.width,
                            height: normRect.height * imgRect.height
                        )

                        ZStack {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFit()
                                .frame(width: geo.size.width, height: geo.size.height)

                            // Lớp phủ tối bên ngoài vùng crop
                            CropDimmingOverlay(holeRect: cropFrame)
                                .fill(Color.black.opacity(0.62), style: FillStyle(eoFill: true))
                                .allowsHitTesting(false)

                            // Khung lưới crop + kéo di chuyển vùng crop
                            CropGridFrameView(frame: cropFrame)
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onChanged { value in
                                            if dragStartRect == nil { dragStartRect = normRect }
                                            guard let start = dragStartRect, imgRect.width > 0, imgRect.height > 0 else { return }
                                            let dx = value.translation.width / imgRect.width
                                            let dy = value.translation.height / imgRect.height
                                            let newX = min(max(start.minX + dx, 0), 1.0 - start.width)
                                            let newY = min(max(start.minY + dy, 0), 1.0 - start.height)
                                            normRect = CGRect(x: newX, y: newY, width: start.width, height: start.height)
                                        }
                                        .onEnded { _ in
                                            dragStartRect = nil
                                        }
                                )

                            // 4 góc kéo thay đổi kích thước vùng crop
                            cornerHandle(at: CGPoint(x: cropFrame.minX, y: cropFrame.minY), corner: .topLeft, imgRect: imgRect)
                            cornerHandle(at: CGPoint(x: cropFrame.maxX, y: cropFrame.minY), corner: .topRight, imgRect: imgRect)
                            cornerHandle(at: CGPoint(x: cropFrame.minX, y: cropFrame.maxY), corner: .bottomLeft, imgRect: imgRect)
                            cornerHandle(at: CGPoint(x: cropFrame.maxX, y: cropFrame.maxY), corner: .bottomRight, imgRect: imgRect)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(16)

                    // Thanh chọn tỷ lệ Crop
                    VStack(spacing: 10) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(CropAspectPreset.allCases) { preset in
                                    Button {
                                        selectedPreset = preset
                                        applyPresetAspectRatio()
                                    } label: {
                                        Text(preset.rawValue)
                                            .font(.caption.weight(.semibold))
                                            .foregroundColor(selectedPreset == preset ? .black : .white)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 7)
                                            .background(selectedPreset == preset ? Color.yellow : Color.white.opacity(0.16))
                                            .clipShape(Capsule())
                                    }
                                }

                                if selectedPreset != .free && selectedPreset != .square {
                                    Button {
                                        isLandscapeRatio.toggle()
                                        applyPresetAspectRatio()
                                    } label: {
                                        Label(isLandscapeRatio ? "Ngang" : "Dọc", systemImage: "rotate.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundColor(.white)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 7)
                                            .background(Color.blue.opacity(0.75))
                                            .clipShape(Capsule())
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                    .padding(.vertical, 12)
                    .background(Color(white: 0.1))
                }
            }
            .navigationTitle("Cắt ảnh (Crop)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Hủy") { dismiss() }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button("Bỏ cắt") {
                        onApplyCrop(nil)
                        dismiss()
                    }
                    Button {
                        onApplyCrop(normRect)
                        dismiss()
                    } label: {
                        Text("Áp dụng")
                            .fontWeight(.semibold)
                    }
                }
            }
            .preferredColorScheme(.dark)
            .onAppear {
                if let initial = initialNormalizedRect {
                    normRect = initial
                } else {
                    normRect = CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
                }
            }
        }
    }

    private enum Corner {
        case topLeft, topRight, bottomLeft, bottomRight
    }

    private func cornerHandle(at point: CGPoint, corner: Corner, imgRect: CGRect) -> some View {
        Circle()
            .fill(Color.yellow)
            .frame(width: 24, height: 24)
            .overlay(Circle().stroke(Color.black, lineWidth: 2))
            .position(point)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragStartRect == nil { dragStartRect = normRect }
                        guard let start = dragStartRect, imgRect.width > 0, imgRect.height > 0 else { return }

                        let dx = value.translation.width / imgRect.width
                        let dy = value.translation.height / imgRect.height
                        let imageAspect = image.size.width / max(1, image.size.height)
                        let lockedRatio = selectedPreset.aspectRatio(isLandscape: isLandscapeRatio)

                        var minX = start.minX
                        var minY = start.minY
                        var maxX = start.maxX
                        var maxY = start.maxY

                        switch corner {
                        case .topLeft:
                            minX = min(max(0, start.minX + dx), start.maxX - minNormSize)
                            minY = min(max(0, start.minY + dy), start.maxY - minNormSize)
                        case .topRight:
                            maxX = max(min(1, start.maxX + dx), start.minX + minNormSize)
                            minY = min(max(0, start.minY + dy), start.maxY - minNormSize)
                        case .bottomLeft:
                            minX = min(max(0, start.minX + dx), start.maxX - minNormSize)
                            maxY = max(min(1, start.maxY + dy), start.minY + minNormSize)
                        case .bottomRight:
                            maxX = max(min(1, start.maxX + dx), start.minX + minNormSize)
                            maxY = max(min(1, start.maxY + dy), start.minY + minNormSize)
                        }

                        var newW = maxX - minX
                        var newH = maxY - minY

                        if let targetAspect = lockedRatio {
                            // (newW * imgW) / (newH * imgH) = targetAspect => newH = newW * (imageAspect / targetAspect)
                            let normRatio = imageAspect / targetAspect
                            newH = newW * normRatio

                            switch corner {
                            case .topLeft:
                                minY = maxY - newH
                                if minY < 0 {
                                    minY = 0
                                    newH = maxY
                                    newW = newH / normRatio
                                    minX = maxX - newW
                                }
                            case .topRight:
                                minY = maxY - newH
                                if minY < 0 {
                                    minY = 0
                                    newH = maxY
                                    newW = newH / normRatio
                                    maxX = minX + newW
                                }
                            case .bottomLeft:
                                maxY = minY + newH
                                if maxY > 1 {
                                    maxY = 1
                                    newH = 1 - minY
                                    newW = newH / normRatio
                                    minX = maxX - newW
                                }
                            case .bottomRight:
                                maxY = minY + newH
                                if maxY > 1 {
                                    maxY = 1
                                    newH = 1 - minY
                                    newW = newH / normRatio
                                    maxX = minX + newW
                                }
                            }
                        }

                        if newW >= minNormSize && newH >= minNormSize {
                            normRect = CGRect(x: minX, y: minY, width: newW, height: newH)
                        }
                    }
                    .onEnded { _ in
                        dragStartRect = nil
                    }
            )
    }

    private func applyPresetAspectRatio() {
        guard let targetAspect = selectedPreset.aspectRatio(isLandscape: isLandscapeRatio) else { return }
        let imageAspect = image.size.width / max(1, image.size.height)
        let normRatio = imageAspect / targetAspect

        var w: CGFloat = 0.85
        var h: CGFloat = w * normRatio
        if h > 0.9 {
            h = 0.9
            w = h / normRatio
        }
        let x = max(0, (1.0 - w) / 2.0)
        let y = max(0, (1.0 - h) / 2.0)
        normRect = CGRect(x: x, y: y, width: min(1, w), height: min(1, h))
    }

    private func aspectFitRect(imageSize: CGSize, containerSize: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0,
              containerSize.width > 0, containerSize.height > 0 else {
            return CGRect(origin: .zero, size: containerSize)
        }
        let scale = min(containerSize.width / imageSize.width, containerSize.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        let x = (containerSize.width - w) / 2.0
        let y = (containerSize.height - h) / 2.0
        return CGRect(x: x, y: y, width: w, height: h)
    }
}

private struct CropDimmingOverlay: Shape {
    let holeRect: CGRect

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect)
        path.addRect(holeRect)
        return path
    }
}

private struct CropGridFrameView: View {
    let frame: CGRect

    var body: some View {
        ZStack {
            Rectangle()
                .stroke(Color.white, lineWidth: 1.5)

            // Lưới 3x3
            Path { path in
                let w3 = frame.width / 3
                let h3 = frame.height / 3
                path.move(to: CGPoint(x: w3, y: 0))
                path.addLine(to: CGPoint(x: w3, y: frame.height))
                path.move(to: CGPoint(x: w3 * 2, y: 0))
                path.addLine(to: CGPoint(x: w3 * 2, y: frame.height))
                path.move(to: CGPoint(x: 0, y: h3))
                path.addLine(to: CGPoint(x: frame.width, y: h3))
                path.move(to: CGPoint(x: 0, y: h3 * 2))
                path.addLine(to: CGPoint(x: frame.width, y: h3 * 2))
            }
            .stroke(Color.white.opacity(0.45), lineWidth: 0.7)
        }
        .frame(width: max(1, frame.width), height: max(1, frame.height))
        .contentShape(Rectangle())
        .position(x: frame.midX, y: frame.midY)
    }
}
