import SwiftUI
import UIKit

/// Canvas chỉnh sửa ảnh hỗ trợ phóng to/thu nhỏ 2 ngón tay (1x-6x), giữ nguyên vùng zoom khi chỉnh sửa,
/// chạm chính xác tọa độ khi đang zoom để xóa mụn/vết dơ, và nhấn giữ để so sánh ảnh gốc.
private final class EditorScrollContainerView: UIScrollView {
    let imageView = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        addSubview(imageView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if zoomScale == 1.0, bounds.size != .zero {
            imageView.frame = bounds
            contentSize = bounds.size
        }
    }
}

private struct ZoomableEditorCanvasView: UIViewRepresentable {
    let image: UIImage?
    let isSpotHealMode: Bool
    var onSpotTapNormalized: (CGPoint) -> Void
    var onCompareOriginalChanged: (Bool) -> Void

    func makeUIView(context: Context) -> EditorScrollContainerView {
        let scrollView = EditorScrollContainerView()
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1.0
        scrollView.maximumZoomScale = 6.0
        scrollView.bouncesZoom = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.backgroundColor = .clear
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.imageView.image = image

        context.coordinator.scrollView = scrollView
        context.coordinator.imageView = scrollView.imageView

        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap(_:))
        )
        tap.numberOfTapsRequired = 1

        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleDoubleTap(_:))
        )
        doubleTap.numberOfTapsRequired = 2
        tap.require(toFail: doubleTap)

        let longPress = UILongPressGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleLongPress(_:))
        )
        longPress.minimumPressDuration = 0.15

        scrollView.addGestureRecognizer(tap)
        scrollView.addGestureRecognizer(doubleTap)
        scrollView.addGestureRecognizer(longPress)

        return scrollView
    }

    func updateUIView(_ uiView: EditorScrollContainerView, context: Context) {
        if uiView.imageView.image !== image {
            uiView.imageView.image = image
        }
        context.coordinator.isSpotHealMode = isSpotHealMode
        context.coordinator.onSpotTapNormalized = onSpotTapNormalized
        context.coordinator.onCompareOriginalChanged = onCompareOriginalChanged
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            isSpotHealMode: isSpotHealMode,
            onSpotTapNormalized: onSpotTapNormalized,
            onCompareOriginalChanged: onCompareOriginalChanged
        )
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var isSpotHealMode: Bool
        var onSpotTapNormalized: (CGPoint) -> Void
        var onCompareOriginalChanged: (Bool) -> Void
        weak var scrollView: EditorScrollContainerView?
        weak var imageView: UIImageView?

        init(
            isSpotHealMode: Bool,
            onSpotTapNormalized: @escaping (CGPoint) -> Void,
            onCompareOriginalChanged: @escaping (Bool) -> Void
        ) {
            self.isSpotHealMode = isSpotHealMode
            self.onSpotTapNormalized = onSpotTapNormalized
            self.onCompareOriginalChanged = onCompareOriginalChanged
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard isSpotHealMode,
                  let imageView,
                  let img = imageView.image else { return }

            let pointInView = gesture.location(in: imageView)
            let imgRect = aspectFitRect(imageSize: img.size, containerSize: imageView.bounds.size)
            guard imgRect.contains(pointInView), imgRect.width > 0, imgRect.height > 0 else { return }

            let normX = min(max((pointInView.x - imgRect.minX) / imgRect.width, 0), 1)
            let normY = min(max((pointInView.y - imgRect.minY) / imgRect.height, 0), 1)
            onSpotTapNormalized(CGPoint(x: normX, y: normY))
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard !isSpotHealMode, let scrollView else { return }
            if scrollView.zoomScale > 1.05 {
                scrollView.setZoomScale(1.0, animated: true)
            } else {
                let point = gesture.location(in: imageView)
                let zoomScale: CGFloat = 2.8
                let width = scrollView.bounds.width / zoomScale
                let height = scrollView.bounds.height / zoomScale
                let rect = CGRect(
                    x: point.x - width / 2,
                    y: point.y - height / 2,
                    width: width,
                    height: height
                )
                scrollView.zoom(to: rect, animated: true)
            }
        }

        @objc func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard !isSpotHealMode else { return }
            switch gesture.state {
            case .began:
                onCompareOriginalChanged(true)
            case .ended, .cancelled, .failed:
                onCompareOriginalChanged(false)
            default:
                break
            }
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
}

