import SwiftUI
import AVFoundation

/// Thanh trượt tùy chỉnh dùng `.highPriorityGesture(DragGesture(minimumDistance: 0))`
/// để chạm hoặc kéo mượt mà ngay bên trong TabView(.page) mà không bị cướp cử chỉ vuốt trang.
private struct InteractiveTouchSlider: View {
    @Binding var value: Double
    var tintColor: Color

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let clamped = min(max(value, 0), 1)
            let thumbSize: CGFloat = 22
            let trackHeight: CGFloat = 5
            let usableWidth = max(1, width - thumbSize)
            let xPos = CGFloat(clamped) * usableWidth

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.28))
                    .frame(height: trackHeight)

                Capsule()
                    .fill(tintColor)
                    .frame(width: max(trackHeight, xPos + thumbSize * 0.5), height: trackHeight)

                Circle()
                    .fill(tintColor)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .frame(width: thumbSize, height: thumbSize)
                    .offset(x: xPos)
            }
            .frame(height: geo.size.height)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let ratio = (gesture.location.x - thumbSize * 0.5) / usableWidth
                        value = min(max(Double(ratio), 0.0), 1.0)
                    }
            )
        }
        .frame(height: 32)
    }
}

/// Lớp UIView bọc AVPlayerLayer để hiển thị video bung rộng theo đúng tỷ lệ gốc
private final class PlayerLayerContainerView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

/// UIScrollView hỗ trợ phóng to 2 ngón tay, kéo xem và giữ cố định vị trí zoom kể cả khi tua ngược/lặp
private final class ZoomableVideoScrollView: UIScrollView {
    let videoView = PlayerLayerContainerView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        videoView.backgroundColor = .clear
        videoView.playerLayer.videoGravity = .resizeAspect
        addSubview(videoView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if zoomScale == 1.0, bounds.size != .zero {
            videoView.frame = bounds
            contentSize = bounds.size
        }
    }
}

private struct AVPlayerSurfaceView: UIViewRepresentable {
    let player: AVPlayer
    let url: URL
    let isFullScreenFill: Bool
    var onSingleTap: () -> Void

