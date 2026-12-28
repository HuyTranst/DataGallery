import SwiftUI
import AVFoundation

/// Trình xem ảnh và video toàn màn hình, hỗ trợ slideshow tự động chuyển ảnh kèm nhạc nền tùy chỉnh
struct MediaViewerView: View {
    @EnvironmentObject private var dataManager: DataManager
    @Environment(\.dismiss) private var dismiss

    @State private var items: [MediaItem]
    @State private var currentIndex: Int

    @State private var showControls: Bool = true
    @State private var isFullScreenFill: Bool = false
    @State private var showingMoveSheet: Bool = false
    @State private var showingDeleteConfirm: Bool = false
    @State private var showingExportDialog: Bool = false
    @State private var showingImageEditor: Bool = false
    @State private var showingMotionEditor: Bool = false
    @State private var isMotionPlaybackEnabled: Bool = true
    @State private var motionReloadToken: UUID = UUID()
    @State private var shareFileURL: URL?
    @State private var showingSavedSuccessAlert: Bool = false

    // Cài đặt trình chiếu ảnh (Slideshow) & Full ảnh mặc định
    @AppStorage("slideshowIntervalSeconds") private var slideshowInterval: Double = 3.0
    @AppStorage("defaultImageFullMode") private var defaultImageFullMode: Bool = false
    @AppStorage("selectedSlideshowMusicFilename") private var selectedSlideshowMusicFilename: String = ""
    @AppStorage("selectedMotionMusicFilename") private var selectedMotionMusicFilename: String = ""
    @AppStorage("selectedMotionMusicListJSON") private var selectedMotionMusicListJSON: String = "[]"
    @AppStorage("motionMusicEnabled") private var motionMusicEnabled: Bool = true
    @State private var isSlideshowRunning: Bool = false
    @State private var elapsedSinceLastSlide: Double = 0
    @State private var showingSlideshowSheet: Bool = false
    @State private var slideshowAudioPlayer: AVPlayer?
    @State private var slideshowAudioEndObserver: NSObjectProtocol?

    private let slideshowTimer = Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()

    init(items: [MediaItem], initialIndex: Int) {
        _items = State(initialValue: items)
        _currentIndex = State(initialValue: initialIndex)
    }