/// Màn hình chỉnh sửa ảnh: Làm đẹp/mịn da, Xóa mụn/ruồi/vết dơ, Làm nét & AI Real-ESRGAN 4x local
struct ImageEditorView: View {
    @EnvironmentObject private var dataManager: DataManager
    @Environment(\.dismiss) private var dismiss

    @AppStorage("geminiAPIKey") private var geminiAPIKey: String = ""

    let item: MediaItem
    var onSavedNewItem: ((URL) -> Void)?

    @State private var originalImage: UIImage?
    @State private var previewBaseImage: UIImage?
    @State private var previewImage: UIImage?
    @State private var previewTask: Task<Void, Never>?
    @State private var settings = ImageEditSettings()
    @State private var isShowingOriginal: Bool = false
    @State private var isProcessing: Bool = false
    @State private var isCallingGemini: Bool = false
    @State private var showingSaveOptions: Bool = false
    @State private var showingCropSheet: Bool = false
    @State private var showingLegStretchSheet: Bool = false
    @State private var showingOutpaintSheet: Bool = false
    @State private var showingSeamlessBlendSheet: Bool = false
    @State private var showingRegionTintSheet: Bool = false
    @State private var errorMessage: String?

    // Chế độ chạm xóa mụn, nốt ruồi, vết dơ
    @State private var isSpotHealMode: Bool = false
    @State private var brushRadiusRatio: CGFloat = 0.035 // Nhỏ: 0.02, Vừa: 0.035, Lớn: 0.06