    func makeUIView(context: Context) -> ZoomableVideoScrollView {
        let scrollView = ZoomableVideoScrollView()
        scrollView.delegate = context.coordinator
        scrollView.maximumZoomScale = 5.0
        scrollView.minimumZoomScale = 1.0
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.bouncesZoom = true
        scrollView.backgroundColor = .clear
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.videoView.playerLayer.player = player

        context.coordinator.videoView = scrollView.videoView
        context.coordinator.scrollView = scrollView

        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleDoubleTap(_:))
        )
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        let singleTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleSingleTap)
        )
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        scrollView.addGestureRecognizer(singleTap)

        return scrollView
    }

    func updateUIView(_ uiView: ZoomableVideoScrollView, context: Context) {
        if uiView.videoView.playerLayer.player !== player {
            uiView.videoView.playerLayer.player = player
        }
        let targetGravity: AVLayerVideoGravity = isFullScreenFill ? .resizeAspectFill : .resizeAspect
        if uiView.videoView.playerLayer.videoGravity != targetGravity {
            uiView.videoView.playerLayer.videoGravity = targetGravity
        }
        if context.coordinator.currentURL != url {
            context.coordinator.currentURL = url
            uiView.setZoomScale(1.0, animated: false)
        }
        context.coordinator.onSingleTap = onSingleTap
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(url: url, onSingleTap: onSingleTap)
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var currentURL: URL
        var onSingleTap: () -> Void
        weak var videoView: PlayerLayerContainerView?
        weak var scrollView: ZoomableVideoScrollView?

        init(url: URL, onSingleTap: @escaping () -> Void) {
            self.currentURL = url
            self.onSingleTap = onSingleTap
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            videoView
        }

        @objc func handleSingleTap() {
            onSingleTap()
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView else { return }
            if scrollView.zoomScale > 1.05 {
                scrollView.setZoomScale(1.0, animated: true)
            } else {
                let point = gesture.location(in: videoView)
                let zoomScale: CGFloat = 2.5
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
    }
}

/// Trình phát video tùy chỉnh: bung rộng hết màn hình theo tỷ lệ gốc, chỉnh tốc độ, vòng lặp và tua ngược kèm âm thanh
struct VideoPlayerView: View {
    let url: URL
    let isActive: Bool
    @Binding var showControls: Bool
    var onVideoFinished: (() -> Void)? = nil

    @AppStorage("defaultVideoSpeed") private var defaultVideoSpeed: Double = 1.0
    @AppStorage("defaultVideoLoop") private var defaultVideoLoop: Bool = true
    @AppStorage("defaultVideoReverseLoop") private var defaultVideoReverseLoop: Bool = false
    @AppStorage("defaultAutoPlayNextVideo") private var defaultAutoPlayNextVideo: Bool = false
    @AppStorage("selectedReverseMusicFilename") private var selectedReverseMusicFilename: String = ""
    @AppStorage("selectedAIVoiceFilename") private var selectedAIVoiceFilename: String = "__all__"
    @AppStorage("videoVoiceText") private var videoVoiceText: String = ""
    @AppStorage("videoVoiceEnabled") private var videoVoiceEnabled: Bool = false
    @AppStorage("duckedVideoVolume") private var duckedVideoVolume: Double = 0.6
    @AppStorage("overlayAudioVolume") private var overlayAudioVolume: Double = 1.0

    @EnvironmentObject private var dataManager: DataManager
    @StateObject private var voiceController = VoiceOverlayController()
    @State private var showingVoiceSheet: Bool = false
    @State private var showVolumeMixer: Bool = false
    @State private var sessionVideoVolume: Double = 1.0
    @State private var didManuallyAdjustVideoVolume: Bool = false
    @State private var savedPictureBannerText: String?

    @State private var player: AVPlayer?
    @State private var audioPlayer: AVPlayer?
    @State private var audioEndObserver: NSObjectProtocol?
    @State private var currentAudioSourceURL: URL?

    @State private var isPlaying: Bool = false
    @State private var isFullScreenFill: Bool = false
    @State private var isLooping: Bool = true
    @State private var isReverseLoopEnabled: Bool = false
    @State private var isAutoPlayNext: Bool = false
    @State private var isReversing: Bool = false
    @State private var playbackSpeed: Float = 1.0

    @State private var currentTime: Double = 0
    @State private var duration: Double = 1
    @State private var isScrubbing: Bool = false
    @State private var timeObserver: Any?
    @State private var endObserver: NSObjectProtocol?

    // Bộ điều khiển tua ngược mượt mà theo chuẩn smooth-seek
    @State private var reverseTimer: Timer?
    @State private var isSeekInProgress: Bool = false
    @State private var pendingReverseTime: Double?

    private let availableSpeeds: [Float] = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0]

    private var hasOverlayAudio: Bool {
        let hasVoiceSource = !selectedVoiceURLs.isEmpty || !videoVoiceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let voiceActive = videoVoiceEnabled && hasVoiceSource
        let customMusicActive = isReverseLoopEnabled && (customMusicURL != nil)
        return voiceActive || customMusicActive
    }

    private var customMusicURL: URL? {
        guard !selectedReverseMusicFilename.isEmpty else { return nil }
        let fileURL = DataManager.shared.musicDirectoryURL.appendingPathComponent(selectedReverseMusicFilename)
        return FileManager.default.fileExists(atPath: fileURL.path) ? fileURL : nil
    }

    var body: some View {
        ZStack {
            if let player {
                AVPlayerSurfaceView(player: player, url: url, isFullScreenFill: isFullScreenFill) {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showControls.toggle()
                    }
                }
                .ignoresSafeArea()
            } else {
                ProgressView()
                    .tint(.white)
            }

            if showControls {
                VStack {
                    if isReversing {
                        HStack(spacing: 6) {
                            Image(systemName: "backward.fill")
                                .font(.caption)
                            Text("Đang tua ngược")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.6))
                        .clipShape(Capsule())
                        .padding(.top, 64)
                    }

                    Spacer()

                    // Chỉ hiện nút Pause tròn ở giữa khi đang phát; khi tạm dừng sẽ ẩn đi để không che hình
                    if isPlaying {
                        Button {
                            togglePlayPause()
                        } label: {
                            Image(systemName: "pause.circle.fill")
                                .font(.system(size: 62))
                                .foregroundColor(.white.opacity(0.92))
                                .shadow(color: .black.opacity(0.45), radius: 8)
                        }
                    }

                    Spacer()

                    if let banner = savedPictureBannerText {
                        Text(banner)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.green.opacity(0.85))
                            .clipShape(Capsule())
                            .padding(.bottom, 6)
                            .transition(.opacity)
                    }

                    // Bảng 2 thanh trượt âm lượng (âm thanh gốc video & giọng nói AI / nhạc phát kèm)
                    if showVolumeMixer {
                        volumeMixerPanel
                            .padding(.horizontal, 16)
                            .padding(.bottom, 8)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    // Thanh điều khiển video phía dưới
                    videoControlBar
                        .padding(.horizontal, 16)
                        .padding(.bottom, 28)
                }
            }
            // Nút Extract (Lưu Picture) gọn chỉ còn icon tải xuống ở góc trên phải, ngay dưới dấu ... khi video đang dừng
            if showControls && !isPlaying {
                VStack {
                    HStack {
                        Spacer()
                        Button {
                            captureAndSaveCurrentFrame()
                        } label: {
                            Image(systemName: "arrow.down.to.line")
                                .font(.headline.weight(.semibold))
                                .foregroundColor(.white)
                                .frame(width: 38, height: 38)
                                .background(Color.black.opacity(0.55))
                                .clipShape(Circle())
                                .shadow(color: .black.opacity(0.4), radius: 4)
                        }
                        .padding(.trailing, 16)
                        .padding(.top, 60)
                    }
                    Spacer()
                }
            }
        }
        .onAppear {
            playbackSpeed = Float(defaultVideoSpeed)
            isLooping = defaultVideoLoop
            isReverseLoopEnabled = defaultVideoReverseLoop
            isAutoPlayNext = defaultAutoPlayNextVideo
            if isReverseLoopEnabled {
                isLooping = true
                isAutoPlayNext = false
            } else if isAutoPlayNext {
                isLooping = false
            }
            didManuallyAdjustVideoVolume = false
            sessionVideoVolume = hasOverlayAudio ? duckedVideoVolume : 1.0
            voiceController.setVolume(Float(overlayAudioVolume))
            setupPlayer()
        }
        .onChange(of: sessionVideoVolume) { _ in
            syncAudioState()
        }
        .onChange(of: duckedVideoVolume) { newVal in
            if !didManuallyAdjustVideoVolume && hasOverlayAudio {
                sessionVideoVolume = newVal
            }
        }
        .onChange(of: overlayAudioVolume) { newVol in
            audioPlayer?.volume = Float(newVol)
            voiceController.setVolume(Float(newVol))
            syncAudioState()
        }
        .onDisappear {
            cleanupPlayer()
        }
        .onChange(of: isActive) { active in
            if !active {
                pause()
            } else {
                play()
            }
        }
        .onChange(of: isPlaying) { playing in
            if !playing {
                voiceController.stop()
            }
        }
        .onChange(of: url) { _ in
            cleanupPlayer()
            setupPlayer()
        }
        .onChange(of: selectedReverseMusicFilename) { _ in
            syncAudioState()
        }
        .onChange(of: videoVoiceEnabled) { _ in
            syncVoiceState()
            syncAudioState()
        }
        .onChange(of: videoVoiceText) { _ in
            syncVoiceState()
            syncAudioState()
        }
        .onChange(of: selectedAIVoiceFilename) { _ in
            syncVoiceState()
            syncAudioState()
        }
        .sheet(isPresented: $showingVoiceSheet) {
            VoiceTextEditorSheet(
                voiceText: $videoVoiceText,
                isVoiceEnabled: $videoVoiceEnabled,
                selectedAIVoiceFilename: $selectedAIVoiceFilename,
                voiceFiles: dataManager.voiceFiles,
                onPreviewText: { text in
                    voiceController.previewSpeak(text: text)
                },
                onPreviewFile: { url in
                    voiceController.previewAudioFile(at: url)
                },
                onStopPreview: {
                    voiceController.stop()
                }
            )
        }
    }

    private var videoControlBar: some View {
        VStack(spacing: 10) {
            // Thanh tua thời gian
            HStack(spacing: 10) {
                Text(ThumbnailCache.formatDuration(currentTime))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.white)

                Slider(
                    value: Binding(
                        get: { currentTime },
                        set: { newVal in
                            stopReverseTimer()
                            isReversing = false
                            currentTime = newVal
                            let target = CMTime(seconds: newVal, preferredTimescale: 600)
                            player?.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
                            syncAudioState()
                        }
                    ),
                    in: 0...max(duration, 0.1),
                    onEditingChanged: { editing in
                        isScrubbing = editing
                    }
                )
                .tint(.white)

                Text(ThumbnailCache.formatDuration(duration))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.white)
            }

            // Hàng nút chức năng: Play/Pause, Tốc độ phát, Vòng lặp, Tua ngược, Âm thanh
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    Button {
                        togglePlayPause()
                    } label: {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3)
                            .foregroundColor(.white)
                            .frame(width: 34, height: 34)
                    }

                    // Nút Full bung rộng video hết màn hình (giống bên xem ảnh)
                    Button {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            isFullScreenFill.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isFullScreenFill
                                  ? "arrow.down.right.and.arrow.up.left"
                                  : "arrow.up.left.and.arrow.down.right")
                            Text("Full")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundColor(isFullScreenFill ? .black : .white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(isFullScreenFill ? Color.white : Color.white.opacity(0.18))
                        .clipShape(Capsule())
                    }

                    // Chọn tốc độ phát
                    Menu {
                        ForEach(availableSpeeds, id: \.self) { speed in
                            Button {
                                setSpeed(speed)
                            } label: {
                                HStack {
                                    Text(formatSpeed(speed))
                                    if abs(playbackSpeed - speed) < 0.01 {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "gauge.medium")
                            Text(formatSpeed(playbackSpeed))
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.18))
                        .clipShape(Capsule())
                    }

                    // Tách nhạc (Extract Music) lưu vào kho nhạc
                    Button {
                        extractMusicFromVideo()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "music.note.list")
                            Text("Extract Music")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.18))
                        .clipShape(Capsule())
                    }

                    // Bật/Tắt vòng lặp thường
                    Button {
                        isLooping.toggle()
                        if isLooping {
                            isAutoPlayNext = false
                        } else {
                            isReverseLoopEnabled = false
                            if isReversing {
                                stopReverseTimer()
                                isReversing = false
                            }
                        }
                        syncAudioState()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isLooping ? "repeat.1" : "repeat")
                            Text(isLooping ? "Lặp: Bật" : "Lặp: Tắt")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundColor(isLooping && !isReverseLoopEnabled ? .black : .white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(isLooping && !isReverseLoopEnabled ? Color.white : Color.white.opacity(0.18))
                        .clipShape(Capsule())
                    }

                    // Bật/Tắt vòng lặp tua ngược mượt mà (Ping-Pong)
                    Button {
                        isReverseLoopEnabled.toggle()
                        if isReverseLoopEnabled {
                            isLooping = true
                            isAutoPlayNext = false
                        } else if isReversing {
                            stopReverseTimer()
                            isReversing = false
                            if isPlaying {
                                player?.playImmediately(atRate: playbackSpeed)
                            }
                        }
                        syncAudioState()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.left.arrow.right")
                            Text("Tua ngược")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundColor(isReverseLoopEnabled ? .black : .white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(isReverseLoopEnabled ? Color.white : Color.white.opacity(0.18))
                        .clipShape(Capsule())
                    }

                    // Bật/Tắt phát tiếp video tiếp theo (chỉ chạy khi không chọn Tua ngược)
                    Button {
                        isAutoPlayNext.toggle()
                        if isAutoPlayNext {
                            isReverseLoopEnabled = false
                            isLooping = false
                            if isReversing {
                                stopReverseTimer()
                                isReversing = false
                                if isPlaying {
                                    player?.playImmediately(atRate: playbackSpeed)
                                }
                            }
                        }
                        syncAudioState()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "forward.end.fill")
                            Text("Phát tiếp")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundColor(isAutoPlayNext ? .black : .white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(isAutoPlayNext ? Color.white : Color.white.opacity(0.18))
                        .clipShape(Capsule())
                    }

                    // Nút thêm giọng nói đọc văn bản / giọng AI (phát ngẫu nhiên song song với nhạc)
                    let voiceHasSource = !selectedVoiceURLs.isEmpty || !videoVoiceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    Button {
                        showingVoiceSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: videoVoiceEnabled && voiceHasSource ? "waveform" : "text.bubble")
                            Text("Giọng nói")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundColor(videoVoiceEnabled && voiceHasSource ? .black : .white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(videoVoiceEnabled && voiceHasSource ? Color.white : Color.white.opacity(0.18))
                        .clipShape(Capsule())
                    }

                    // Mở/đóng bảng 2 thanh trượt âm lượng (loa)
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showVolumeMixer.toggle()
                        }
                    } label: {
                        let allMuted = sessionVideoVolume <= 0.01 && overlayAudioVolume <= 0.01
                        Image(systemName: allMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.title3)
                            .foregroundColor(showVolumeMixer ? .black : .white)
                            .frame(width: 34, height: 34)
                            .background(showVolumeMixer ? Color.white : Color.clear)
                            .clipShape(Circle())
                    }
                }
            }
        }
        .padding(14)
        .background(Color.black.opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var volumeMixerPanel: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Button {
                    didManuallyAdjustVideoVolume = true
                    sessionVideoVolume = (sessionVideoVolume <= 0.01) ? (hasOverlayAudio ? duckedVideoVolume : 1.0) : 0.0
                } label: {
                    Image(systemName: sessionVideoVolume <= 0.01 ? "speaker.slash.fill" : "film")
                        .foregroundColor(.white)
                        .frame(width: 24)
                }
                Text("Âm thanh video")
                    .font(.caption.weight(.medium))
                    .foregroundColor(.white)
                    .frame(width: 102, alignment: .leading)
                InteractiveTouchSlider(
                    value: Binding(
                        get: { sessionVideoVolume },
                        set: { newVal in
                            didManuallyAdjustVideoVolume = true
                            sessionVideoVolume = newVal
                        }
                    ),
                    tintColor: .white
                )
                Text("\(Int((sessionVideoVolume * 100).rounded()))%")
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(.white.opacity(0.85))
                    .frame(width: 36, alignment: .trailing)
            }

            HStack(spacing: 10) {
                Button {
                    overlayAudioVolume = (overlayAudioVolume <= 0.01) ? 1.0 : 0.0
                } label: {
                    Image(systemName: overlayAudioVolume <= 0.01 ? "speaker.slash.fill" : "waveform")
                        .foregroundColor(.yellow)
                        .frame(width: 24)
                }
                Text("Giọng AI / Nhạc")
                    .font(.caption.weight(.medium))
                    .foregroundColor(.white)
                    .frame(width: 102, alignment: .leading)
                InteractiveTouchSlider(value: $overlayAudioVolume, tintColor: .yellow)
                Text("\(Int((overlayAudioVolume * 100).rounded()))%")
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(.white.opacity(0.85))
                    .frame(width: 36, alignment: .trailing)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color.black.opacity(0.82))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func setupPlayer() {
        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        let avPlayer = AVPlayer(playerItem: item)
        self.player = avPlayer

        Task {
            if let cmDuration = try? await asset.load(.duration) {
                let seconds = CMTimeGetSeconds(cmDuration)
                if seconds.isFinite && seconds > 0 {
                    await MainActor.run {
                        self.duration = seconds
                    }
                }
            }
        }

        let interval = CMTime(seconds: 0.1, preferredTimescale: 600)
        timeObserver = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
            guard !isScrubbing, !isReversing else { return }
            let sec = CMTimeGetSeconds(time)
            if sec.isFinite {
                currentTime = sec
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { _ in
            if isReverseLoopEnabled {
                startReversePlayback()
            } else if isAutoPlayNext {
                isPlaying = false
                syncAudioState()
                voiceController.stop()
                onVideoFinished?()
            } else if isLooping {
                avPlayer.seek(to: .zero) { _ in
                    avPlayer.playImmediately(atRate: playbackSpeed)
                    isPlaying = true
                    syncAudioState()
                }
            } else {
                isPlaying = false
                syncAudioState()
                voiceController.stop()
            }
        }

        if isActive {
            play()
        } else {
            syncAudioState()
        }
    }

    private func cleanupPlayer() {
        stopReverseTimer()
        cleanupAudioPlayer()
        voiceController.stop()
        player?.pause()
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        player = nil
        isPlaying = false
        isReversing = false
        currentTime = 0
    }

    private func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            if !isReversing && currentTime >= duration - 0.15 {
                player?.seek(to: .zero)
            }
            play()
        }
    }

    private func play() {
        guard let player else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
        try? session.setActive(true)
        isPlaying = true
        if isReversing {
            startReverseTimer()
        } else {
            player.playImmediately(atRate: playbackSpeed)
        }
        syncAudioState()
        syncVoiceState()
    }

    private func pause() {
        stopReverseTimer()
        player?.pause()
        audioPlayer?.pause()
        voiceController.stop()
        isPlaying = false
    }

    private var selectedVoiceURLs: [URL] {
        let all = dataManager.voiceFiles
        guard !all.isEmpty else { return [] }
        if selectedAIVoiceFilename == "__all__" {
            return all
        }
        if selectedAIVoiceFilename == "__text_only__" {
            return []
        }
        if let match = all.first(where: { $0.lastPathComponent == selectedAIVoiceFilename }) {
            return [match]
        }
        return all
    }

    private func syncVoiceState() {
        let hasText = !videoVoiceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let aiFiles = selectedVoiceURLs
        if isPlaying && isActive && videoVoiceEnabled && (!aiFiles.isEmpty || hasText) {
            voiceController.startRandomSchedule(
                voiceFiles: aiFiles,
                fallbackText: videoVoiceText,
                videoDuration: duration
            )
        } else {
            voiceController.stop()
        }
    }

    /// Quản lý âm thanh theo 2 thanh trượt âm lượng:
    /// - Khi phát kèm giọng AI hoặc nhạc: mặc định giảm âm thanh gốc còn `duckedVideoVolume` (60%) và giọng AI/nhạc `overlayAudioVolume` (100%).
    /// - Khi không phát kèm giọng AI hoặc nhạc: tự động bật lại 100% âm thanh gốc.
    private func syncAudioState() {
        guard let player else { return }

        if !didManuallyAdjustVideoVolume {
            let autoTarget = hasOverlayAudio ? duckedVideoVolume : 1.0
            if abs(sessionVideoVolume - autoTarget) > 0.005 {
                sessionVideoVolume = autoTarget
            }
        }

        let origVol = Float(sessionVideoVolume)
        let extraVol = Float(overlayAudioVolume)
        voiceController.setVolume(extraVol)

        if !isPlaying || !isActive {
            player.isMuted = true
            audioPlayer?.pause()
            return
        }

        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
        try? session.setActive(true)

        if isReverseLoopEnabled, let musicURL = customMusicURL {
            player.isMuted = true
            ensureAudioPlayer(with: musicURL)
            audioPlayer?.volume = extraVol
            audioPlayer?.isMuted = (extraVol <= 0.005)
            if extraVol > 0.005 {
                audioPlayer?.play()
            } else {
                audioPlayer?.pause()
            }
            return
        }

        if isReversing {
            player.isMuted = true
            ensureAudioPlayer(with: url)
            audioPlayer?.volume = origVol
            audioPlayer?.isMuted = (origVol <= 0.005)
            if origVol > 0.005 {
                audioPlayer?.play()
            } else {
                audioPlayer?.pause()
            }
        } else {
            audioPlayer?.pause()
            player.volume = origVol
            player.isMuted = (origVol <= 0.005)
        }
    }

    private func ensureAudioPlayer(with sourceURL: URL) {
        if currentAudioSourceURL == sourceURL, audioPlayer != nil {
            return
        }
        cleanupAudioPlayer()

        let item = AVPlayerItem(url: sourceURL)
        let bgPlayer = AVPlayer(playerItem: item)
        audioEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { _ in
            bgPlayer.seek(to: .zero) { _ in
                if self.isPlaying && self.isActive {
                    bgPlayer.play()
                }
            }
        }
        currentAudioSourceURL = sourceURL
        audioPlayer = bgPlayer
    }

    private func cleanupAudioPlayer() {
        audioPlayer?.pause()
        if let audioEndObserver {
            NotificationCenter.default.removeObserver(audioEndObserver)
        }
        audioEndObserver = nil
        audioPlayer = nil
        currentAudioSourceURL = nil
    }

    private func startReversePlayback() {
        guard let player else { return }
        player.pause()
        isReversing = true
        isPlaying = true
        if currentTime <= 0.05 {
            currentTime = duration
        }
        syncAudioState()
        startReverseTimer()
    }

    private func startReverseTimer() {
        stopReverseTimer()
        let frameInterval: Double = 1.0 / 30.0
        reverseTimer = Timer.scheduledTimer(withTimeInterval: frameInterval, repeats: true) { _ in
            guard isPlaying, isReversing else { return }
            let step = frameInterval * Double(playbackSpeed)
            let nextTime = max(0, currentTime - step)
            currentTime = nextTime

            if nextTime <= 0.02 {
                // Kết thúc tua ngược -> phát xuôi bình thường để tạo vòng lặp mượt mà
                stopReverseTimer()
                isReversing = false
                syncAudioState()
                player?.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { _ in
                    if isPlaying {
                        player?.playImmediately(atRate: playbackSpeed)
                    }
                }
            } else {
                scheduleSmoothReverseSeek(to: nextTime)
            }
        }
    }

    private func scheduleSmoothReverseSeek(to seconds: Double) {
        pendingReverseTime = seconds
        guard !isSeekInProgress else { return }
        performPendingReverseSeek()
    }

    private func performPendingReverseSeek() {
        guard let targetSeconds = pendingReverseTime, let player else {
            isSeekInProgress = false
            return
        }
        pendingReverseTime = nil
        isSeekInProgress = true

        let targetCM = CMTime(seconds: targetSeconds, preferredTimescale: 600)
        player.seek(to: targetCM, toleranceBefore: .zero, toleranceAfter: .zero) { _ in
            DispatchQueue.main.async {
                if self.pendingReverseTime != nil && self.isReversing && self.isPlaying {
                    self.performPendingReverseSeek()
                } else {
                    self.isSeekInProgress = false
                }
            }
        }
    }

    private func stopReverseTimer() {
        reverseTimer?.invalidate()
        reverseTimer = nil
        pendingReverseTime = nil
        isSeekInProgress = false
    }

    private func setSpeed(_ speed: Float) {
        playbackSpeed = speed
        if isPlaying && !isReversing {
            player?.rate = speed
        }
    }

    private func formatSpeed(_ speed: Float) -> String {
        if speed == floor(speed) {
            return String(format: "%.0fx", speed)
        } else if speed * 10 == floor(speed * 10) {
            return String(format: "%.1fx", speed)
        }
        return String(format: "%.2fx", speed)
    }

    /// Tách track âm thanh từ video đang xem và lưu vào thư mục nhạc của app (`music/`)
    private func extractMusicFromVideo() {
        let videoURL = url
        let musicDir = dataManager.musicDirectoryURL
        let fm = FileManager.default

        Task.detached(priority: .userInitiated) {
            let asset = AVURLAsset(url: videoURL)
            let audioTracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
            guard !audioTracks.isEmpty else {
                await MainActor.run {
                    savedPictureBannerText = "Video này không có âm thanh"
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                        savedPictureBannerText = nil
                    }
                }
                return
            }

            try? fm.createDirectory(at: musicDir, withIntermediateDirectories: true)
            let baseName = (videoURL.lastPathComponent as NSString).deletingPathExtension
            var destURL = musicDir.appendingPathComponent("\(baseName)_music.m4a")
            var idx = 1
            while fm.fileExists(atPath: destURL.path) {
                destURL = musicDir.appendingPathComponent("\(baseName)_music_\(idx).m4a")
                idx += 1
            }

            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
                return
            }
            exporter.outputURL = destURL
            exporter.outputFileType = .m4a
            await exporter.export()

            let success = (exporter.status == .completed)
            await MainActor.run {
                if success {
                    dataManager.reloadData()
                    savedPictureBannerText = "✓ Đã tách nhạc: \(destURL.lastPathComponent)"
                } else {
                    savedPictureBannerText = "Không thể tách nhạc từ video này"
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    savedPictureBannerText = nil
                }
            }
        }
    }

    /// Trích xuất chính xác frame hiện tại khi video đang dừng và lưu vào cùng album với tên `<tên_video>_extract_00xx.jpg`
    private func captureAndSaveCurrentFrame() {
        let targetTime = player?.currentTime() ?? CMTime(seconds: currentTime, preferredTimescale: 600)
        let videoURL = url

        Task.detached(priority: .userInitiated) {
            let asset = AVURLAsset(url: videoURL)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero

            guard let cgImage = try? generator.copyCGImage(at: targetTime, actualTime: nil) else {
                return
            }
            let uiImage = UIImage(cgImage: cgImage)
            guard let jpegData = uiImage.jpegData(compressionQuality: 0.95) else {
                return
            }

            let folderURL = videoURL.deletingLastPathComponent()
            let baseName = (videoURL.lastPathComponent as NSString).deletingPathExtension
            let fm = FileManager.default

            var index = 1
            var destURL: URL
            repeat {
                let suffix = String(format: "%04d", index)
                destURL = folderURL.appendingPathComponent("\(baseName)_extract_\(suffix).jpg")
                index += 1
            } while fm.fileExists(atPath: destURL.path)

            do {
                try jpegData.write(to: destURL, options: .atomic)
                let savedFilename = destURL.lastPathComponent
                await MainActor.run {
                    dataManager.reloadData()
                    withAnimation {
                        savedPictureBannerText = "✓ Đã lưu: \(savedFilename)"
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                        withAnimation {
                            if savedPictureBannerText == "✓ Đã lưu: \(savedFilename)" {
                                savedPictureBannerText = nil
                            }
                        }
                    }
                }
            } catch {
                await MainActor.run {
                    dataManager.lastErrorMessage = "Không thể lưu ảnh từ video: \(error.localizedDescription)"
                }
            }
        }
    }
}