    private var currentItem: MediaItem? {
        guard currentIndex >= 0 && currentIndex < items.count else { return nil }
        return items[currentIndex]
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if items.isEmpty {
                Color.clear.onAppear { dismiss() }
            } else {
                TabView(selection: $currentIndex) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        Group {
                            switch item.type {
                            case .image:
                                if currentIndex == index && isMotionPlaybackEnabled && MotionPresetStore.hasPreset(for: item.url) {
                                    SavedPhotoMotionPlayerView(
                                        url: item.url,
                                        isActive: true,
                                        isFullScreenFill: isFullScreenFill
                                    ) {
                                        withAnimation(.easeInOut(duration: 0.2)) {
                                            showControls.toggle()
                                        }
                                    }
                                    .id("\(item.id)-\(motionReloadToken)")
                                } else {
                                    ZoomableImageView(
                                        url: item.url,
                                        isFullScreenFill: $isFullScreenFill
                                    ) {
                                        withAnimation(.easeInOut(duration: 0.2)) {
                                            showControls.toggle()
                                        }
                                    }
                                    .id("\(item.id)-\(motionReloadToken)")
                                }
                            case .video:
                                VideoPlayerView(
                                    url: item.url,
                                    isActive: currentIndex == index,
                                    showControls: $showControls,
                                    onVideoFinished: {
                                        advanceToNextVideo(from: index)
                                    }
                                )
                            }
                        }
                        .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .ignoresSafeArea()
                .onChange(of: currentIndex) { _ in
                    elapsedSinceLastSlide = 0
                    syncSlideshowMusic()
                }
                .onChange(of: isSlideshowRunning) { _ in
                    syncSlideshowMusic()
                }
            }

            // Thanh điều khiển phía trên + Biểu tượng nổi TikTok/Facebook/Instagram (ẩn hiện theo click màn hình)
            if showControls {
                FloatingSocialButton(albumName: currentItem?.albumName)
                    .environmentObject(dataManager)

                VStack {
                    topBar
                    Spacer()
                    if currentItem?.type == .image {
                        imageSlideshowBar
                    }
                }
            }
        }
        .statusBarHidden(!showControls)
        .onAppear {
            isFullScreenFill = defaultImageFullMode
        }
        .onDisappear {
            stopSlideshowMusic()
        }
        .onReceive(slideshowTimer) { _ in
            guard isSlideshowRunning, currentItem?.type == .image, items.count > 1 else {
                elapsedSinceLastSlide = 0
                return
            }
            elapsedSinceLastSlide += 0.2
            if elapsedSinceLastSlide >= slideshowInterval {
                elapsedSinceLastSlide = 0
                withAnimation(.easeInOut(duration: 0.35)) {
                    currentIndex = (currentIndex + 1) % items.count
                }
            }
        }
        .sheet(isPresented: $showingMoveSheet) {
            if let item = currentItem {
                MoveToAlbumSheet(itemsToMove: [item]) {
                    items.remove(at: currentIndex)
                    if items.isEmpty {
                        dismiss()
                    } else if currentIndex >= items.count {
                        currentIndex = items.count - 1
                    }
                }
                .environmentObject(dataManager)
            }
        }
        .sheet(isPresented: $showingSlideshowSheet) {
            SlideshowSettingsSheet(interval: $slideshowInterval)
        }
        .sheet(isPresented: $showingImageEditor) {
            if let item = currentItem, item.type == .image {
                ImageEditorView(item: item) { savedURL in
                    if let updated = dataManager.allItems.first(where: { $0.url == savedURL }) {
                        if let existingIdx = items.firstIndex(where: { $0.url == savedURL }) {
                            items[existingIdx] = updated
                            currentIndex = existingIdx
                        } else {
                            items.insert(updated, at: currentIndex + 1)
                            currentIndex = currentIndex + 1
                        }
                    }
                    motionReloadToken = UUID()
                }
                .environmentObject(dataManager)
            }
        }
        .fullScreenCover(isPresented: $showingMotionEditor) {
            if let item = currentItem, item.type == .image {
                PhotoMotionView(
                    item: item,
                    onExportedVideo: { exportedURL in
                        if let created = dataManager.allItems.first(where: { $0.url == exportedURL }) {
                            items.insert(created, at: currentIndex + 1)
                        }
                    },
                    onSavedMotion: {
                        isMotionPlaybackEnabled = true
                        motionReloadToken = UUID()
                    }
                )
                .environmentObject(dataManager)
            }
        }
        .sheet(isPresented: Binding(
            get: { shareFileURL != nil },
            set: { if !$0 { shareFileURL = nil } }
        )) {
            if let fileURL = shareFileURL {
                ShareSheet(items: [fileURL])
            }
        }
        .confirmationDialog(
            "Export \(currentItem?.type == .video ? "video" : "ảnh")",
            isPresented: $showingExportDialog,
            titleVisibility: .visible
        ) {
            Button("Lưu vào Bộ sưu tập iOS") {
                if let item = currentItem {
                    Task {
                        let ok = await dataManager.saveMediaToPhotosLibrary(item)
                        if ok {
                            showingSavedSuccessAlert = true
                        }
                    }
                }
            }
            Button("Chia sẻ / Lưu tệp...") {
                if let item = currentItem {
                    shareFileURL = item.url
                }
            }
            Button("Hủy", role: .cancel) {}
        } message: {
            Text("Bạn có muốn lưu vào Bộ sưu tập của iPhone không?")
        }
        .alert("Thành công", isPresented: $showingSavedSuccessAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Đã lưu vào Bộ sưu tập của iPhone.")
        }
        .confirmationDialog(
            "Xóa mục này?",
            isPresented: $showingDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Xóa khỏi thư mục data", role: .destructive) {
                if let item = currentItem {
                    dataManager.deleteItems([item])
                    items.remove(at: currentIndex)
                    if items.isEmpty {
                        dismiss()
                    } else if currentIndex >= items.count {
                        currentIndex = items.count - 1
                    }
                }
            }
            Button("Hủy", role: .cancel) {}
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                isSlideshowRunning = false
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(width: 38, height: 38)
                    .background(Color.black.opacity(0.55))
                    .clipShape(Circle())
            }

            Spacer()

            VStack(spacing: 2) {
                Text("\(currentIndex + 1) / \(items.count)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                if let item = currentItem {
                    Text(item.albumName ?? "Chưa phân loại")
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.75))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.55))
            .clipShape(Capsule())

            Spacer()

            Menu {
                if currentItem?.type == .image {
                    Button {
                        isSlideshowRunning = false
                        showingImageEditor = true
                    } label: {
                        Label("Edit (Làm nét / Tăng phân giải)", systemImage: "wand.and.stars")
                    }

                    Button {
                        isSlideshowRunning = false
                        showingMotionEditor = true
                    } label: {
                        Label("Motion (Chuyển động ảnh)", systemImage: "sparkles.tv")
                    }
                }

                Button {
                    isSlideshowRunning = false
                    showingExportDialog = true
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }

                Button {
                    isSlideshowRunning = false
                    showingMoveSheet = true
                } label: {
                    Label("Di chuyển sang Album", systemImage: "folder")
                }

                Button(role: .destructive) {
                    isSlideshowRunning = false
                    showingDeleteConfirm = true
                } label: {
                    Label("Xóa", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(width: 38, height: 38)
                    .background(Color.black.opacity(0.55))
                    .clipShape(Circle())
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private var imageSlideshowBar: some View {
        VStack(spacing: 8) {
            if isSlideshowRunning {
                ProgressView(value: min(elapsedSinceLastSlide, slideshowInterval), total: slideshowInterval)
                    .tint(.white)
                    .padding(.horizontal, 24)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    Button {
                        isSlideshowRunning.toggle()
                        elapsedSinceLastSlide = 0
                    } label: {
                        Image(systemName: isSlideshowRunning ? "pause.fill" : "play.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(isSlideshowRunning ? .black : .white)
                            .frame(width: 38, height: 34)
                            .background(isSlideshowRunning ? Color.white : Color.white.opacity(0.2))
                            .clipShape(Capsule())
                    }
                    .disabled(items.count <= 1)

                    Button {
                        showingSlideshowSheet = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "timer")
                            Text("\(Int(slideshowInterval)) giây")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.2))
                        .clipShape(Capsule())
                    }

                    Button {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            isFullScreenFill.toggle()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: isFullScreenFill
                                  ? "arrow.down.right.and.arrow.up.left"
                                  : "arrow.up.left.and.arrow.down.right")
                            Text("Full")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundColor(isFullScreenFill ? .black : .white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(isFullScreenFill ? Color.white : Color.white.opacity(0.2))
                        .clipShape(Capsule())
                    }

                    Button {
                        isSlideshowRunning = false
                        showingImageEditor = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "wand.and.stars")
                            Text("Edit")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.2))
                        .clipShape(Capsule())
                    }

                    Button {
                        isSlideshowRunning = false
                        showingMotionEditor = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "sparkles.tv")
                            Text("Motion")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.2))
                        .clipShape(Capsule())
                    }

                    if let item = currentItem, item.type == .image, MotionPresetStore.hasPreset(for: item.url) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isMotionPlaybackEnabled.toggle()
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: isMotionPlaybackEnabled ? "play.circle.fill" : "pause.circle")
                                Text(isMotionPlaybackEnabled ? "Motion: Bật" : "Motion: Tắt")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundColor(isMotionPlaybackEnabled ? .black : .white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(isMotionPlaybackEnabled ? Color.cyan : Color.white.opacity(0.2))
                            .clipShape(Capsule())
                        }

                        if hasConfiguredMotionMusic {
                            Button {
                                motionMusicEnabled.toggle()
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: motionMusicEnabled ? "music.note" : "speaker.slash.fill")
                                    Text(motionMusicEnabled ? "Nhạc: Bật" : "Nhạc: Tắt")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .foregroundColor(motionMusicEnabled ? .black : .white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(motionMusicEnabled ? Color.yellow : Color.white.opacity(0.2))
                                .clipShape(Capsule())
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.black.opacity(0.65))
            .clipShape(Capsule())
            .padding(.horizontal, 12)
        }
        .padding(.bottom, 26)
    }
    private var hasConfiguredMotionMusic: Bool {
        if !selectedMotionMusicFilename.isEmpty { return true }
        if let data = selectedMotionMusicListJSON.data(using: .utf8),
           let arr = try? JSONDecoder().decode([String].self, from: data) {
            return !arr.isEmpty
        }
        return false
    }

    private func advanceToNextVideo(from index: Int) {
        guard items.count > 1 else { return }
        for offset in 1..<items.count {
            let candidateIndex = (index + offset) % items.count
            if items[candidateIndex].type == .video {
                withAnimation(.easeInOut(duration: 0.25)) {
                    currentIndex = candidateIndex
                }
                return
            }
        }
    }

    private func syncSlideshowMusic() {
        guard isSlideshowRunning,
              currentItem?.type == .image,
              !selectedSlideshowMusicFilename.isEmpty else {
            stopSlideshowMusic()
            return
        }

        let musicURL = dataManager.musicDirectoryURL.appendingPathComponent(selectedSlideshowMusicFilename)
        guard FileManager.default.fileExists(atPath: musicURL.path) else {
            stopSlideshowMusic()
            return
        }

        if let existing = slideshowAudioPlayer {
            existing.play()
            return
        }

        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)

        let item = AVPlayerItem(url: musicURL)
        let player = AVPlayer(playerItem: item)
        slideshowAudioEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { _ in
            player.seek(to: .zero) { _ in
                if self.isSlideshowRunning && self.currentItem?.type == .image {
                    player.play()
                }
            }
        }
        slideshowAudioPlayer = player
        player.play()
    }

    private func stopSlideshowMusic() {
        slideshowAudioPlayer?.pause()
        if let obs = slideshowAudioEndObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        slideshowAudioEndObserver = nil
        slideshowAudioPlayer = nil
    }
}

/// Sheet chỉnh số giây tự động chuyển sang ảnh kế tiếp
private struct SlideshowSettingsSheet: View {
    @Binding var interval: Double
    @Environment(\.dismiss) private var dismiss

    private let presets: [Double] = [1, 2, 3, 5, 10, 15, 30, 60]

    var body: some View {
        NavigationView {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Thời gian chuyển ảnh")
                            Spacer()
                            Text("\(Int(interval)) giây")
                                .font(.headline)
                                .foregroundColor(.blue)
                        }

                        Slider(value: $interval, in: 1...60, step: 1)

                        Stepper("Tăng / Giảm từng giây", value: $interval, in: 1...60, step: 1)
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Tùy chỉnh")
                }

                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 10)], spacing: 10) {
                        ForEach(presets, id: \.self) { sec in
                            Button {
                                interval = sec
                            } label: {
                                Text("\(Int(sec))s")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(Int(interval) == Int(sec) ? Color.blue : Color(.secondarySystemBackground))
                                    .foregroundColor(Int(interval) == Int(sec) ? .white : .primary)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Chọn nhanh")
                }
            }
            .navigationTitle("Thời gian chuyển ảnh")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Xong") { dismiss() }
                }
            }
        }
    }
}
