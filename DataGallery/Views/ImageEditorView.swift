import SwiftUI

/// Màn hình chỉnh sửa ảnh: Làm đẹp/mịn da, Xóa mụn/ruồi/vết dơ, Làm nét & AI Real-ESRGAN 4x local
struct ImageEditorView: View {
    @EnvironmentObject private var dataManager: DataManager
    @Environment(\.dismiss) private var dismiss

    @AppStorage("geminiAPIKey") private var geminiAPIKey: String = ""

    let item: MediaItem
    var onSavedNewItem: ((URL) -> Void)?

    @State private var originalImage: UIImage?
    @State private var previewImage: UIImage?
    @State private var settings = ImageEditSettings()
    @State private var isShowingOriginal: Bool = false
    @State private var isProcessing: Bool = false
    @State private var isCallingGemini: Bool = false
    @State private var showingSaveOptions: Bool = false
    @State private var errorMessage: String?

    // Chế độ chạm xóa mụn, nốt ruồi, vết dơ
    @State private var isSpotHealMode: Bool = false
    @State private var brushRadiusRatio: CGFloat = 0.035 // Nhỏ: 0.02, Vừa: 0.035, Lớn: 0.06

    var body: some View {
        NavigationView {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 0) {
                    // Khu vực xem ảnh & chạm xóa mụn/vết dơ
                    GeometryReader { geo in
                        let displayImg = isShowingOriginal ? originalImage : (previewImage ?? originalImage)

                        ZStack {
                            if let displayImg {
                                let imgRect = aspectFitRect(imageSize: displayImg.size, containerSize: geo.size)

                                Image(uiImage: displayImg)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: geo.size.width, height: geo.size.height)
                                    .contentShape(Rectangle())
                                    .gesture(
                                        DragGesture(minimumDistance: 0)
                                            .onChanged { value in
                                                if !isSpotHealMode {
                                                    isShowingOriginal = true
                                                }
                                            }
                                            .onEnded { value in
                                                if isSpotHealMode {
                                                    handleSpotTap(at: value.location, imageRect: imgRect)
                                                } else {
                                                    isShowingOriginal = false
                                                }
                                            }
                                    )
                            } else {
                                ProgressView().tint(.white)
                            }

                            if isSpotHealMode {
                                VStack {
                                    HStack(spacing: 10) {
                                        Text("Chạm lên mụn, nốt ruồi hoặc vết dơ để xóa")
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
                                        brushSizeButton(title: "Nhỏ", ratio: 0.02)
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
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    // Thanh công cụ 1 chạm
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            presetButton(
                                title: "Xóa mụn/Dơ",
                                icon: "bandage",
                                active: isSpotHealMode
                            ) {
                                isSpotHealMode.toggle()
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
                                    if settings.brightness < 0.03 { settings.brightness = 0.04 }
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
                    originalImage = loaded
                    await updatePreview()
                }
            }
            .onChange(of: settings) { _ in
                Task { await updatePreview() }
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

    private func handleSpotTap(at location: CGPoint, imageRect: CGRect) {
        guard imageRect.contains(location), imageRect.width > 0, imageRect.height > 0 else { return }
        let normX = (location.x - imageRect.minX) / imageRect.width
        let normY = (location.y - imageRect.minY) / imageRect.height
        let spot = HealingSpot(
            normalizedX: min(max(normX, 0), 1),
            normalizedY: min(max(normY, 0), 1),
            radiusRatio: brushRadiusRatio
        )
        settings.healingSpots.append(spot)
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

    private func updatePreview() async {
        guard let originalImage else { return }
        if settings == ImageEditSettings() {
            previewImage = originalImage
            return
        }
        if settings.useCoreMLRealESRGAN {
            isProcessing = true
        }
        let result = await ImageEnhancer.shared.process(
            image: originalImage,
            settings: settings,
            maxPreviewDimension: 1200
        )
        isProcessing = false
        if let result {
            previewImage = result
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
