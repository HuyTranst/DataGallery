import SwiftUI
import AVFoundation

/// Lớp UIView bọc AVPlayerLayer để hiển thị video mượt mà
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

/// Trình phát video tùy chỉnh hỗ trợ chỉnh tốc độ phát và vòng lặp (loop)
struct VideoPlayerView: View {
    let url: URL
    let isActive: Bool
    @Binding var showControls: Bool

    @State private var player: AVPlayer?
    @State private var isPlaying: Bool = false
    @State private var isMuted: Bool = false
    @State private var isLooping: Bool = true
    @State private var playbackSpeed: Float = 1.0

    @State private var currentTime: Double = 0
    @State private var duration: Double = 1
    @State private var isScrubbing: Bool = false
    @State private var timeObserver: Any?
    @State private var endObserver: NSObjectProtocol?

    private let availableSpeeds: [Float] = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0]

    var body: some View {
        ZStack {
            if let player {
                AVPlayerSurfaceView(player: player)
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
                            currentTime = newVal
                            let target = CMTime(seconds: newVal, preferredTimescale: 600)
                            player?.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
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

            // Hàng nút chức năng: Play/Pause, Tốc độ phát, Vòng lặp, Âm thanh
            HStack(spacing: 14) {
                Button {
                    togglePlayPause()
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .foregroundColor(.white)
                        .frame(width: 36, height: 36)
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
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.18))
                    .clipShape(Capsule())
                }

                // Bật/Tắt vòng lặp
                Button {
                    isLooping.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isLooping ? "repeat.1" : "repeat")
                        Text(isLooping ? "Lặp: Bật" : "Lặp: Tắt")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundColor(isLooping ? .black : .white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(isLooping ? Color.white : Color.white.opacity(0.18))
                    .clipShape(Capsule())
                }

                Spacer()

                // Bật/Tắt tiếng
                Button {
                    isMuted.toggle()
                    player?.isMuted = isMuted
                } label: {
                    Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.title3)
                        .foregroundColor(.white)
                        .frame(width: 36, height: 36)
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
        avPlayer.isMuted = isMuted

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
            guard !isScrubbing else { return }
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
            if isLooping {
                avPlayer.seek(to: .zero) { _ in
                    avPlayer.playImmediately(atRate: playbackSpeed)
                    isPlaying = true
                }
            } else {
                isPlaying = false
            }
        }

        if isActive {
            play()
        }
    }

    private func cleanupPlayer() {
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
        currentTime = 0
    }

    private func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            if currentTime >= duration - 0.15 {
                player?.seek(to: .zero)
            }
            play()
        }
    }

    private func play() {
        guard let player else { return }
        player.playImmediately(atRate: playbackSpeed)
        isPlaying = true
    }

    private func pause() {
        player?.pause()
        isPlaying = false
    }

    private func setSpeed(_ speed: Float) {
        playbackSpeed = speed
        if isPlaying {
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
