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
    @AppStorage("duckedVideoVolume") private var duckedVideoVolume: Double = 0.6
    @AppStorage("overlayAudioVolume") private var overlayAudioVolume: Double = 1.0
    @AppStorage("gridColumnCount") private var gridColumnCount: Int = 3
    @AppStorage("selectedReverseMusicFilename") private var selectedReverseMusicFilename: String = ""
    @AppStorage("selectedSlideshowMusicFilename") private var selectedSlideshowMusicFilename: String = ""
    @AppStorage("selectedMotionMusicFilename") private var selectedMotionMusicFilename: String = ""
    @AppStorage("selectedMotionMusicListJSON") private var selectedMotionMusicListJSON: String = "[]"
    @AppStorage("motionMusicEnabled") private var motionMusicEnabled: Bool = true
    @AppStorage("selectedAIVoiceFilename") private var selectedAIVoiceFilename: String = "__all__"
    @AppStorage("aiVoiceProvider") private var aiVoiceProviderRaw: String = AIVoiceProvider.edgeHoaiMy.rawValue
    @AppStorage("openAIAPIKey") private var openAIAPIKey: String = ""
    @AppStorage("geminiAPIKey") private var geminiAPIKey: String = ""
    @AppStorage("customPasscodeResult") private var customPasscodeResult: String = ""
    @AppStorage("autoLockTimeoutSeconds") private var autoLockTimeoutSeconds: Int = 0

    @State private var showingAudioPicker = false
    @State private var showingVoiceFilePicker = false
    @State private var showingDuplicateFinder = false
    @State private var showingWiFiTransfer = false
    @State private var showingConvertAllPNGConfirm = false
    @State private var isConvertingAllPNG = false
    @State private var convertAllPNGResultMessage: String?
    @State private var newVoiceTitle: String = ""
    @State private var newVoiceText: String = ""
    @State private var isGeneratingVoice: Bool = false
    @State private var voiceStatusMessage: String?
    @State private var musicStatusMessage: String?
    @State private var openAIKeyDraft: String = ""
    @State private var geminiKeyDraft: String = ""
    @State private var keySavedNotice: String?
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

                    Picker("Nhạc nền khi Tự chuyển ảnh", selection: $selectedSlideshowMusicFilename) {
                        Text("Không phát nhạc").tag("")
                        ForEach(dataManager.musicFiles, id: \.self) { fileURL in
                            Text(fileURL.lastPathComponent).tag(fileURL.lastPathComponent)
                        }
                    }

                    Picker("Nhạc nền cho Motion", selection: $selectedMotionMusicFilename) {
                        Text("Không phát nhạc").tag("")
                        ForEach(dataManager.musicFiles, id: \.self) { fileURL in
                            Text(fileURL.lastPathComponent).tag(fileURL.lastPathComponent)
                        }
                    }

                    NavigationLink {
                        MotionRandomMusicPickerView(
                            musicFiles: dataManager.musicFiles,
                            selectedListJSON: $selectedMotionMusicListJSON
                        )
                    } label: {
                        HStack {
                            Text("Nhạc Random Motion (tối đa 10)")
                            Spacer()
                            Text("\(decodedRandomMusicCount)/10 bài")
                                .foregroundColor(.secondary)
                        }
                    }

                    Toggle("Bật nhạc mặc định cho Motion", isOn: $motionMusicEnabled)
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

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Âm thanh gốc khi phát kèm giọng AI / nhạc")
                            Spacer()
                            Text("\(Int((duckedVideoVolume * 100).rounded()))%")
                                .foregroundColor(.blue)
                                .fontWeight(.semibold)
                        }
                        Slider(value: $duckedVideoVolume, in: 0...1.0, step: 0.05)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Âm thanh giọng nói AI / nhạc phát kèm")
                            Spacer()
                            Text("\(Int((overlayAudioVolume * 100).rounded()))%")
                                .foregroundColor(.blue)
                                .fontWeight(.semibold)
                        }
                        Slider(value: $overlayAudioVolume, in: 0...1.0, step: 0.05)
                    }
                } header: {
                    Text("Trình phát Video")
                } footer: {
                    Text("Khi video không phát kèm giọng nói AI hoặc nhạc, âm thanh gốc tự động phát ở mức 100%.")
                }

                // 3. Nhạc nền từ Documents/data/music khi bật Tua ngược
                Section {
                    Button {
                        showingAudioPicker = true
                    } label: {
                        Label("Thêm file nhạc vào data/music", systemImage: "music.note.list")
                    }

                    if let musicStatusMessage {
                        Text(musicStatusMessage)
                            .font(.caption)
                            .foregroundColor(.green)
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
                        VStack(alignment: .leading, spacing: 8) {
                            SecureField("Nhập OpenAI API Key (sk-...)", text: $openAIKeyDraft)
                            HStack {
                                Button {
                                    openAIAPIKey = openAIKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                                    keySavedNotice = "Đã lưu OpenAI API Key!"
                                } label: {
                                    Text("Lưu OpenAI Key")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.borderedProminent)

                                if !openAIAPIKey.isEmpty {
                                    Label("Đã lưu", systemImage: "checkmark.circle.fill")
                                        .font(.caption)
                                        .foregroundColor(.green)
                                }
                            }
                        }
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

                // 5. Dọn dẹp & Chuyển file qua Wi-Fi
                Section {
                    Button {
                        showingWiFiTransfer = true
                    } label: {
                        Label("Mở Server Wi-Fi (Chuyển từ máy tính)", systemImage: "wifi")
                    }

                    Button {
                        showingDuplicateFinder = true
                    } label: {
                        Label("Quét & Xóa file trùng lặp trong data", systemImage: "doc.on.doc")
                    }

                    Button {
                        showingConvertAllPNGConfirm = true
                    } label: {
                        HStack {
                            Label("Quét toàn bộ Album & Chuyển PNG → JPG", systemImage: "photo.on.rectangle.angled")
                            if isConvertingAllPNG {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isConvertingAllPNG)
                } header: {
                    Text("Kết nối & Quản lý dung lượng")
                } footer: {
                    Text("Server Wi-Fi cho phép gửi ảnh/video từ trình duyệt máy tính vào Album qua mạng nội bộ (giống AirDroid).")
                }

                // 6. Gemini AI Key & OpenAI Key (tùy chọn)
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        SecureField("Nhập Gemini API Key (AIza...)", text: $geminiKeyDraft)
                        HStack {
                            Button {
                                geminiAPIKey = geminiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                                keySavedNotice = "Đã lưu Gemini API Key!"
                            } label: {
                                Text("Lưu Gemini Key")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.borderedProminent)

                            if !geminiAPIKey.isEmpty {
                                Label("Đã lưu", systemImage: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundColor(.green)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        SecureField("Nhập OpenAI API Key (sk-...)", text: $openAIKeyDraft)
                        HStack {
                            Button {
                                openAIAPIKey = openAIKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                                keySavedNotice = "Đã lưu OpenAI API Key!"
                            } label: {
                                Text("Lưu OpenAI Key")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.borderedProminent)

                            if !openAIAPIKey.isEmpty {
                                Label("Đã lưu", systemImage: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundColor(.green)
                            }
                        }
                    }

                    if let keySavedNotice {
                        Text(keySavedNotice)
                            .font(.caption)
                            .foregroundColor(.green)
                    }
                } header: {
                    Text("API Key AI (Tùy chọn)")
                } footer: {
                    Text("Nhấn nút Lưu sau khi dán API Key. Gemini Key dùng cho nút Gemini AI khi chỉnh ảnh; OpenAI Key dùng cho giọng nói AI Nova/Shimmer.")
                }

                // 7. Bảo vệ ứng dụng bằng mã kết quả trên Máy tính & Tự khóa sau thời gian
                Section {
                    Picker("Tự khóa sau thời gian", selection: $autoLockTimeoutSeconds) {
                        Text("Khóa ngay khi chuyển ứng dụng").tag(0)
                        Text("Sau 5 giây").tag(5)
                        Text("Sau 10 giây").tag(10)
                        Text("Sau 30 giây").tag(30)
                        Text("Sau 1 phút").tag(60)
                        Text("Sau 3 phút").tag(180)
                        Text("Sau 5 phút").tag(300)
                    }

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
                    let count = dataManager.importMusicFiles(from: urls)
                    if count > 0 {
                        musicStatusMessage = "Đã thêm \(count) file nhạc vào data/music."
                    }
                }
            }
            .sheet(isPresented: $showingVoiceFilePicker) {
                AudioPicker { urls in
                    let count = dataManager.importVoiceFiles(from: urls)
                    if count > 0 {
                        voiceStatusMessage = "Đã thêm \(count) file giọng nói vào data/voices."
                    }
                }
            }
            .sheet(isPresented: $showingDuplicateFinder) {
                DuplicateFinderView()
                    .environmentObject(dataManager)
            }
            .sheet(isPresented: $showingWiFiTransfer) {
                WiFiTransferView()
                    .environmentObject(dataManager)
            }
            .confirmationDialog(
                "Chuyển toàn bộ PNG sang JPG?",
                isPresented: $showingConvertAllPNGConfirm,
                titleVisibility: .visible
            ) {
                Button("Quét & Chuyển tất cả sang JPG (Xóa PNG gốc)", role: .destructive) {
                    isConvertingAllPNG = true
                    Task {
                        let count = await dataManager.convertAllPNGToJPGInAllAlbums()
                        isConvertingAllPNG = false
                        convertAllPNGResultMessage = count > 0
                            ? "Đã chuyển thành công \(count) ảnh PNG sang JPG trên toàn bộ các Album và xóa file PNG gốc."
                            : "Không tìm thấy file PNG nào trong toàn bộ dữ liệu."
                    }
                }
                Button("Hủy", role: .cancel) {}
            } message: {
                Text("Hệ thống sẽ quét toàn bộ các Album trong data, chuyển mọi ảnh .png sang .jpg và xóa file .png gốc để tiết kiệm dung lượng.")
            }
            .alert("Chuyển đổi hoàn tất", isPresented: Binding(
                get: { convertAllPNGResultMessage != nil },
                set: { if !$0 { convertAllPNGResultMessage = nil } }
            )) {
                Button("OK", role: .cancel) { convertAllPNGResultMessage = nil }
            } message: {
                Text(convertAllPNGResultMessage ?? "")
            }
            .onAppear {
                dataManager.reloadData()
                openAIKeyDraft = openAIAPIKey
                geminiKeyDraft = geminiAPIKey
            }
            .onDisappear {
                previewVoiceController.stop()
            }
        }
    }

    private func generateAndSaveAIVoice() {
        let provider = AIVoiceProvider(rawValue: aiVoiceProviderRaw) ?? .edgeHoaiMy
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

    private var decodedRandomMusicCount: Int {
        guard let data = selectedMotionMusicListJSON.data(using: .utf8),
              let arr = try? JSONDecoder().decode([String].self, from: data) else {
            return 0
        }
        return arr.count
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

/// Màn hình chọn tối đa 10 bản nhạc để phát ngẫu nhiên (Random) trong Motion
private struct MotionRandomMusicPickerView: View {
    let musicFiles: [URL]
    @Binding var selectedListJSON: String
    @State private var selectedNames: [String] = []

    var body: some View {
        List {
            if musicFiles.isEmpty {
                Text("Chưa có file nhạc nào. Hãy thêm file nhạc trong Cài đặt hoặc dùng nút Extract Music khi xem video.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                Section {
                    ForEach(musicFiles, id: \.self) { fileURL in
                        let name = fileURL.lastPathComponent
                        let isSelected = selectedNames.contains(name)
                        Button {
                            toggleTrack(name)
                        } label: {
                            HStack {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(isSelected ? .blue : .secondary)
                                Text(name)
                                    .foregroundColor(.primary)
                                    .lineLimit(1)
                            }
                        }
                        .disabled(!isSelected && selectedNames.count >= 10)
                    }
                } header: {
                    Text("Đã chọn \(selectedNames.count) / 10 bản nhạc")
                } footer: {
                    Text("Khi phát Motion, ứng dụng sẽ tự động chọn ngẫu nhiên trong danh sách này để không bị lặp lại 1 bài.")
                }

                if !selectedNames.isEmpty {
                    Section {
                        Button("Bỏ chọn tất cả", role: .destructive) {
                            selectedNames.removeAll()
                            saveList()
                        }
                    }
                }
            }
        }
        .navigationTitle("Nhạc Random Motion")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if let data = selectedListJSON.data(using: .utf8),
               let arr = try? JSONDecoder().decode([String].self, from: data) {
                selectedNames = Array(arr.prefix(10))
            }
        }
    }

    private func toggleTrack(_ name: String) {
        if let idx = selectedNames.firstIndex(of: name) {
            selectedNames.remove(at: idx)
        } else if selectedNames.count < 10 {
            selectedNames.append(name)
        }
        saveList()
    }

    private func saveList() {
        if let data = try? JSONEncoder().encode(selectedNames),
           let str = String(data: data, encoding: .utf8) {
            selectedListJSON = str
        }
    }
}