/// Khung chọn giọng nói AI đã tạo hoặc nhập văn bản để phát ngẫu nhiên trong lúc xem video
private struct VoiceTextEditorSheet: View {
    @Binding var voiceText: String
    @Binding var isVoiceEnabled: Bool
    @Binding var selectedAIVoiceFilename: String
    let voiceFiles: [URL]
    var onPreviewText: (String) -> Void
    var onPreviewFile: (URL) -> Void
    var onStopPreview: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            Form {
                Section {
                    Toggle("Bật phát giọng nói ngẫu nhiên khi xem video", isOn: $isVoiceEnabled)
                }

                Section {
                    if voiceFiles.isEmpty {
                        Text("Chưa có file giọng nói AI nào. Bạn có thể vào Cài đặt (bánh răng ⚙️) để tạo file giọng nói AI mượt mà và lưu vào thư mục data/voices.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        Button {
                            selectedAIVoiceFilename = "__all__"
                        } label: {
                            HStack {
                                Image(systemName: "shuffle")
                                    .foregroundColor(.purple)
                                Text("Phát ngẫu nhiên từ tất cả giọng AI (\(voiceFiles.count))")
                                    .foregroundColor(.primary)
                                Spacer()
                                if selectedAIVoiceFilename == "__all__" {
                                    Image(systemName: "checkmark")
                                        .foregroundColor(.blue)
                                }
                            }
                        }

                        ForEach(voiceFiles, id: \.self) { fileURL in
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
                                    onPreviewFile(fileURL)
                                } label: {
                                    Image(systemName: "play.circle")
                                        .foregroundColor(.blue)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }

                    Button {
                        selectedAIVoiceFilename = "__text_only__"
                    } label: {
                        HStack {
                            Image(systemName: "text.bubble")
                                .foregroundColor(.blue)
                            Text("Dùng văn bản đọc trực tiếp bên dưới")
                                .foregroundColor(.primary)
                            Spacer()
                            if selectedAIVoiceFilename == "__text_only__" || voiceFiles.isEmpty {
                                Image(systemName: "checkmark")
                                    .foregroundColor(.blue)
                            }
                        }
                    }
                } header: {
                    Text("Chọn nguồn Giọng nói AI")
                }

                Section {
                    TextEditor(text: $voiceText)
                        .frame(minHeight: 120)

                    Button {
                        onPreviewText(voiceText)
                    } label: {
                        Label("Nghe thử văn bản trực tiếp", systemImage: "play.circle.fill")
                    }
                    .disabled(voiceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text("Văn bản đọc trực tiếp (dự phòng)")
                }
            }
            .navigationTitle("Giọng nói khi xem video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Xong") {
                        onStopPreview()
                        if !voiceFiles.isEmpty || !voiceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            isVoiceEnabled = true
                        }
                        dismiss()
                    }
                }
            }
        }
    }
}
