import SwiftUI
import AVFoundation

/// Lớp UIView bọc AVPlayerLayer để hiển thị video bung rộng theo đúng tỷ lệ gốc
private final class PlayerLayerContainerView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

private struct AVPlayerSurfaceView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerContainerView {
        let view = PlayerLayerContainerView()
        view.backgroundColor = .clear
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ uiView: PlayerLayerContainerView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }
}

/// Trình phát video tùy chỉnh: bung rộng hết màn hình theo tỷ lệ gốc, chỉnh tốc độ, vòng lặp và tua ngược kèm âm thanh
struct VideoPlayerView: View {
    let url: URL
    let isActive: Bool
    @Binding var showControls: Bool

    @AppStorage("defaultVideoSpeed") private var defaultVideoSpeed: Double = 1.0
    @AppStorage("defaultVideoLoop") private var defaultVideoLoop: Bool = true
    @AppStorage("defaultVideoReverseLoop") private var defaultVideoReverseLoop: Bool = false
    @AppStorage("selectedReverseMusicFilename") private var selectedReverseMusicFilename: String = ""

    @State private var player: AVPlayer?
    @State private var audioPlayer: AVPlayer?
    @State private var audioEndObserver: NSObjectProtocol?
    @State private var currentAudioSourceURL: URL?

    @State private var isPlaying: Bool = false
    @State private var isMuted: Bool = false
    @State private var isLooping: Bool = true
    @State private var isReverseLoopEnabled: Bool = false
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

    private var customMusicURL: URL? {
        guard !selectedReverseMusicFilename.isEmpty else { return nil }
        let fileURL = DataManager.shared.musicDirectoryURL.appendingPathComponent(selectedReverseMusicFilename)
        return FileManager.default.fileExists(atPath: fileURL.path) ? fileURL : nil
    }

    var body: some View {
        ZStack {
            if let player {
                AVPlayerSurfaceView(player: player)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showControls.toggle()
                        }
                    }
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

                    // Nút Play/Pause ở giữa
                    Button {
                        togglePlayPause()
                    } label: {
                        Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 62))
                            .foregroundColor(.white.opacity(0.92))
                            .shadow(color: .black.opacity(0.45), radius: 8)
                    }

                    Spacer()

                    // Thanh điều khiển video phía dưới
                    videoControlBar
                        .padding(.horizontal, 16)
                        .padding(.bottom, 28)
                }
            }
        }
        .onAppear {
            playbackSpeed = Float(defaultVideoSpeed)
            isLooping = defaultVideoLoop
            isReverseLoopEnabled = defaultVideoReverseLoop
            if isReverseLoopEnabled { isLooping = true }
            setupPlayer()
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
        .onChange(of: url) { _ in
            cleanupPlayer()
            setupPlayer()
        }
        .onChange(of: selectedReverseMusicFilename) { _ in
            syncAudioState()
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

                    // Bật/Tắt vòng lặp thường
                    Button {
                        isLooping.toggle()
                        if !isLooping {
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

                    // Bật/Tắt tiếng
                    Button {
                        isMuted.toggle()
                        syncAudioState()
                    } label: {
                        Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.title3)
                            .foregroundColor(.white)
                            .frame(width: 34, height: 34)
                    }
                }
            }
        }
        .padding(14)
        .background(Color.black.opacity(0.65))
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
            } else if isLooping {
                avPlayer.seek(to: .zero) { _ in
                    avPlayer.playImmediately(atRate: playbackSpeed)
                    isPlaying = true
                    syncAudioState()
                }
            } else {
                isPlaying = false
                syncAudioState()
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
        isPlaying = true
        if isReversing {
            startReverseTimer()
        } else {
            player.playImmediately(atRate: playbackSpeed)
        }
        syncAudioState()
    }

    private func pause() {
        stopReverseTimer()
        player?.pause()
        audioPlayer?.pause()
        isPlaying = false
    }

    /// Quản lý âm thanh:
    /// - Nếu bật Tua ngược và có file nhạc chỉ định trong Cài đặt: tắt toàn bộ tiếng video, chỉ phát file nhạc đó.
    /// - Nếu bật Tua ngược nhưng KHÔNG có file nhạc chỉ định: khi đang tua ngược sẽ phát âm thanh xuôi từ video gốc; khi phát xuôi thì dùng tiếng video bình thường.
    private func syncAudioState() {
        guard let player else { return }

        if isMuted || !isPlaying || !isActive {
            player.isMuted = true
            audioPlayer?.pause()
            return
        }

        if isReverseLoopEnabled, let musicURL = customMusicURL {
            player.isMuted = true
            ensureAudioPlayer(with: musicURL)
            audioPlayer?.isMuted = false
            audioPlayer?.play()
            return
        }

        if isReversing {
            player.isMuted = true
            ensureAudioPlayer(with: url)
            audioPlayer?.isMuted = false
            audioPlayer?.play()
        } else {
            audioPlayer?.pause()
            player.isMuted = false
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
                if self.isPlaying && !self.isMuted && self.isActive {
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
}
