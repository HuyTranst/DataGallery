import SwiftUI

/// Màn hình Kéo dài chân:
/// - Hiển thị khung chọn mặc định bằng nửa dưới của ảnh (có thể kéo đường trên/dưới để chỉnh kích thước và kéo giữa để di chuyển khung).
/// - Thanh trượt kéo dãn xuống dưới theo thời gian thực để tạo dáng chân dài tự nhiên.
struct LegStretchView: View {
    @Environment(\.dismiss) private var dismiss

    let image: UIImage
    let initialConfig: LegStretchConfig
    var onApply: (LegStretchConfig) -> Void

    @State private var config: LegStretchConfig
    @State private var previewImage: UIImage
    @State private var dragStartTop: CGFloat?
    @State private var dragStartBottom: CGFloat?

    private let minBandHeight: CGFloat = 0.12

    init(image: UIImage, initialConfig: LegStretchConfig, onApply: @escaping (LegStretchConfig) -> Void) {
        self.image = image
        self.initialConfig = initialConfig
        self.onApply = onApply
        _config = State(initialValue: initialConfig)
        _previewImage = State(initialValue: initialConfig.isActive
                              ? ImageEnhancer.applyLegStretch(initialConfig, to: image)
                              : image)
    }

    var body: some View {
        NavigationView {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 0) {
                    GeometryReader { geo in
                        let imgRect = aspectFitRect(imageSize: previewImage.size, containerSize: geo.size)
                        let topLineY = imgRect.minY + config.topY * imgRect.height
                        let bottomLineY = imgRect.minY + config.bottomY * imgRect.height
                        let bandHeight = max(10, bottomLineY - topLineY)

                        ZStack {
                            Image(uiImage: previewImage)
                                .resizable()
                                .scaledToFit()
                                .frame(width: geo.size.width, height: geo.size.height)

                            // Khung vùng kéo dài chân (chỉ hiện rõ khi chưa kéo hoặc đang chỉnh khung)
                            Rectangle()
                                .fill(Color.yellow.opacity(0.16))
                                .frame(width: imgRect.width, height: bandHeight)
                                .position(x: imgRect.midX, y: topLineY + bandHeight / 2.0)
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onChanged { value in
                                            if dragStartTop == nil {
                                                dragStartTop = config.topY
                                                dragStartBottom = config.bottomY
                                            }
                                            guard let sTop = dragStartTop, let sBot = dragStartBottom, imgRect.height > 0 else { return }
                                            let dy = value.translation.height / imgRect.height
                                            let span = sBot - sTop
                                            let newTop = min(max(0.05, sTop + dy), 1.0 - span)
                                            config.topY = newTop
                                            config.bottomY = newTop + span
                                        }
                                        .onEnded { _ in
                                            dragStartTop = nil
                                            dragStartBottom = nil
                                            refreshPreview()
                                        }
                                )

                            // Đường mép trên khung + nút kéo
                            horizontalHandleLine(
                                y: topLineY,
                                imgRect: imgRect,
                                label: "Mép trên",
                                isTop: true
                            )

                            // Đường mép dưới khung + nút kéo
                            horizontalHandleLine(
                                y: bottomLineY,
                                imgRect: imgRect,
                                label: "Mép dưới",
                                isTop: false
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(16)

                    // Thanh trượt kéo dãn chân xuống dưới
                    VStack(spacing: 12) {
                        HStack {
                            Label("Kéo dãn chân", systemImage: "arrow.up.and.down")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.white)
                            Spacer()
                            Text("+\(Int((config.stretchAmount * 100).rounded()))%")
                                .font(.subheadline.monospacedDigit().weight(.bold))
                                .foregroundColor(.yellow)
                        }

                        Slider(value: $config.stretchAmount, in: 0.0...0.45)
                            .tint(.yellow)

                        Text("Kéo 2 thanh ngang vàng để chọn vùng chân (hoặc kéo ở giữa để di chuyển khung), sau đó kéo thanh trượt để kéo dài.")
                            .font(.caption2)
                            .foregroundColor(.white.opacity(0.65))
                            .multilineTextAlignment(.center)
                    }
                    .padding(16)
                    .background(Color(white: 0.1))
                }
            }
            .navigationTitle("Kéo dài chân")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Hủy") { dismiss() }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button("Đặt lại") {
                        config = LegStretchConfig()
                        refreshPreview()
                    }
                    Button {
                        onApply(config)
                        dismiss()
                    } label: {
                        Text("Áp dụng")
                            .fontWeight(.semibold)
                    }
                }
            }
            .preferredColorScheme(.dark)
            .onChange(of: config.stretchAmount) { _ in
                refreshPreview()
            }
        }
    }

    private func horizontalHandleLine(y: CGFloat, imgRect: CGRect, label: String, isTop: Bool) -> some View {
        ZStack {
            Rectangle()
                .fill(Color.yellow)
                .frame(width: imgRect.width, height: 2)

            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal")
                    .font(.caption2.weight(.bold))
                Text(label)
                    .font(.caption2.weight(.bold))
            }
            .foregroundColor(.black)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Color.yellow)
            .clipShape(Capsule())
        }
        .frame(width: imgRect.width, height: 32)
        .contentShape(Rectangle())
        .position(x: imgRect.midX, y: y)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if isTop {
                        if dragStartTop == nil { dragStartTop = config.topY }
                        guard let start = dragStartTop, imgRect.height > 0 else { return }
                        let dy = value.translation.height / imgRect.height
                        config.topY = min(max(0.05, start + dy), config.bottomY - minBandHeight)
                    } else {
                        if dragStartBottom == nil { dragStartBottom = config.bottomY }
                        guard let start = dragStartBottom, imgRect.height > 0 else { return }
                        let dy = value.translation.height / imgRect.height
                        config.bottomY = max(min(1.0, start + dy), config.topY + minBandHeight)
                    }
                }
                .onEnded { _ in
                    dragStartTop = nil
                    dragStartBottom = nil
                    refreshPreview()
                }
        )
    }

    private func refreshPreview() {
        previewImage = config.isActive
            ? ImageEnhancer.applyLegStretch(config, to: image)
            : image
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