    var body: some View {
        NavigationView {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 0) {
                    // Khu vực xem ảnh hỗ trợ phóng to/thu nhỏ 2 ngón tay & chạm xóa mụn
                    ZStack {
                        let displayImg = isShowingOriginal ? originalImage : (previewImage ?? originalImage)

                        if displayImg != nil {
                            ZoomableEditorCanvasView(
                                image: displayImg,
                                isSpotHealMode: isSpotHealMode,
                                onSpotTapNormalized: { normPoint in
                                    let spot = HealingSpot(
                                        normalizedX: normPoint.x,
                                        normalizedY: normPoint.y,
                                        radiusRatio: brushRadiusRatio
                                    )
                                    settings.healingSpots.append(spot)
                                },
                                onCompareOriginalChanged: { showing in
                                    isShowingOriginal = showing
                                }
                            )
                        } else {
                            ProgressView().tint(.white)
                        }

                        if isSpotHealMode {
                            VStack {
                                HStack(spacing: 10) {
                                    Text("Phóng to 2 ngón & chạm vào mụn/vết dơ")
                                        .font(.caption.weight(.medium))
                                        .foregroundColor(.white)

                                    if !settings.healingSpots.isEmpty {
                                        Button {
                                            _ = settings.healingSpots.popLast()
                                        } label: {
                                            Label("Hoàn tác", systemImage: "arrow.uturn.backward")
                                                .font(.caption.weight(.semibold))
                                                .foregroundColor(.black)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(Color.yellow)
                                                .clipShape(Capsule())
                                        }
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.black.opacity(0.7))
                                .clipShape(Capsule())
                                .padding(.top, 10)

                                Spacer()

                                // Chọn cỡ cọ xóa mụn/vết dơ
                                HStack(spacing: 10) {
                                    Text("Cỡ cọ:")
                                        .font(.caption)
                                        .foregroundColor(.white.opacity(0.85))
                                    brushSizeButton(title: "Nhỏ", ratio: 0.018)
                                    brushSizeButton(title: "Vừa", ratio: 0.035)
                                    brushSizeButton(title: "Lớn", ratio: 0.06)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.black.opacity(0.7))
                                .clipShape(Capsule())
                                .padding(.bottom, 10)
                            }
                        } else if isShowingOriginal {
                            VStack {
                                Text("Ảnh gốc")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.black.opacity(0.65))
                                    .clipShape(Capsule())
                                    .padding(.top, 10)
                                Spacer()
                            }
                        }

                        if isProcessing || isCallingGemini {
                            VStack(spacing: 8) {
                                ProgressView()
                                    .tint(.white)
                                Text(isCallingGemini ? "Gemini AI đang phân tích..." : "Đang xử lý ảnh...")
                                    .font(.caption.weight(.medium))
                                    .foregroundColor(.white)
                            }
                            .padding(16)
                            .background(Color.black.opacity(0.75))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    // Thanh công cụ 1 chạm
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            presetButton(
                                title: "Cắt (Crop)",
                                icon: "crop",
                                active: settings.cropRectNormalized != nil
                            ) {
                                isSpotHealMode = false
                                showingCropSheet = true
                            }

                            presetButton(
                                title: "Kéo dài chân",
                                icon: "arrow.up.and.down",
                                active: settings.legStretch.isActive
                            ) {
                                isSpotHealMode = false
                                showingLegStretchSheet = true
                            }

                            presetButton(
                                title: "Chỉ chỉnh người",
                                icon: "person.fill.viewfinder",
                                active: settings.adjustPersonOnly
                            ) {
                                settings.adjustPersonOnly.toggle()
                            }

                            presetButton(
                                title: "Bung rộng ảnh",
                                icon: "arrow.up.and.down.square",
                                active: false
                            ) {
                                isSpotHealMode = false
                                showingOutpaintSheet = true
                            }

                            presetButton(
                                title: "Liền lạc ảnh",
                                icon: "person.2.crop.square.stack",
                                active: false
                            ) {
                                isSpotHealMode = false
                                showingSeamlessBlendSheet = true
                            }

                            presetButton(
                                title: "Tô hồng / Màu",
                                icon: "paintbrush.pointed.fill",
                                active: false
                            ) {
                                isSpotHealMode = false
                                showingRegionTintSheet = true
                            }

                            presetButton(
                                title: "Xóa mụn/Dơ",
                                icon: "bandage",
                                active: isSpotHealMode
                            ) {
                                isSpotHealMode.toggle()
                            }

                            presetButton(
                                title: "Làm đẹp",
                                icon: "sparkles.rectangle.stack",
                                active: settings.beauty >= 0.4
                            ) {
                                if settings.beauty >= 0.4 {
                                    settings.beauty = 0.0
                                } else {
                                    settings.beauty = 0.65
                                    if settings.skinSmooth == 0.0 {
                                        settings.skinSmooth = 0.45
                                    }
                                }
                            }

                            presetButton(
                                title: "Mịn da",
                                icon: "face.smiling",
                                active: settings.skinSmooth >= 0.4
                            ) {
                                if settings.skinSmooth >= 0.4 {
                                    settings.skinSmooth = 0.0
                                } else {
                                    settings.skinSmooth = 0.65
                                }
                            }

                            if ImageEnhancer.shared.isRealESRGANAvailable {
                                presetButton(
                                    title: "AI Siêu nét 4x",
                                    icon: "cpu",
                                    active: settings.useCoreMLRealESRGAN
                                ) {
                                    settings.useCoreMLRealESRGAN.toggle()
                                    if settings.useCoreMLRealESRGAN {
                                        settings.upscaleFactor = 4.0
                                    }
                                }
                            }

                            presetButton(title: "Auto AI", icon: "wand.and.stars", active: settings.autoEnhance) {
                                settings.autoEnhance.toggle()
                            }

                            presetButton(title: "Làm nét HD", icon: "sparkles", active: settings.sharpness >= 0.8) {
                                settings.sharpness = 0.95
                                settings.denoise = 0.25
                                settings.contrast = 1.08
                            }

                            presetButton(title: "Nâng 2x", icon: "arrow.up.left.and.arrow.down.right", active: settings.upscaleFactor == 2.0) {
                                settings.upscaleFactor = (settings.upscaleFactor == 2.0) ? 1.0 : 2.0
                                if settings.sharpness < 0.4 { settings.sharpness = 0.5 }
                            }

                            if !geminiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                presetButton(title: "Gemini AI", icon: "brain.head.profile", active: false) {
                                    runGeminiSuggest()
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                    .background(Color(white: 0.1))

                    // Thanh trượt tinh chỉnh chi tiết
                    ScrollView {
                        VStack(spacing: 12) {
                            Toggle(isOn: $settings.adjustPersonOnly) {
                                HStack(spacing: 6) {
                                    Image(systemName: "person.fill.viewfinder")
                                        .foregroundColor(settings.adjustPersonOnly ? .yellow : .white.opacity(0.75))
                                    Text("Chỉ chỉnh thân người (giữ nguyên nền)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(.white)
                                }
                            }
                            .tint(.yellow)

                            sliderRow(title: "Làm đẹp", value: $settings.beauty, range: 0...1.0)
                            sliderRow(title: "Mịn da", value: $settings.skinSmooth, range: 0...1.0)
                            sliderRow(title: "Độ nét", value: $settings.sharpness, range: 0...2.0)
                            sliderRow(title: "Khử nhiễu", value: $settings.denoise, range: 0...1.0)
                            sliderRow(title: "Độ sáng", value: $settings.brightness, range: -0.3...0.3)
                            sliderRow(title: "Tương phản", value: $settings.contrast, range: 0.6...1.6)
                            sliderRow(title: "Màu sắc", value: $settings.saturation, range: 0...1.8)
                        }
                        .padding(16)
                    }
                    .frame(height: 205)
                    .background(Color(white: 0.08))
                }
            }
            .navigationTitle("Chỉnh sửa ảnh")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Hủy") { dismiss() }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button("Đặt lại") {
                        settings = ImageEditSettings()
                        isSpotHealMode = false
                    }
                    Button {
                        showingSaveOptions = true
                    } label: {
                        Text("Lưu")
                            .fontWeight(.semibold)
                    }
                }
            }
            .preferredColorScheme(.dark)
            .task {
                if let loaded = UIImage(contentsOfFile: item.url.path) {
                    let normalized = ImageEnhancer.normalizedUpImage(loaded)
                    originalImage = normalized
                    previewBaseImage = ImageEnhancer.resizeIfNeeded(normalized, maxDimension: 960)
                    previewImage = previewBaseImage
                }
            }
            .onChange(of: settings) { _ in
                scheduleDebouncedPreview()
            }
            .onDisappear {
                previewTask?.cancel()
            }
            .fullScreenCover(isPresented: $showingCropSheet) {
                if let originalImage {
                    ImageCropView(
                        image: originalImage,
                        initialNormalizedRect: settings.cropRectNormalized
                    ) { newCropRect in
                        settings.cropRectNormalized = newCropRect
                    }
                }
            }
            .fullScreenCover(isPresented: $showingLegStretchSheet) {
                if let baseForStretch = previewBaseImage ?? originalImage {
                    LegStretchView(
                        image: baseForStretch,
                        initialConfig: settings.legStretch
                    ) { newConfig in
                        settings.legStretch = newConfig
                    }
                }
            }
            .fullScreenCover(isPresented: $showingOutpaintSheet) {
                if let img = previewImage ?? originalImage {
                    ImageOutpaintView(sourceImage: img) { expandedImage in
                        originalImage = expandedImage
                        previewBaseImage = expandedImage
                        previewImage = expandedImage
                        settings = ImageEditSettings()
                    }
                }
            }
            .fullScreenCover(isPresented: $showingSeamlessBlendSheet) {
                if let img = previewImage ?? originalImage {
                    SeamlessBodyBlendView(sourceImage: img) { blendedImage in
                        originalImage = blendedImage
                        previewBaseImage = blendedImage
                        previewImage = blendedImage
                        settings = ImageEditSettings()
                    }
                }
            }
            .fullScreenCover(isPresented: $showingRegionTintSheet) {
                if let img = previewImage ?? originalImage {
                    RegionColorTintView(image: img) { tintedImage in
                        originalImage = tintedImage
                        previewBaseImage = tintedImage
                        previewImage = tintedImage
                        settings = ImageEditSettings()
                    }
                }
            }
            .confirmationDialog("Lưu ảnh đã chỉnh sửa", isPresented: $showingSaveOptions, titleVisibility: .visible) {
                Button("Lưu thành ảnh mới") {
                    saveEditedImage(overwrite: false)
                }
                Button("Ghi đè lên ảnh gốc", role: .destructive) {
                    saveEditedImage(overwrite: true)
                }
                Button("Hủy", role: .cancel) {}
            } message: {
                if settings.upscaleFactor > 1.0 {
                    Text("Ảnh sẽ được tăng độ phân giải lên \(Int(settings.upscaleFactor))x trước khi lưu.")
                } else {
                    Text("Chọn cách lưu ảnh sau khi chỉnh sửa.")
                }
            }
            .alert("Thông báo", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("Đóng", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func brushSizeButton(title: String, ratio: CGFloat) -> some View {
        let active = abs(brushRadiusRatio - ratio) < 0.005
        return Button {
            brushRadiusRatio = ratio
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundColor(active ? .black : .white)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(active ? Color.yellow : Color.white.opacity(0.18))
                .clipShape(Capsule())
        }
    }

    private func presetButton(title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .foregroundColor(active ? .black : .white)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(active ? Color.yellow : Color.white.opacity(0.16))
            .clipShape(Capsule())
        }
    }

    private func sliderRow(title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.caption)
                .foregroundColor(.white.opacity(0.85))
                .frame(width: 78, alignment: .leading)

            Slider(value: value, in: range)
                .tint(.yellow)

            Text(String(format: "%.2f", value.wrappedValue))
                .font(.caption.monospacedDigit())
                .foregroundColor(.white.opacity(0.7))
                .frame(width: 44, alignment: .trailing)
        }
    }

