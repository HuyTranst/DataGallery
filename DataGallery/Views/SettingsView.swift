import SwiftUI

/// Màn hình Cài đặt lưu các thông số hiệu chỉnh và chọn file nhạc cho chế độ tua ngược video
struct SettingsView: View {
    @EnvironmentObject private var dataManager: DataManager
    @Environment(\.dismiss) private var dismiss

    @AppStorage("slideshowIntervalSeconds") private var slideshowInterval: Double = 3.0
    @AppStorage("defaultImageFullMode") private var defaultImageFullMode: Bool = false
    @AppStorage("defaultVideoSpeed") private var defaultVideoSpeed: Double = 1.0
    @AppStorage("defaultVideoLoop") private var defaultVideoLoop: Bool = true
    @AppStorage("defaultVideoReverseLoop") private var defaultVideoReverseLoop: Bool = false
    @AppStorage("defaultAutoPlayNextVideo") private var defaultAutoPlayNextVideo: Bool = false
    @AppStorage("gridColumnCount") private var gridColumnCount: Int = 3
    @AppStorage("selectedReverseMusicFilename") private var selectedReverseMusicFilename: String = ""
    @AppStorage("selectedAIVoiceFilename") private var selectedAIVoiceFilename: String = "__all__"
    @AppStorage("aiVoiceProvider") private var aiVoiceProviderRaw: String = AIVoiceProvider.freeVietnamese.rawValue
    @AppStorage("openAIAPIKey") private var openAIAPIKey: String = ""
    @AppStorage("geminiAPIKey") private var geminiAPIKey: String = ""
    @AppStorage("customPasscodeResult") private var customPasscodeResult: String = ""

    @State private var showingAudioPicker = false
    @State private var showingVoiceFilePicker = false
    @State private var newVoiceTitle: String = ""
    @State private var newVoiceText: String = ""
    @State private var isGeneratingVoice: Bool = false
    @State private var voiceStatusMessage: String?
    @StateObject private var previewVoiceController = VoiceOverlayController()

