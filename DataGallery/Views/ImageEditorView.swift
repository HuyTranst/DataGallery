import SwiftUI

/// Màn hình chỉnh sửa ảnh: Làm nét, tăng độ phân giải (2x/4x) bằng GPU AI trên máy và tùy chọn Gemini AI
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

    var body: some View {
        NavigationView {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 0) {
                    // Khu vực xem ảnh
                    ZStack {
                        if let displayImg = (isShowingOriginal ? originalImage : (previewImage ?? originalImage)) {
                            Image(uiImage: displayImg)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onChanged { _ in isShowingOriginal = true }
                                        .onEnded { _ in isShowingOriginal = false }
                                )
                        } else {
                            ProgressView().tint(.white)
                        }

                        if isShowingOriginal {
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
                            .background(Color.black.opacity(0.7))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    // Thanh preset nhanh 1 chạm
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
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

                            presetButton(title: "Nâng 4x", icon: "4k.tv", active: settings.upscaleFactor == 4.0) {
                                settings.upscaleFactor = (settings.upscaleFactor == 4.0) ? 1.0 : 4.0
                                if settings.sharpness < 0.5 { settings.sharpness = 0.65 }
                            }

                            presetButton(title: "Khử nhiễu", icon: "circle.dotted", active: settings.denoise >= 0.5) {
                                settings.denoise = 0.6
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
                            sliderRow(title: "Độ nét", value: $settings.sharpness, range: 0...2.0)
                            sliderRow(title: "Khử nhiễu", value: $settings.denoise, range: 0...1.0)
                            sliderRow(title: "Độ sáng", value: $settings.brightness, range: -0.3...0.3)
                            sliderRow(title: "Tương phản", value: $settings.contrast, range: 0.6...1.6)
                            sliderRow(title: "Màu sắc", value: $settings.saturation, range: 0...1.8)
                        }
                        .padding(16)
                    }
                    .frame(height: 195)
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
                    Text("Ảnh sẽ được tăng độ phân giải lên \(Int(settings.upscaleFactor))x và làm nét trước khi lưu.")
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