    private func scheduleDebouncedPreview() {
        previewTask?.cancel()
        let currentSettings = settings
        guard let baseImg = previewBaseImage ?? originalImage else { return }

        if currentSettings == ImageEditSettings() {
            previewImage = baseImg
            isProcessing = false
            return
        }

        previewTask = Task {
            // Chờ 110ms để tránh chạy chồng hàng chục tác vụ GPU khi người dùng kéo thanh trượt nhanh
            try? await Task.sleep(nanoseconds: 110_000_000)
            guard !Task.isCancelled else { return }

            await MainActor.run {
                if currentSettings.useCoreMLRealESRGAN {
                    isProcessing = true
                }
            }

            let result = await ImageEnhancer.shared.process(
                image: baseImg,
                settings: currentSettings,
                maxPreviewDimension: 960
            )
            guard !Task.isCancelled else { return }

            await MainActor.run {
                isProcessing = false
                if let result {
                    previewImage = result
                }
            }
        }
    }

    private func runGeminiSuggest() {
        guard let originalImage else { return }
        isCallingGemini = true
        Task {
            do {
                let suggested = try await ImageEnhancer.shared.suggestSettingsWithGemini(
                    image: originalImage,
                    apiKey: geminiAPIKey
                )
                await MainActor.run {
                    settings = suggested
                    isCallingGemini = false
                }
            } catch {
                await MainActor.run {
                    isCallingGemini = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func saveEditedImage(overwrite: Bool) {
        guard let originalImage else { return }
        isProcessing = true

        Task {
            let finalImage = await ImageEnhancer.shared.process(
                image: originalImage,
                settings: settings,
                maxPreviewDimension: nil
            ) ?? originalImage

            guard let jpegData = finalImage.jpegData(compressionQuality: 0.95) else {
                await MainActor.run {
                    isProcessing = false
                    errorMessage = "Không thể nén dữ liệu ảnh."
                }
                return
            }

            let targetURL: URL
            if overwrite {
                targetURL = item.url
            } else {
                let dir = item.url.deletingLastPathComponent()
                let baseName = (item.name as NSString).deletingPathExtension
                let ext = "jpg"
                var candidate = dir.appendingPathComponent("\(baseName)_edited.\(ext)")
                var counter = 1
                while FileManager.default.fileExists(atPath: candidate.path) {
                    candidate = dir.appendingPathComponent("\(baseName)_edited_\(counter).\(ext)")
                    counter += 1
                }
                targetURL = candidate
            }

            do {
                try jpegData.write(to: targetURL, options: .atomic)
                ThumbnailCache.shared.invalidate(url: targetURL)
                await MainActor.run {
                    dataManager.reloadData()
                    isProcessing = false
                    onSavedNewItem?(targetURL)
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    isProcessing = false
                    errorMessage = "Lỗi lưu ảnh: \(error.localizedDescription)"
                }
            }
        }
    }
}