    private let availableSpeeds: [Double] = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0]

    var body: some View {
        NavigationView {
            Form {
                // 1. Cài đặt xem ảnh
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Thời gian chuyển ảnh (Slideshow)")
                            Spacer()
                            Text("\(Int(slideshowInterval)) giây")
                                .foregroundColor(.blue)
                                .fontWeight(.semibold)
                        }
                        Slider(value: $slideshowInterval, in: 1...60, step: 1)
                    }

                    Toggle("Mặc định bật Full vừa khít màn hình", isOn: $defaultImageFullMode)

                    Picker("Số cột lưới ảnh", selection: $gridColumnCount) {
                        Text("3 cột (Lớn)").tag(3)
                        Text("4 cột (Vừa)").tag(4)
                        Text("5 cột (Nhỏ)").tag(5)
                    }
                } header: {
                    Text("Trình xem Ảnh & Lưới")
                }

                // 2. Cài đặt xem video
                Section {
                    Picker("Tốc độ phát mặc định", selection: $defaultVideoSpeed) {
                        ForEach(availableSpeeds, id: \.self) { speed in
                            Text(formatSpeed(speed)).tag(speed)
                        }
                    }

                    Toggle("Mặc định bật Vòng lặp", isOn: $defaultVideoLoop)

                    Toggle("Mặc định bật Tua ngược", isOn: $defaultVideoReverseLoop)
                        .onChange(of: defaultVideoReverseLoop) { enabled in
                            if enabled {
                                defaultVideoLoop = true
                                defaultAutoPlayNextVideo = false
                            }
                        }

                    Toggle("Mặc định bật Phát tiếp video kế tiếp", isOn: $defaultAutoPlayNextVideo)
                        .onChange(of: defaultAutoPlayNextVideo) { enabled in
                            if enabled {
                                defaultVideoReverseLoop = false
                                defaultVideoLoop = false
                            }
                        }
                } header: {
                    Text("Trình phát Video")
                }

                // 3. Nhạc nền từ Documents/data/music khi bật Tua ngược
                Section {
                    Button {
                        showingAudioPicker = true
                    } label: {
                        Label("Thêm file nhạc vào data/music", systemImage: "music.note.list")
                    }

                    Button {
                        selectedReverseMusicFilename = ""
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Không dùng nhạc riêng")
                                    .foregroundColor(.primary)
                                Text("Khi tua ngược sẽ phát âm thanh xuôi từ video gốc")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            if selectedReverseMusicFilename.isEmpty {
                                Image(systemName: "checkmark")
                                    .foregroundColor(.blue)
                            }
                        }
                    }

                    if dataManager.musicFiles.isEmpty {
                        Text("Chưa có file nhạc nào trong thư mục data/music.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(dataManager.musicFiles, id: \.self) { fileURL in
                            let filename = fileURL.lastPathComponent
                            Button {
                                selectedReverseMusicFilename = filename
                            } label: {
                                HStack {
                                    Image(systemName: "music.note")
                                        .foregroundColor(.pink)
                                    Text(filename)
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                    Spacer()
                                    if selectedReverseMusicFilename == filename {
                                        Image(systemName: "checkmark")
                                            .foregroundColor(.blue)
                                    }
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    if selectedReverseMusicFilename == filename {
                                        selectedReverseMusicFilename = ""
                                    }
                                    dataManager.deleteMusicFile(at: fileURL)
                                } label: {
                                    Label("Xóa", systemImage: "trash")
                                }
                            }
                        }
                    }
                } header: {
                    Text("Âm thanh khi bật Tua ngược Video")
                } footer: {
                    Text("Nếu chọn một file nhạc tại đây, khi video bật Tua ngược toàn bộ âm thanh gốc của video sẽ tắt và chỉ phát bài nhạc đã chọn.")
                }

                // 4. Tạo & Quản lý Giọng nói AI (Lưu vào Documents/data/voices)
                Section {
                    Picker("Nguồn giọng AI", selection: $aiVoiceProviderRaw) {
                        ForEach(AIVoiceProvider.allCases) { provider in
                            Text(provider.displayName).tag(provider.rawValue)
                        }
                    }

                    if AIVoiceProvider(rawValue: aiVoiceProviderRaw)?.requiresOpenAIKey == true {
                        SecureField("Nhập OpenAI API Key (sk-...)", text: $openAIAPIKey)
                    }

                    TextField("Tên file giọng nói (VD: Lời chào)", text: $newVoiceTitle)

                    TextEditor(text: $newVoiceText)
                        .frame(minHeight: 90)
                        .overlay(alignment: .topLeading) {
                            if newVoiceText.isEmpty {
                                Text("Nhập văn bản để AI tạo giọng nói tự nhiên...")
                                    .foregroundColor(.secondary.opacity(0.6))
                                    .padding(.top, 8)
                                    .padding(.leading, 4)
                                    .allowsHitTesting(false)
                            }
                        }

                    Button {
                        generateAndSaveAIVoice()
                    } label: {
                        HStack {
                            if isGeneratingVoice {
                                ProgressView()
                                    .padding(.trailing, 4)
                                Text("Đang tạo giọng nói AI...")
                            } else {
                                Label("Tạo & Lưu file giọng nói AI", systemImage: "sparkles")
                            }
                        }
                    }
                    .disabled(isGeneratingVoice || newVoiceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button {
                        showingVoiceFilePicker = true
                    } label: {
                        Label("Thêm file giọng nói có sẵn từ Tệp", systemImage: "folder.badge.plus")
                    }

                    if let voiceStatusMessage {
                        Text(voiceStatusMessage)
                            .font(.caption)
                            .foregroundColor(.blue)
                    }
                } header: {
                    Text("Tạo Giọng nói AI (Lưu vào data/voices)")
                } footer: {
                    Text("File giọng nói AI tạo xong sẽ được lưu thành .mp3 trong thư mục data/voices để phát ngẫu nhiên khi xem video.")
                }

                // Danh sách file giọng nói AI đã lưu
                Section {
                    if dataManager.voiceFiles.isEmpty {
                        Text("Chưa có file giọng nói AI nào. Hãy tạo ở mục phía trên.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        Button {
                            selectedAIVoiceFilename = "__all__"
                        } label: {
                            HStack {
                                Image(systemName: "shuffle")
                                    .foregroundColor(.purple)
                                Text("Phát ngẫu nhiên tất cả giọng AI (\(dataManager.voiceFiles.count))")
                                    .foregroundColor(.primary)
                                Spacer()
                                if selectedAIVoiceFilename == "__all__" {
                                    Image(systemName: "checkmark")
                                        .foregroundColor(.blue)
                                }
                            }
                        }

                        ForEach(dataManager.voiceFiles, id: \.self) { fileURL in
                            let filename = fileURL.lastPathComponent
                            HStack {
                                Button {
                                    selectedAIVoiceFilename = filename
                                } label: {
                                    HStack {
                                        Image(systemName: "waveform")
                                            .foregroundColor(.purple)
                                        Text(filename)
                                            .foregroundColor(.primary)
                                            .lineLimit(1)
                                        Spacer()
                                        if selectedAIVoiceFilename == filename {
                                            Image(systemName: "checkmark")
                                                .foregroundColor(.blue)
                                        }
                                    }
                                }

                                Button {
                                    previewVoiceController.previewAudioFile(at: fileURL)
                                } label: {
                                    Image(systemName: "play.circle")
                                        .foregroundColor(.blue)
                                }
                                .buttonStyle(.borderless)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    if selectedAIVoiceFilename == filename {
                                        selectedAIVoiceFilename = "__all__"
                                    }
                                    dataManager.deleteVoiceFile(at: fileURL)
                                } label: {
                                    Label("Xóa", systemImage: "trash")
                                }
                            }
                        }
                    }
                } header: {
                    Text("Danh sách Giọng nói AI đã lưu")
                }

                // 5. Gemini AI Key cho chỉnh sửa ảnh (tùy chọn)
                Section {
                    SecureField("Nhập Gemini API Key (AIza...)", text: $geminiAPIKey)
                } header: {
                    Text("Gemini AI (Chỉnh sửa ảnh)")
                } footer: {
                    Text("Tùy chọn: nếu nhập Gemini API Key, bạn có thể nhấn nút Gemini AI trong trình Edit ảnh để tự động phân tích và đề xuất thông số làm nét/màu sắc tối ưu.")
                }

                // 6. Bảo vệ ứng dụng bằng mã kết quả trên Máy tính
                Section {
                    HStack {
                        Text("Mã bảo vệ")
                        Spacer()
                        TextField("Nhập số (VD: 8888)", text: $customPasscodeResult)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .foregroundColor(.blue)
                    }

                    if !customPasscodeResult.isEmpty {
                        Button(role: .destructive) {
                            customPasscodeResult = ""
                        } label: {
                            Text("Xóa mã bảo vệ tùy chỉnh")
                        }
                    }
                } header: {
                    Text("Bảo vệ ứng dụng")
                } footer: {
                    Text("Khi thực hiện phép tính (+, −, ×, ÷, %) trên màn hình Máy tính mà kết quả bằng đúng Mã bảo vệ này, ứng dụng sẽ tự động mở khóa.")
                }
            }
            .navigationTitle("Cài đặt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Xong") {
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showingAudioPicker) {
                AudioPicker { urls in
                    dataManager.importMusicFiles(from: urls)
                }
            }
            .sheet(isPresented: $showingVoiceFilePicker) {
                AudioPicker { urls in
                    dataManager.importVoiceFiles(from: urls)
                }
            }
            .onAppear {
                dataManager.reloadData()
            }
            .onDisappear {
                previewVoiceController.stop()
            }
        }
    }

    private func generateAndSaveAIVoice() {
        let provider = AIVoiceProvider(rawValue: aiVoiceProviderRaw) ?? .freeVietnamese
        isGeneratingVoice = true
        voiceStatusMessage = nil

        Task {
            do {
                let data = try await AIVoiceGenerator.generateAudioData(
                    text: newVoiceText,
                    provider: provider,
                    openAIKey: openAIAPIKey
                )
                let savedURL = try dataManager.saveVoiceFile(data: data, preferredName: newVoiceTitle)
                await MainActor.run {
                    isGeneratingVoice = false
                    voiceStatusMessage = "Đã lưu: \(savedURL.lastPathComponent)"
                    newVoiceTitle = ""
                    newVoiceText = ""
                    previewVoiceController.previewAudioFile(at: savedURL)
                }
            } catch {
                await MainActor.run {
                    isGeneratingVoice = false
                    voiceStatusMessage = "Lỗi: \(error.localizedDescription)"
                }
            }
        }
    }

    private func formatSpeed(_ speed: Double) -> String {
        if speed == floor(speed) {
            return String(format: "%.0fx", speed)
        } else if speed * 10 == floor(speed * 10) {
            return String(format: "%.1fx", speed)
        }
        return String(format: "%.2fx", speed)
    }
}
