import SwiftUI
import MetalKit
import Photos
import AVFoundation
import UniformTypeIdentifiers

/// Bộ phát nhạc nền lặp lại / ngẫu nhiên cho Motion (hỗ trợ tối đa 10 bài ngẫu nhiên hoặc 1 bài mặc định)
@MainActor
final class MotionMusicLoopPlayer: ObservableObject {
    private var player: AVPlayer?
    private var endObserver: NSObjectProtocol?
    private var activeSignature: String = ""
    private var activeFilename: String = ""
    private var currentTracks: [String] = []
    private var currentEnabled: Bool = false
    private var currentIsPlaying: Bool = false

    private func resolveTracks(filename: String, randomListJSON: String) -> [String] {
        var candidates: [String] = []
        if let data = randomListJSON.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            candidates = decoded.filter {
                !$0.isEmpty && FileManager.default.fileExists(atPath: DataManager.shared.musicDirectoryURL.appendingPathComponent($0).path)
            }
        }
        if candidates.isEmpty, !filename.isEmpty,
           FileManager.default.fileExists(atPath: DataManager.shared.musicDirectoryURL.appendingPathComponent(filename).path) {
            candidates = [filename]
        }
        return candidates
    }

    func sync(filename: String, randomListJSON: String = "[]", enabled: Bool, isPlaying: Bool) {
        currentEnabled = enabled
        currentIsPlaying = isPlaying
        let tracks = resolveTracks(filename: filename, randomListJSON: randomListJSON)
        currentTracks = tracks

        guard enabled, isPlaying, !tracks.isEmpty else {
            stop()
            return
        }

        let sig = tracks.joined(separator: "|")
        if let player, activeSignature == sig, !activeFilename.isEmpty, tracks.contains(activeFilename) {
            player.play()
            return
        }

        activeSignature = sig
        let initialTrack = tracks.randomElement() ?? tracks[0]
        playTrack(named: initialTrack)
    }

    private func playTrack(named filename: String) {
        let musicURL = DataManager.shared.musicDirectoryURL.appendingPathComponent(filename)
        guard FileManager.default.fileExists(atPath: musicURL.path) else {
            stop()
            return
        }

        player?.pause()
        if let obs = endObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        endObserver = nil
        player = nil

        activeFilename = filename
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)

        let item = AVPlayerItem(url: musicURL)
        let av = AVPlayer(playerItem: item)
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.currentEnabled, self.currentIsPlaying else { return }
                let tracks = self.currentTracks
                guard !tracks.isEmpty else { return }
                if tracks.count == 1 {
                    av.seek(to: .zero) { _ in
                        av.play()
                    }
                } else {
                    let pool = tracks.filter { $0 != self.activeFilename }
                    let next = (pool.isEmpty ? tracks : pool).randomElement() ?? tracks[0]
                    self.playTrack(named: next)
                }
            }
        }
        player = av
        av.play()
    }

    func stop() {
        player?.pause()
        if let obs = endObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        endObserver = nil
        player = nil
        activeFilename = ""
        activeSignature = ""
    }
}

/// Bộ phát file giọng nói TTS lặp lại và đồng bộ thời gian thực cho hiệu ứng nhép miệng
@MainActor
final class MotionVoiceLoopPlayer: ObservableObject {
    private var audioPlayer: AVAudioPlayer?
    private var syncTimer: Timer?
    private var activePath: String = ""
    weak var boundEngine: PhotoMotionEngine?

    func sync(engine: PhotoMotionEngine?, isPlaying: Bool) {
        self.boundEngine = engine
        guard let engine,
              engine.settings.enableLipSync,
              isPlaying,
              let url = engine.activeVoiceURL else {
            stop()
            return
        }

        if let audioPlayer, activePath == url.path {
            if !audioPlayer.isPlaying {
                audioPlayer.play()
            }
            startTimerIfNeeded()
            return
        }

        stop()
        activePath = url.path
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)

        guard let player = try? AVAudioPlayer(contentsOf: url) else { return }
        player.numberOfLoops = -1
        player.prepareToPlay()
        player.play()
        audioPlayer = player
        startTimerIfNeeded()
    }

    private func startTimerIfNeeded() {
        guard syncTimer == nil else { return }
        syncTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let player = self.audioPlayer, let engine = self.boundEngine else { return }
                engine.currentVoicePlaybackTime = player.currentTime
            }
        }
    }

    func stop() {
        syncTimer?.invalidate()
        syncTimer = nil
        audioPlayer?.stop()
        audioPlayer = nil
        activePath = ""
        boundEngine?.currentVoicePlaybackTime = nil
    }
}

/// Khung hiển thị Metal 60 FPS cho hiệu ứng Motion trên ảnh
struct MotionMetalCanvas: UIViewRepresentable {
    @ObservedObject var engine: PhotoMotionEngine

    func makeUIView(context: Context) -> MTKView {
        let mtkView = MTKView()
        mtkView.device = engine.device
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.framebufferOnly = false
        mtkView.preferredFramesPerSecond = 60
        mtkView.isPaused = false
        mtkView.enableSetNeedsDisplay = false
        mtkView.backgroundColor = .black
        mtkView.delegate = context.coordinator
        return mtkView
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        uiView.isPaused = !engine.isPlaying
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(engine: engine)
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        let engine: PhotoMotionEngine
        private var lastTime: CFTimeInterval = CACurrentMediaTime()

        init(engine: PhotoMotionEngine) {
            self.engine = engine
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            let now = CACurrentMediaTime()
            let dt = Float(now - lastTime)
            lastTime = now

            guard let drawable = view.currentDrawable else { return }
            let size = view.drawableSize
            MainActor.assumeIsolated {
                engine.stepSimulation(dt: dt)
                engine.render(to: drawable, viewportSize: size)
            }
        }
    }
}

private enum MotionEditorTab: String, CaseIterable, Identifiable {
    case regions = "Vùng"
    case physics = "Chuyển động"
    case face = "Mặt & Tóc"
    case vfx = "Kỹ xảo VFX"
    case export = "Xuất MP4"
    var id: String { rawValue }
}

private enum EyeCalibTarget {
    case leftEye
    case rightEye
    case mouth
}

private enum ActiveCanvasDrag {
    case none
    case drawFreehand
    case drawFreehandBreathing
    case poke
    case moveRegion(UUID, startCenter: CGPoint, startLocation: CGPoint)
    case resizeCorner(UUID, center: CGPoint, rotation: Float)
    case rotateRegion(UUID, centerView: CGPoint)
    case moveFaceLandmark(EyeCalibTarget, startPoint: CGPoint, startLocation: CGPoint)
    case moveHairCluster(UUID, startAnchor: CGPoint, startLocation: CGPoint)
    case rotateHairCluster(UUID, anchorView: CGPoint)
    case moveBreathingRegion(startCenter: CGPoint, startLocation: CGPoint)
    case resizeBreathingCorner(center: CGPoint)
    case moveConfettiCannon(UUID, startAnchor: CGPoint, startLocation: CGPoint)
    case rotateConfettiCannon(UUID, anchorView: CGPoint)
    case paintHeadMask
}

/// Giao diện Motion: tạo chuyển động đàn hồi (vòng tròn chỉnh 4 góc / vẽ tay / lắc điện thoại / chạy bộ tự động), chỉnh vị trí 2 mắt phóng to, mỉm cười lặp nhẹ, VFX tóc con bay & xuất MP4
struct PhotoMotionView: View {
    @EnvironmentObject private var dataManager: DataManager
    @Environment(\.dismiss) private var dismiss

    let item: MediaItem
    var onExportedVideo: ((URL) -> Void)?
    var onSavedMotion: (() -> Void)?

    @AppStorage("selectedMotionMusicFilename") private var selectedMotionMusicFilename: String = ""
    @AppStorage("selectedMotionMusicListJSON") private var selectedMotionMusicListJSON: String = "[]"
    @AppStorage("motionMusicEnabled") private var motionMusicEnabled: Bool = true

    @StateObject private var engine: PhotoMotionEngine
    @StateObject private var musicPlayer = MotionMusicLoopPlayer()
    @StateObject private var voicePlayer = MotionVoiceLoopPlayer()
    @State private var showingVoicePicker: Bool = false
    @State private var activeTab: MotionEditorTab = .regions
    @State private var showOverlay: Bool = true
    @State private var isFreehandMode: Bool = false
    @State private var isFreehandBreathingMode: Bool = false
    @State private var isEditingHeadMask: Bool = false
    @State private var headMaskBrushAdd: Bool = true
    @State private var headMaskBrushSize: CGFloat = 0.06
    @State private var isPokeMode: Bool = false
    @State private var isCalibratingEyes: Bool = false
    @State private var eyeZoomAnchor: CGPoint = CGPoint(x: 0.5, y: 0.32)
    @State private var drawingPoints: [CGPoint] = []
    @State private var activeDrag: ActiveCanvasDrag = .none
    @State private var saveToastText: String?

    // Xuất MP4
    @State private var exportHeight: Int = 1080
    @State private var alsoSaveToPhotos: Bool = false
    @State private var isExporting: Bool = false
    @State private var exportProgress: Double = 0
    @State private var exportAlertMessage: String?

    init(item: MediaItem, onExportedVideo: ((URL) -> Void)? = nil, onSavedMotion: (() -> Void)? = nil) {
        self.item = item
        self.onExportedVideo = onExportedVideo
        self.onSavedMotion = onSavedMotion
        let loaded = PhotoMotionEngine.loadOptimizedImage(from: item.url, maxDimension: 1500)
        _engine = StateObject(wrappedValue: PhotoMotionEngine(image: loaded, sourceURL: item.url))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar

                GeometryReader { geo in
                    let imageRect = fittedRect(for: engine.imageSize, in: geo.size)
                    let zoomScale: CGFloat = isCalibratingEyes ? 2.6 : 1.0
                    let anchorX = imageRect.minX + eyeZoomAnchor.x * imageRect.width
                    let anchorY = imageRect.minY + eyeZoomAnchor.y * imageRect.height

                    ZStack {
                        MotionMetalCanvas(engine: engine)
                            .frame(width: imageRect.width, height: imageRect.height)
                            .position(x: imageRect.midX, y: imageRect.midY)

                        if isEditingHeadMask, let maskImg = engine.headMaskOverlayImage {
                            Image(uiImage: maskImg)
                                .resizable()
                                .frame(width: imageRect.width, height: imageRect.height)
                                .position(x: imageRect.midX, y: imageRect.midY)
                                .allowsHitTesting(false)
                        }

                        if isCalibratingEyes {
                            eyeCalibrationOverlay(in: imageRect)
                                .allowsHitTesting(false)
                        } else if showOverlay && !isPokeMode {
                            regionOverlayCanvas(in: imageRect)
                                .allowsHitTesting(false)
                        }

                        if (isFreehandMode || isFreehandBreathingMode) && drawingPoints.count > 1 {
                            Path { path in
                                for (idx, pt) in drawingPoints.enumerated() {
                                    let viewPt = CGPoint(
                                        x: imageRect.minX + pt.x * imageRect.width,
                                        y: imageRect.minY + pt.y * imageRect.height
                                    )
                                    if idx == 0 { path.move(to: viewPt) } else { path.addLine(to: viewPt) }
                                }
                            }
                            .stroke(isFreehandBreathingMode ? Color.mint : Color.cyan, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round, dash: [6, 4]))
                            .allowsHitTesting(false)
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .scaleEffect(zoomScale, anchor: UnitPoint(
                        x: anchorX / max(1, geo.size.width),
                        y: anchorY / max(1, geo.size.height)
                    ))
                    .offset(x: isCalibratingEyes ? (geo.size.width * 0.5 - anchorX) : 0,
                            y: isCalibratingEyes ? (geo.size.height * 0.5 - anchorY) : 0)
                    .animation(.easeInOut(duration: 0.25), value: isCalibratingEyes)
                    .clipped()
                    .contentShape(Rectangle())
                    .gesture(unifiedCanvasGesture(
                        in: imageRect,
                        geoSize: geo.size,
                        zoomScale: zoomScale,
                        anchorPoint: CGPoint(x: anchorX, y: anchorY),
                        panOffset: isCalibratingEyes
                            ? CGSize(width: geo.size.width * 0.5 - anchorX, height: geo.size.height * 0.5 - anchorY)
                            : .zero
                    ))
                    .overlay(alignment: .top) {
                        if isCalibratingEyes {
                            eyeCalibrationBanner
                        } else if isEditingHeadMask {
                            HStack(spacing: 8) {
                                Text(headMaskBrushAdd ? "Tô vùng Đầu & Tóc (Xanh = giữ lại)" : "Tẩy bớt vùng nền bị dính")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.white)
                                Spacer()
                                Button("Xong") {
                                    isEditingHeadMask = false
                                }
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Color.cyan)
                                .foregroundColor(.black)
                                .clipShape(Capsule())
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Color.black.opacity(0.75))
                            .clipShape(Capsule())
                            .padding(.top, 8)
                            .padding(.horizontal, 12)
                        }
                    }
                }

                bottomDock
            }

            if isExporting {
                exportOverlay
            }

            if let toast = saveToastText {
                VStack {
                    Text(toast)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.green.opacity(0.9))
                        .clipShape(Capsule())
                        .padding(.top, 56)
                    Spacer()
                }
                .transition(.opacity)
                .allowsHitTesting(false)
            }
        }
        .onAppear {
            engine.startSensors()
            if engine.faces.isEmpty {
                engine.detectFaces()
            }
            musicPlayer.sync(filename: selectedMotionMusicFilename, randomListJSON: selectedMotionMusicListJSON, enabled: motionMusicEnabled, isPlaying: engine.isPlaying)
            voicePlayer.sync(engine: engine, isPlaying: engine.isPlaying)
        }
        .onDisappear {
            engine.stopSensors()
            musicPlayer.stop()
            voicePlayer.stop()
        }
        .onChange(of: motionMusicEnabled) { _ in
            musicPlayer.sync(filename: selectedMotionMusicFilename, randomListJSON: selectedMotionMusicListJSON, enabled: motionMusicEnabled, isPlaying: engine.isPlaying)
        }
        .onChange(of: selectedMotionMusicListJSON) { newList in
            musicPlayer.sync(filename: selectedMotionMusicFilename, randomListJSON: newList, enabled: motionMusicEnabled, isPlaying: engine.isPlaying)
        }
        .onChange(of: engine.isPlaying) { playing in
            musicPlayer.sync(filename: selectedMotionMusicFilename, randomListJSON: selectedMotionMusicListJSON, enabled: motionMusicEnabled, isPlaying: playing)
            voicePlayer.sync(engine: engine, isPlaying: playing)
        }
        .onChange(of: engine.settings.enableLipSync) { _ in
            voicePlayer.sync(engine: engine, isPlaying: engine.isPlaying)
        }
        .onChange(of: engine.settings.voiceFilename) { _ in
            voicePlayer.sync(engine: engine, isPlaying: engine.isPlaying)
        }
        .sheet(isPresented: $showingVoicePicker) {
            MotionVoicePickerSheet(selectedFilename: $engine.settings.voiceFilename)
                .environmentObject(dataManager)
        }
        .alert("Thông báo", isPresented: Binding(
            get: { exportAlertMessage != nil },
            set: { if !$0 { exportAlertMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(exportAlertMessage ?? "")
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.15))
                    .clipShape(Circle())
            }

            Text("Motion")
                .font(.headline)
                .foregroundColor(.white)

            Spacer()

            if !isCalibratingEyes {
                Button {
                    isPokeMode.toggle()
                    if isPokeMode { isFreehandMode = false }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isPokeMode ? "hand.tap.fill" : "hand.tap")
                        Text(isPokeMode ? "Chạm thử" : "Chỉnh vùng")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundColor(isPokeMode ? .black : .white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(isPokeMode ? Color.yellow : Color.white.opacity(0.15))
                    .clipShape(Capsule())
                }

                Button {
                    showOverlay.toggle()
                } label: {
                    Image(systemName: showOverlay ? "eye.fill" : "eye.slash")
                        .font(.subheadline)
                        .foregroundColor(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.15))
                        .clipShape(Circle())
                }
            }

            if !selectedMotionMusicFilename.isEmpty {
                Button {
                    motionMusicEnabled.toggle()
                } label: {
                    Image(systemName: motionMusicEnabled ? "music.note" : "speaker.slash.fill")
                        .font(.subheadline)
                        .foregroundColor(motionMusicEnabled ? .black : .white)
                        .frame(width: 34, height: 34)
                        .background(motionMusicEnabled ? Color.yellow : Color.white.opacity(0.15))
                        .clipShape(Circle())
                }
            }

            Button {
                engine.isPlaying.toggle()
            } label: {
                Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                    .font(.subheadline)
                    .foregroundColor(.white)
                    .frame(width: 34, height: 34)
                    .background(Color.blue)
                    .clipShape(Circle())
            }

            Button {
                if engine.savePreset() {
                    onSavedMotion?()
                    withAnimation {
                        saveToastText = "✓ Đã lưu Motion cho ảnh này"
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                        withAnimation {
                            saveToastText = nil
                        }
                    }
                }
            } label: {
                Text("Lưu")
                    .font(.caption.weight(.bold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.green)
                    .clipShape(Capsule())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.85))
    }

    private var eyeCalibrationBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "eyes")
                .foregroundColor(.cyan)
            Text("Kéo 2 tâm mắt & miệng vào đúng vị trí")
                .font(.caption.weight(.semibold))
                .foregroundColor(.white)
            Spacer()
            Button("Xong") {
                isCalibratingEyes = false
            }
            .font(.caption.weight(.bold))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.cyan)
            .foregroundColor(.black)
            .clipShape(Capsule())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.82))
        .clipShape(Capsule())
        .padding(.horizontal, 14)
        .padding(.top, 10)
    }

    // MARK: - Eye Calibration Overlay

    private func eyeCalibrationOverlay(in rect: CGRect) -> some View {
        Canvas { context, _ in
            guard let face = engine.faces.first else { return }

            func drawMarker(center normPt: CGPoint, rxNorm: CGFloat, ryNorm: CGFloat, color: Color, label: String) {
                let cx = rect.minX + normPt.x * rect.width
                let cy = rect.minY + normPt.y * rect.height
                let w = max(14, rxNorm * rect.width * 1.4)
                let h = max(8, ryNorm * rect.height * 1.6)
                let box = CGRect(x: cx - w * 0.5, y: cy - h * 0.5, width: w, height: h)

                context.fill(Path(ellipseIn: box), with: .color(color.opacity(0.18)))
                context.stroke(Path(ellipseIn: box), with: .color(color), lineWidth: 1.4)

                // Tâm chữ thập nhỏ
                var cross = Path()
                cross.move(to: CGPoint(x: cx - 5, y: cy))
                cross.addLine(to: CGPoint(x: cx + 5, y: cy))
                cross.move(to: CGPoint(x: cx, y: cy - 5))
                cross.addLine(to: CGPoint(x: cx, y: cy + 5))
                context.stroke(cross, with: .color(color), lineWidth: 1.2)
            }

            drawMarker(center: face.leftEyeCenter, rxNorm: face.leftEyeWidth, ryNorm: face.leftEyeHeight, color: .cyan, label: "Trái")
            drawMarker(center: face.rightEyeCenter, rxNorm: face.rightEyeWidth, ryNorm: face.rightEyeHeight, color: .yellow, label: "Phải")
            drawMarker(center: face.mouthCenter, rxNorm: face.mouthWidth, ryNorm: face.mouthHeight, color: .green, label: "Môi")
        }
    }

    // MARK: - Region Visual Overlay

    private func regionOverlayCanvas(in rect: CGRect) -> some View {
        Canvas { context, _ in
            for region in engine.regions {
                let isSelected = (region.id == engine.selectedRegionID)
                let cx = rect.minX + region.center.x * rect.width
                let cy = rect.minY + region.center.y * rect.height

                if region.kind == .circle {
                    let w = region.radiusX * 2 * rect.width
                    let h = region.radiusY * 2 * rect.height
                    let box = CGRect(x: -w * 0.5, y: -h * 0.5, width: w, height: h)

                    var ctx = context
                    ctx.translateBy(x: cx, y: cy)
                    ctx.rotate(by: Angle(radians: Double(region.rotation)))

                    let fillColor = (isSelected ? Color.cyan : Color.white).opacity(isSelected ? 0.12 : 0.06)
                    let strokeColor = isSelected ? Color.cyan : Color.white.opacity(0.75)
                    ctx.fill(Path(ellipseIn: box), with: .color(fillColor))
                    ctx.stroke(Path(ellipseIn: box), with: .color(strokeColor), lineWidth: isSelected ? 2.2 : 1.4)

                    if isSelected {
                        ctx.stroke(
                            Path(box),
                            with: .color(Color.cyan.opacity(0.55)),
                            style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                        )
                        let corners = [
                            CGPoint(x: box.minX, y: box.minY),
                            CGPoint(x: box.maxX, y: box.minY),
                            CGPoint(x: box.minX, y: box.maxY),
                            CGPoint(x: box.maxX, y: box.maxY)
                        ]
                        for c in corners {
                            let handleRect = CGRect(x: c.x - 8, y: c.y - 8, width: 16, height: 16)
                            ctx.fill(Path(ellipseIn: handleRect), with: .color(.cyan))
                            ctx.stroke(Path(ellipseIn: handleRect), with: .color(.black), lineWidth: 1.5)
                        }
                        // Tay cầm xoay phía trên vòng tròn
                        let rotPt = CGPoint(x: 0, y: box.minY - 24)
                        var stem = Path()
                        stem.move(to: CGPoint(x: 0, y: box.minY))
                        stem.addLine(to: rotPt)
                        ctx.stroke(stem, with: .color(.yellow), lineWidth: 1.5)
                        let rotRect = CGRect(x: rotPt.x - 9, y: rotPt.y - 9, width: 18, height: 18)
                        ctx.fill(Path(ellipseIn: rotRect), with: .color(.yellow))
                        ctx.stroke(Path(ellipseIn: rotRect), with: .color(.black), lineWidth: 1.5)
                    }
                } else if region.freehandPoints.count >= 3 {
                    var path = Path()
                    for (i, pt) in region.freehandPoints.enumerated() {
                        let px = rect.minX + pt.x * rect.width
                        let py = rect.minY + pt.y * rect.height
                        if i == 0 { path.move(to: CGPoint(x: px, y: py)) } else { path.addLine(to: CGPoint(x: px, y: py)) }
                    }
                    path.closeSubpath()
                    let fillColor = (isSelected ? Color.green : Color.white).opacity(isSelected ? 0.14 : 0.06)
                    let strokeColor = isSelected ? Color.green : Color.white.opacity(0.75)
                    context.fill(path, with: .color(fillColor))
                    context.stroke(path, with: .color(strokeColor), lineWidth: isSelected ? 2.2 : 1.4)
                }
            }

            // Hiển thị vùng nhịp thở (Cổ → Ngực): hỗ trợ di chuyển, phóng to/thu nhỏ 4 chiều, vẽ tay & xóa
            if engine.settings.enableBreathing && !engine.settings.breathingDeleted {
                let bCenter = engine.resolvedChestCenter()
                let bSize = engine.resolvedChestSize()
                let bx = rect.minX + bCenter.x * rect.width
                let by = rect.minY + bCenter.y * rect.height

                if engine.settings.breathingFreehandPoints.count >= 3 {
                    var bPath = Path()
                    for (i, pt) in engine.settings.breathingFreehandPoints.enumerated() {
                        let px = rect.minX + pt.x * rect.width
                        let py = rect.minY + pt.y * rect.height
                        if i == 0 { bPath.move(to: CGPoint(x: px, y: py)) } else { bPath.addLine(to: CGPoint(x: px, y: py)) }
                    }
                    bPath.closeSubpath()
                    context.fill(bPath, with: .color(Color.mint.opacity(0.14)))
                    context.stroke(bPath, with: .color(Color.mint.opacity(0.95)), style: StrokeStyle(lineWidth: 2.0, dash: [6, 4]))
                    let dotRect = CGRect(x: bx - 9, y: by - 9, width: 18, height: 18)
                    context.fill(Path(ellipseIn: dotRect), with: .color(.mint))
                    context.stroke(Path(ellipseIn: dotRect), with: .color(.black), lineWidth: 1.5)
                    context.draw(
                        Text("Vùng thở (vẽ tay)").font(.caption2.weight(.bold)).foregroundColor(.mint),
                        at: CGPoint(x: bx, y: by - 16),
                        anchor: .center
                    )
                } else {
                    let bw = bSize.width * rect.width
                    let bh = bSize.height * rect.height
                    let bRect = CGRect(x: bx - bw * 0.5, y: by - bh * 0.5, width: bw, height: bh)
                    context.fill(Path(ellipseIn: bRect), with: .color(Color.mint.opacity(0.10)))
                    context.stroke(
                        Path(ellipseIn: bRect),
                        with: .color(Color.mint.opacity(0.9)),
                        style: StrokeStyle(lineWidth: 2.0, dash: [6, 4])
                    )
                    context.stroke(
                        Path(bRect),
                        with: .color(Color.mint.opacity(0.45)),
                        style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                    )
                    // 4 góc phóng to/thu nhỏ 4 chiều
                    let bCorners = [
                        CGPoint(x: bRect.minX, y: bRect.minY),
                        CGPoint(x: bRect.maxX, y: bRect.minY),
                        CGPoint(x: bRect.minX, y: bRect.maxY),
                        CGPoint(x: bRect.maxX, y: bRect.maxY)
                    ]
                    for c in bCorners {
                        let hr = CGRect(x: c.x - 8, y: c.y - 8, width: 16, height: 16)
                        context.fill(Path(ellipseIn: hr), with: .color(.mint))
                        context.stroke(Path(ellipseIn: hr), with: .color(.black), lineWidth: 1.5)
                    }
                    let dotRect = CGRect(x: bx - 9, y: by - 9, width: 18, height: 18)
                    context.fill(Path(ellipseIn: dotRect), with: .color(.mint))
                    context.stroke(Path(ellipseIn: dotRect), with: .color(.black), lineWidth: 1.5)
                    context.draw(
                        Text("Vùng thở").font(.caption2.weight(.bold)).foregroundColor(.mint),
                        at: CGPoint(x: bx, y: bRect.minY - 12),
                        anchor: .center
                    )
                }
            }

            // Hiển thị toàn bộ các cụm tóc con (kéo chấm cam để di chuyển, kéo chấm vàng để xoay góc)
            if engine.settings.enableWind {
                ForEachCompatHairOverlay(
                    clusters: engine.settings.hairClusters,
                    selectedID: engine.selectedHairClusterID,
                    rect: rect,
                    context: &context
                )
            }

            // Hiển thị các ống pháo hoa giấy (kéo chấm hồng để đặt vị trí, kéo chấm vàng để chỉnh góc bắn)
            if engine.settings.vfxFireworks {
                ForEachCompatConfettiOverlay(
                    cannons: engine.settings.confettiCannons,
                    selectedID: engine.selectedConfettiCannonID,
                    rect: rect,
                    context: &context
                )
            }
        }
    }

    private func ForEachCompatConfettiOverlay(
        cannons: [ConfettiCannon],
        selectedID: UUID?,
        rect: CGRect,
        context: inout GraphicsContext
    ) {
        for (idx, cn) in cannons.enumerated() {
            let isSel = (cn.id == selectedID)
            let ax = rect.minX + cn.anchor.x * rect.width
            let ay = rect.minY + cn.anchor.y * rect.height
            let ang = Double(cn.angle)
            let handleX = ax + CGFloat(cos(ang)) * 38
            let handleY = ay + CGFloat(sin(ang)) * 38

            var stem = Path()
            stem.move(to: CGPoint(x: ax, y: ay))
            stem.addLine(to: CGPoint(x: handleX, y: handleY))
            context.stroke(stem, with: .color(.yellow), lineWidth: 2.0)

            let hr = CGRect(x: handleX - 8, y: handleY - 8, width: 16, height: 16)
            context.fill(Path(ellipseIn: hr), with: .color(.yellow))
            context.stroke(Path(ellipseIn: hr), with: .color(.black), lineWidth: 1.2)

            let r = CGRect(x: ax - 11, y: ay - 11, width: 22, height: 22)
            context.fill(Path(ellipseIn: r), with: .color(isSel ? Color.pink : Color.pink.opacity(0.85)))
            context.stroke(Path(ellipseIn: r), with: .color(isSel ? Color.cyan : Color.white), lineWidth: isSel ? 2.4 : 1.6)
            context.draw(
                Text("Pháo \(idx + 1)").font(.caption2.weight(.bold)).foregroundColor(.pink),
                at: CGPoint(x: ax, y: ay + 18),
                anchor: .center
            )
        }
    }

    private func ForEachCompatHairOverlay(
        clusters: [HairCluster],
        selectedID: UUID?,
        rect: CGRect,
        context: inout GraphicsContext
    ) {
        for cluster in clusters {
            let isSel = (cluster.id == selectedID)
            let ax = rect.minX + cluster.anchor.x * rect.width
            let ay = rect.minY + cluster.anchor.y * rect.height
            let rotAngle = Double(cluster.rotation) + Double.pi * 0.5
            let handleX = ax + CGFloat(cos(rotAngle)) * 34
            let handleY = ay + CGFloat(sin(rotAngle)) * 34

            var stem = Path()
            stem.move(to: CGPoint(x: ax, y: ay))
            stem.addLine(to: CGPoint(x: handleX, y: handleY))
            context.stroke(stem, with: .color(.yellow), lineWidth: 1.5)

            let hr = CGRect(x: handleX - 8, y: handleY - 8, width: 16, height: 16)
            context.fill(Path(ellipseIn: hr), with: .color(.yellow))
            context.stroke(Path(ellipseIn: hr), with: .color(.black), lineWidth: 1.2)

            let r = CGRect(x: ax - 10, y: ay - 10, width: 20, height: 20)
            context.fill(Path(ellipseIn: r), with: .color(isSel ? Color.orange : Color.orange.opacity(0.78)))
            context.stroke(Path(ellipseIn: r), with: .color(isSel ? Color.cyan : Color.white), lineWidth: isSel ? 2.2 : 1.6)
        }
    }

    // MARK: - Unified Hit-Test & Drag Gesture (hỗ trợ cả Zoom chỉnh mắt)

    private func viewPointToImageNorm(
        _ pt: CGPoint,
        imageRect: CGRect,
        zoomScale: CGFloat,
        anchorPoint: CGPoint,
        panOffset: CGSize
    ) -> CGPoint {
        let unpanned = CGPoint(x: pt.x - panOffset.width, y: pt.y - panOffset.height)
        let unscaled = CGPoint(
            x: anchorPoint.x + (unpanned.x - anchorPoint.x) / max(0.1, zoomScale),
            y: anchorPoint.y + (unpanned.y - anchorPoint.y) / max(0.1, zoomScale)
        )
        let nx = min(1, max(0, (unscaled.x - imageRect.minX) / max(1, imageRect.width)))
        let ny = min(1, max(0, (unscaled.y - imageRect.minY) / max(1, imageRect.height)))
        return CGPoint(x: nx, y: ny)
    }

    private func unifiedCanvasGesture(
        in rect: CGRect,
        geoSize: CGSize,
        zoomScale: CGFloat,
        anchorPoint: CGPoint,
        panOffset: CGSize
    ) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { val in
                let normPt = viewPointToImageNorm(
                    val.location,
                    imageRect: rect,
                    zoomScale: zoomScale,
                    anchorPoint: anchorPoint,
                    panOffset: panOffset
                )
                let startNormPt = viewPointToImageNorm(
                    val.startLocation,
                    imageRect: rect,
                    zoomScale: zoomScale,
                    anchorPoint: anchorPoint,
                    panOffset: panOffset
                )

                if case .none = activeDrag {
                    // Chế độ phóng to chỉnh vị trí 2 mắt & miệng
                    if isCalibratingEyes, let face = engine.faces.first {
                        let dLeft = hypot(startNormPt.x - face.leftEyeCenter.x, startNormPt.y - face.leftEyeCenter.y)
                        let dRight = hypot(startNormPt.x - face.rightEyeCenter.x, startNormPt.y - face.rightEyeCenter.y)
                        let dMouth = hypot(startNormPt.x - face.mouthCenter.x, startNormPt.y - face.mouthCenter.y)

                        let best = min(dLeft, min(dRight, dMouth))
                        if best <= 0.14 {
                            if best == dLeft {
                                activeDrag = .moveFaceLandmark(.leftEye, startPoint: face.leftEyeCenter, startLocation: startNormPt)
                            } else if best == dRight {
                                activeDrag = .moveFaceLandmark(.rightEye, startPoint: face.rightEyeCenter, startLocation: startNormPt)
                            } else {
                                activeDrag = .moveFaceLandmark(.mouth, startPoint: face.mouthCenter, startLocation: startNormPt)
                            }
                        }
                        return
                    }

                    if isEditingHeadMask {
                        activeDrag = .paintHeadMask
                        engine.paintHeadMask(at: normPt, radiusNorm: headMaskBrushSize, add: headMaskBrushAdd, commit: false)
                        return
                    }
                    if isFreehandMode {
                        activeDrag = .drawFreehand
                        drawingPoints = [normPt]
                        return
                    }
                    if isFreehandBreathingMode {
                        activeDrag = .drawFreehandBreathing
                        drawingPoints = [normPt]
                        return
                    }
                    if isPokeMode {
                        activeDrag = .poke
                        engine.poke(at: normPt, velocity: CGPoint(x: val.translation.width, y: val.translation.height))
                        return
                    }

                    // 1. Kiểm tra chạm vào tay cầm xoay hoặc 4 góc của vòng tròn đang chọn
                    if let selID = engine.selectedRegionID,
                       let sel = engine.regions.first(where: { $0.id == selID }),
                       sel.kind == .circle {
                        let cx = rect.minX + sel.center.x * rect.width
                        let cy = rect.minY + sel.center.y * rect.height
                        let hw = sel.radiusX * rect.width
                        let hh = sel.radiusY * rect.height
                        let c = CGFloat(cos(sel.rotation)), s = CGFloat(sin(sel.rotation))

                        let rotLocal = CGPoint(x: 0, y: -hh - 24)
                        let rotWorld = CGPoint(x: cx + rotLocal.x * c - rotLocal.y * s, y: cy + rotLocal.x * s + rotLocal.y * c)
                        if hypot(val.startLocation.x - rotWorld.x, val.startLocation.y - rotWorld.y) <= 28 {
                            activeDrag = .rotateRegion(sel.id, centerView: CGPoint(x: cx, y: cy))
                            return
                        }

                        let localCorners = [
                            CGPoint(x: -hw, y: -hh),
                            CGPoint(x: hw, y: -hh),
                            CGPoint(x: -hw, y: hh),
                            CGPoint(x: hw, y: hh)
                        ]
                        for lc in localCorners {
                            let cPt = CGPoint(x: cx + lc.x * c - lc.y * s, y: cy + lc.x * s + lc.y * c)
                            if hypot(val.startLocation.x - cPt.x, val.startLocation.y - cPt.y) <= 28 {
                                activeDrag = .resizeCorner(sel.id, center: sel.center, rotation: sel.rotation)
                                return
                            }
                        }
                    }

                    // 1b. Kiểm tra chạm vào tay cầm xoay hoặc chấm cam di chuyển của các cụm tóc con
                    if engine.settings.enableWind {
                        for cluster in engine.settings.hairClusters.reversed() {
                            let cPt = CGPoint(
                                x: rect.minX + cluster.anchor.x * rect.width,
                                y: rect.minY + cluster.anchor.y * rect.height
                            )
                            let rotAng = Double(cluster.rotation) + Double.pi * 0.5
                            let rotHandle = CGPoint(x: cPt.x + CGFloat(cos(rotAng)) * 34, y: cPt.y + CGFloat(sin(rotAng)) * 34)
                            if hypot(val.startLocation.x - rotHandle.x, val.startLocation.y - rotHandle.y) <= 24 {
                                engine.selectedHairClusterID = cluster.id
                                activeDrag = .rotateHairCluster(cluster.id, anchorView: cPt)
                                return
                            }
                            if hypot(val.startLocation.x - cPt.x, val.startLocation.y - cPt.y) <= 26 {
                                engine.selectedHairClusterID = cluster.id
                                activeDrag = .moveHairCluster(cluster.id, startAnchor: cluster.anchor, startLocation: val.startLocation)
                                return
                            }
                        }
                    }

                    // 1b2. Kiểm tra chạm vào tay cầm xoay hoặc chấm hồng di chuyển của ống pháo hoa giấy
                    if engine.settings.vfxFireworks {
                        for cn in engine.settings.confettiCannons.reversed() {
                            let cPt = CGPoint(
                                x: rect.minX + cn.anchor.x * rect.width,
                                y: rect.minY + cn.anchor.y * rect.height
                            )
                            let ang = Double(cn.angle)
                            let rotHandle = CGPoint(x: cPt.x + CGFloat(cos(ang)) * 38, y: cPt.y + CGFloat(sin(ang)) * 38)
                            if hypot(val.startLocation.x - rotHandle.x, val.startLocation.y - rotHandle.y) <= 26 {
                                engine.selectedConfettiCannonID = cn.id
                                activeDrag = .rotateConfettiCannon(cn.id, anchorView: cPt)
                                return
                            }
                            if hypot(val.startLocation.x - cPt.x, val.startLocation.y - cPt.y) <= 28 {
                                engine.selectedConfettiCannonID = cn.id
                                activeDrag = .moveConfettiCannon(cn.id, startAnchor: cn.anchor, startLocation: val.startLocation)
                                return
                            }
                        }
                    }

                    // 1c. Kiểm tra chạm vào 4 góc hoặc chấm tâm Vùng thở (nếu đang bật & chưa bị xóa)
                    if engine.settings.enableBreathing && !engine.settings.breathingDeleted {
                        let bCenter = engine.resolvedChestCenter()
                        let bSize = engine.resolvedChestSize()
                        let bPt = CGPoint(x: rect.minX + bCenter.x * rect.width, y: rect.minY + bCenter.y * rect.height)
                        if engine.settings.breathingFreehandPoints.isEmpty {
                            let bw = bSize.width * rect.width
                            let bh = bSize.height * rect.height
                            let bCorners = [
                                CGPoint(x: bPt.x - bw * 0.5, y: bPt.y - bh * 0.5),
                                CGPoint(x: bPt.x + bw * 0.5, y: bPt.y - bh * 0.5),
                                CGPoint(x: bPt.x - bw * 0.5, y: bPt.y + bh * 0.5),
                                CGPoint(x: bPt.x + bw * 0.5, y: bPt.y + bh * 0.5)
                            ]
                            for cPt in bCorners {
                                if hypot(val.startLocation.x - cPt.x, val.startLocation.y - cPt.y) <= 28 {
                                    engine.settings.breathingCenter = bCenter
                                    activeDrag = .resizeBreathingCorner(center: bCenter)
                                    return
                                }
                            }
                        }
                        if hypot(val.startLocation.x - bPt.x, val.startLocation.y - bPt.y) <= 26 {
                            activeDrag = .moveBreathingRegion(startCenter: bCenter, startLocation: val.startLocation)
                            return
                        }
                    }

                    // 2. Kiểm tra chạm vào bất kỳ vòng tròn / vùng vẽ tay nào
                    for region in engine.regions.reversed() {
                        if region.containsNormalizedPoint(startNormPt) {
                            engine.selectedRegionID = region.id
                            activeDrag = .moveRegion(region.id, startCenter: region.center, startLocation: val.startLocation)
                            return
                        }
                    }

                    // 2b. Kiểm tra chạm vào bên trong khung Vùng thở
                    if engine.containsBreathingPoint(startNormPt) {
                        let bCenter = engine.resolvedChestCenter()
                        activeDrag = .moveBreathingRegion(startCenter: bCenter, startLocation: val.startLocation)
                        return
                    }
                    return
                }

                // Tiếp tục drag
                switch activeDrag {
                case .none:
                    break
                case .drawFreehand, .drawFreehandBreathing:
                    if let last = drawingPoints.last {
                        if hypot(last.x - normPt.x, last.y - normPt.y) > 0.012 {
                            drawingPoints.append(normPt)
                        }
                    } else {
                        drawingPoints.append(normPt)
                    }
                case .poke:
                    engine.poke(at: normPt, velocity: CGPoint(x: val.translation.width, y: val.translation.height))
                case .moveRegion(let id, let startCenter, let startLoc):
                    guard let idx = engine.regions.firstIndex(where: { $0.id == id }) else { return }
                    let dxNorm = (val.location.x - startLoc.x) / max(1, rect.width)
                    let dyNorm = (val.location.y - startLoc.y) / max(1, rect.height)
                    let newCenter = CGPoint(
                        x: min(0.95, max(0.05, startCenter.x + dxNorm)),
                        y: min(0.95, max(0.05, startCenter.y + dyNorm))
                    )
                    if engine.regions[idx].kind == .freehand {
                        let shiftX = newCenter.x - engine.regions[idx].center.x
                        let shiftY = newCenter.y - engine.regions[idx].center.y
                        for pIdx in engine.regions[idx].freehandPoints.indices {
                            engine.regions[idx].freehandPoints[pIdx].x += shiftX
                            engine.regions[idx].freehandPoints[pIdx].y += shiftY
                        }
                    }
                    engine.regions[idx].center = newCenter
                case .resizeCorner(let id, let center, let rot):
                    guard let idx = engine.regions.firstIndex(where: { $0.id == id }) else { return }
                    let vx = (normPt.x - center.x) * rect.width
                    let vy = (normPt.y - center.y) * rect.height
                    let c = CGFloat(cos(-rot)), s = CGFloat(sin(-rot))
                    let lx = abs(vx * c - vy * s) / max(1, rect.width)
                    let ly = abs(vx * s + vy * c) / max(1, rect.height)
                    engine.regions[idx].radiusX = min(0.45, max(0.04, lx))
                    engine.regions[idx].radiusY = min(0.45, max(0.04, ly))
                case .rotateRegion(let id, let centerView):
                    guard let idx = engine.regions.firstIndex(where: { $0.id == id }) else { return }
                    let ang = Float(atan2(val.location.y - centerView.y, val.location.x - centerView.x) + .pi / 2)
                    engine.regions[idx].rotation = ang
                case .moveHairCluster(let id, let startAnchor, let startLoc):
                    guard let idx = engine.settings.hairClusters.firstIndex(where: { $0.id == id }) else { return }
                    let dxN = (val.location.x - startLoc.x) / max(1, rect.width)
                    let dyN = (val.location.y - startLoc.y) / max(1, rect.height)
                    engine.settings.hairClusters[idx].anchor = CGPoint(
                        x: min(0.96, max(0.04, startAnchor.x + dxN)),
                        y: min(0.96, max(0.04, startAnchor.y + dyN))
                    )
                case .rotateHairCluster(let id, let anchorView):
                    guard let idx = engine.settings.hairClusters.firstIndex(where: { $0.id == id }) else { return }
                    let ang = Float(atan2(val.location.y - anchorView.y, val.location.x - anchorView.x) - .pi / 2)
                    engine.settings.hairClusters[idx].rotation = ang
                case .moveFaceLandmark(let target, let startPt, let startNorm):
                    guard !engine.faces.isEmpty else { return }
                    let nx = min(0.96, max(0.04, startPt.x + (normPt.x - startNorm.x)))
                    let ny = min(0.96, max(0.04, startPt.y + (normPt.y - startNorm.y)))
                    switch target {
                    case .leftEye:
                        engine.faces[0].leftEyeCenter = CGPoint(x: nx, y: ny)
                    case .rightEye:
                        engine.faces[0].rightEyeCenter = CGPoint(x: nx, y: ny)
                    case .mouth:
                        engine.faces[0].mouthCenter = CGPoint(x: nx, y: ny)
                    }
                case .moveBreathingRegion(let startCenter, let startLoc):
                    let dxN = (val.location.x - startLoc.x) / max(1, rect.width)
                    let dyN = (val.location.y - startLoc.y) / max(1, rect.height)
                    let newCenter = CGPoint(
                        x: min(0.95, max(0.05, startCenter.x + dxN)),
                        y: min(0.95, max(0.05, startCenter.y + dyN))
                    )
                    if !engine.settings.breathingFreehandPoints.isEmpty {
                        let oldCenter = engine.resolvedChestCenter()
                        let shiftX = newCenter.x - oldCenter.x
                        let shiftY = newCenter.y - oldCenter.y
                        for pIdx in engine.settings.breathingFreehandPoints.indices {
                            engine.settings.breathingFreehandPoints[pIdx].x += shiftX
                            engine.settings.breathingFreehandPoints[pIdx].y += shiftY
                        }
                    }
                    engine.settings.breathingCenter = newCenter
                case .resizeBreathingCorner(let center):
                    let newW = min(0.85, max(0.08, abs(normPt.x - center.x) * 2.0))
                    let newH = min(0.85, max(0.08, abs(normPt.y - center.y) * 2.0))
                    engine.settings.breathingSize = CGSize(width: newW, height: newH)
                case .moveConfettiCannon(let id, let startAnchor, let startLoc):
                    guard let idx = engine.settings.confettiCannons.firstIndex(where: { $0.id == id }) else { return }
                    let dxN = (val.location.x - startLoc.x) / max(1, rect.width)
                    let dyN = (val.location.y - startLoc.y) / max(1, rect.height)
                    engine.settings.confettiCannons[idx].anchor = CGPoint(
                        x: min(0.98, max(0.02, startAnchor.x + dxN)),
                        y: min(1.05, max(0.10, startAnchor.y + dyN))
                    )
                case .rotateConfettiCannon(let id, let anchorView):
                    guard let idx = engine.settings.confettiCannons.firstIndex(where: { $0.id == id }) else { return }
                    let ang = Float(atan2(val.location.y - anchorView.y, val.location.x - anchorView.x))
                    engine.settings.confettiCannons[idx].angle = ang
                case .paintHeadMask:
                    engine.paintHeadMask(at: normPt, radiusNorm: headMaskBrushSize, add: headMaskBrushAdd, commit: false)
                }
            }
            .onEnded { val in
                if case .paintHeadMask = activeDrag {
                    let endNorm = viewPointToImageNorm(
                        val.location,
                        imageRect: rect,
                        zoomScale: zoomScale,
                        anchorPoint: anchorPoint,
                        panOffset: panOffset
                    )
                    engine.paintHeadMask(at: endNorm, radiusNorm: headMaskBrushSize, add: headMaskBrushAdd, commit: true)
                } else if case .drawFreehand = activeDrag {
                    if drawingPoints.count >= 5 {
                        engine.addFreehandRegion(points: drawingPoints)
                    }
                    drawingPoints.removeAll()
                    isFreehandMode = false
                } else if case .drawFreehandBreathing = activeDrag {
                    if drawingPoints.count >= 5 {
                        engine.setFreehandBreathingRegion(points: drawingPoints)
                    }
                    drawingPoints.removeAll()
                    isFreehandBreathingMode = false
                }
                activeDrag = .none
            }
    }

    // MARK: - Bottom Control Dock

    private var bottomDock: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(MotionEditorTab.allCases) { tab in
                    Button {
                        activeTab = tab
                    } label: {
                        Text(tab.rawValue)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(activeTab == tab ? .black : .white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(activeTab == tab ? Color.white : Color.white.opacity(0.12))
                            .clipShape(Capsule())
                    }
                }
            }

            Group {
                switch activeTab {
                case .regions: regionsTab
                case .physics: physicsTab
                case .face: faceTab
                case .vfx: vfxTab
                case .export: exportTab
                }
            }
            .frame(minHeight: 170)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color(white: 0.08).ignoresSafeArea(edges: .bottom))
    }

    private func safeRegionBinding(
        id: UUID,
        get: @escaping (MotionRegion) -> Float,
        set: @escaping (inout MotionRegion, Float) -> Void
    ) -> Binding<Float> {
        Binding(
            get: {
                guard let r = engine.regions.first(where: { $0.id == id }) else { return 0.13 }
                return get(r)
            },
            set: { newVal in
                guard let idx = engine.regions.firstIndex(where: { $0.id == id }) else { return }
                set(&engine.regions[idx], newVal)
            }
        )
    }

    private var regionsTab: some View {
        VStack(spacing: 9) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button {
                        isFreehandMode = false
                        isPokeMode = false
                        engine.addCircleRegion()
                    } label: {
                        Label("Thêm vòng tròn", systemImage: "plus.circle")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(Color.blue.opacity(0.85)).foregroundColor(.white).clipShape(Capsule())
                    }

                    Button {
                        isFreehandMode.toggle()
                        isPokeMode = false
                        drawingPoints.removeAll()
                    } label: {
                        Label(isFreehandMode ? "Đang vẽ tay..." : "Vẽ tay", systemImage: "scribble.variable")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(isFreehandMode ? Color.cyan : Color.white.opacity(0.15))
                            .foregroundColor(isFreehandMode ? .black : .white)
                            .clipShape(Capsule())
                    }

                    Button {
                        engine.addTwoDefaultCircles()
                    } label: {
                        Label("2 vòng mặc định", systemImage: "circle.grid.2x1")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(Color.white.opacity(0.15)).foregroundColor(.white).clipShape(Capsule())
                    }

                    Button(role: .destructive) {
                        engine.deleteSelectedRegion()
                    } label: {
                        Label("Xóa vùng", systemImage: "trash")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(Color.red.opacity(0.75)).foregroundColor(.white).clipShape(Capsule())
                    }
                    .disabled(engine.selectedRegionID == nil || engine.regions.isEmpty)
                }
            }

            if let selID = engine.selectedRegionID,
               let selected = engine.regions.first(where: { $0.id == selID }),
               selected.kind == .circle {
                sliderRow(
                    title: "Kích thước vùng",
                    value: safeRegionBinding(
                        id: selID,
                        get: { Float($0.radiusX) },
                        set: { region, v in
                            let ratio = region.radiusY / max(0.01, region.radiusX)
                            region.radiusX = CGFloat(v)
                            region.radiusY = min(0.45, max(0.04, CGFloat(v) * ratio))
                        }
                    ),
                    range: 0.04...0.40,
                    label: "\(Int(selected.radiusX * 100))%"
                )
            }

            // Đàn hồi & độ mượt viền đồng bộ cho TẤT CẢ vòng tròn
            sliderRow(
                title: "Độ đàn hồi (Tất cả)",
                value: $engine.settings.elasticity,
                range: 0.15...1.0,
                label: "\(Int(engine.settings.elasticity * 100))%"
            )
            sliderRow(
                title: "Độ mượt viền",
                value: $engine.settings.softness,
                range: 0.1...1.0,
                label: "\(Int(engine.settings.softness * 100))%"
            )
        }
    }

    private var physicsTab: some View {
        VStack(spacing: 10) {
            Picker("Chế độ", selection: $engine.settings.driveMode) {
                ForEach(MotionDriveMode.allCases) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .pickerStyle(.segmented)

            if engine.settings.driveMode == .auto || engine.settings.driveMode == .hybrid {
                Picker("Kiểu tự động", selection: $engine.settings.autoPattern) {
                    ForEach(MotionAutoPattern.allCases) { p in
                        Text(p.rawValue).tag(p)
                    }
                }
                .pickerStyle(.segmented)
            }

            if engine.settings.driveMode != .off {
                sliderRow(
                    title: "Rung nhiều / ít",
                    value: $engine.settings.intensity,
                    range: 0.1...2.0,
                    label: String(format: "%.1fx", engine.settings.intensity)
                )
                sliderRow(
                    title: "Nhanh / chậm",
                    value: $engine.settings.speed,
                    range: 0.25...3.0,
                    label: String(format: "%.1fx", engine.settings.speed)
                )
            } else {
                Text("Đã tắt rung vùng. Chỉ giữ hiệu ứng Mặt & Tóc.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.vertical, 14)
            }
        }
    }

    private var faceTab: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 9) {
                faceHeaderSection
                faceBlinkSmileBreathSection
                faceHeadTurnSection
                faceLipSyncSection
                faceHairSection
            }
        }
        .frame(maxHeight: 205)
    }

    @ViewBuilder
    private var faceHeaderSection: some View {
        let allFaceAndHairOn = engine.settings.enableBlink
            && engine.settings.enableSmile
            && engine.settings.enableBreathing
            && engine.settings.enableWind
        HStack(spacing: 8) {
            Button {
                let target = !allFaceAndHairOn
                if target {
                    engine.ensureEditableFaceFeature()
                }
                engine.settings.enableBlink = target
                engine.settings.enableSmile = target
                engine.settings.enableBreathing = target
                engine.settings.enableWind = target
            } label: {
                Label(allFaceAndHairOn ? "Tắt tất cả" : "Bật tất cả", systemImage: allFaceAndHairOn ? "sparkles.slash" : "sparkles")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(allFaceAndHairOn ? Color.gray.opacity(0.45) : Color.cyan)
                    .foregroundColor(allFaceAndHairOn ? .white : .black)
                    .clipShape(Capsule())
            }
            Spacer()
            Text("Mắt + Cười + Thở + Tóc VFX")
                .font(.caption2)
                .foregroundColor(.white.opacity(0.65))
        }

        HStack(spacing: 8) {
            Text(engine.isDetectingFaces
                 ? "Đang nhận diện..."
                 : (engine.faces.isEmpty ? "Chưa thấy mặt" : "Đã nhận diện \(engine.faces.count) mặt"))
                .font(.caption)
                .foregroundColor(engine.faces.isEmpty ? .orange : .green)

            Spacer()

            Button {
                engine.ensureEditableFaceFeature()
                if let f = engine.faces.first {
                    eyeZoomAnchor = CGPoint(
                        x: (f.leftEyeCenter.x + f.rightEyeCenter.x) * 0.5,
                        y: (f.leftEyeCenter.y + f.rightEyeCenter.y) * 0.5 + 0.04
                    )
                }
                isCalibratingEyes.toggle()
            } label: {
                Label(isCalibratingEyes ? "Thu nhỏ lại" : "Chỉnh vị trí 2 mắt", systemImage: "viewfinder")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(isCalibratingEyes ? Color.cyan : Color.white.opacity(0.16))
                    .foregroundColor(isCalibratingEyes ? .black : .cyan)
                    .clipShape(Capsule())
            }

            Button("Quét lại") {
                engine.detectFaces()
            }
            .font(.caption.weight(.semibold))
            .foregroundColor(.white.opacity(0.85))
        }
    }

    @ViewBuilder
    private var faceBlinkSmileBreathSection: some View {
        Toggle("Chớp mắt tự nhiên", isOn: $engine.settings.enableBlink)
            .font(.subheadline)
            .foregroundColor(.white)

        if engine.settings.enableBlink {
            sliderRow(
                title: "Độ rộng chớp",
                value: $engine.settings.blinkStrength,
                range: 0.4...1.6,
                label: engine.settings.blinkStrength < 0.8 ? "Nhẹ" : (engine.settings.blinkStrength > 1.25 ? "Rộng" : "Vừa")
            )
            sliderRow(
                title: "Chu kỳ chớp",
                value: $engine.settings.blinkInterval,
                range: 1.5...6.0,
                label: String(format: "%.1fs", engine.settings.blinkInterval)
            )
        }

        Toggle("Mỉm cười nhẹ (tự lặp)", isOn: $engine.settings.enableSmile)
            .font(.subheadline)
            .foregroundColor(.white)

        if engine.settings.enableSmile {
            sliderRow(
                title: "Mức độ cười",
                value: $engine.settings.smileIntensity,
                range: 0.15...1.0,
                label: "\(Int(engine.settings.smileIntensity * 100))%"
            )
            sliderRow(
                title: "Chu kỳ cười",
                value: $engine.settings.smileInterval,
                range: 2.5...8.0,
                label: String(format: "%.1fs", engine.settings.smileInterval)
            )
        }

        Divider().background(Color.white.opacity(0.2))

        Toggle("Nhịp thở nhẹ (Cổ → Ngực)", isOn: $engine.settings.enableBreathing)
            .font(.subheadline)
            .foregroundColor(.white)

        if engine.settings.enableBreathing {
            Text(engine.settings.breathingDeleted
                 ? "Đã xóa vùng thở. Nhấn \"Vẽ tay vùng thở\" hoặc \"Tạo lại vòng thở\" bên dưới."
                 : (engine.settings.breathingFreehandPoints.isEmpty
                    ? "Kéo tâm để di chuyển, kéo 4 góc để phóng to/thu nhỏ 4 chiều"
                    : "Vùng thở vẽ tay: chạm bên trong để kéo di chuyển"))
                .font(.caption2)
                .foregroundColor(engine.settings.breathingDeleted ? .orange : .mint)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                Button {
                    isFreehandMode = false
                    isPokeMode = false
                    isFreehandBreathingMode.toggle()
                    drawingPoints.removeAll()
                } label: {
                    Label(isFreehandBreathingMode ? "Đang vẽ..." : "Vẽ tay vùng thở", systemImage: "scribble.variable")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(isFreehandBreathingMode ? Color.mint : Color.white.opacity(0.16))
                        .foregroundColor(isFreehandBreathingMode ? .black : .mint)
                        .clipShape(Capsule())
                }

                if engine.settings.breathingDeleted {
                    Button {
                        engine.restoreDefaultBreathingRegion()
                    } label: {
                        Label("Tạo lại vòng thở", systemImage: "plus.circle.fill")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.cyan)
                            .foregroundColor(.black)
                            .clipShape(Capsule())
                    }
                } else {
                    Button(role: .destructive) {
                        isFreehandBreathingMode = false
                        engine.deleteBreathingRegion()
                    } label: {
                        Label("Xóa vùng thở", systemImage: "trash")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.red.opacity(0.75))
                            .foregroundColor(.white)
                            .clipShape(Capsule())
                    }
                }
                Spacer()
            }
            sliderRow(
                title: "Độ sâu thở",
                value: $engine.settings.breathingIntensity,
                range: 0.1...1.5,
                label: String(format: "%.1fx", engine.settings.breathingIntensity)
            )
            sliderRow(
                title: "Nhịp thở",
                value: $engine.settings.breathingSpeed,
                range: 0.5...2.0,
                label: String(format: "%.1fx", engine.settings.breathingSpeed)
            )
        }
    }

    @ViewBuilder
    private var faceHeadTurnSection: some View {
        Divider().background(Color.white.opacity(0.2))

        Toggle("Xoay đầu nhẹ theo chu kỳ", isOn: $engine.settings.enableHeadTurn)
            .font(.subheadline)
            .foregroundColor(.white)

        if engine.settings.enableHeadTurn {
            Picker("Hướng xoay", selection: $engine.settings.headTurnDirection) {
                Text("Trái & Phải").tag(0)
                Text("Qua Trái").tag(1)
                Text("Qua Phải").tag(2)
            }
            .pickerStyle(.segmented)
            sliderRow(
                title: "Góc xoay",
                value: $engine.settings.headTurnAngle,
                range: 0.15...1.0,
                label: "\(Int(engine.settings.headTurnAngle * 100))%"
            )
            sliderRow(
                title: "Tốc độ xoay",
                value: $engine.settings.headTurnSpeed,
                range: 0.3...2.0,
                label: String(format: "%.1fx", engine.settings.headTurnSpeed)
            )
            HStack(spacing: 8) {
                Button {
                    isFreehandMode = false
                    isFreehandBreathingMode = false
                    isPokeMode = false
                    isCalibratingEyes = false
                    isEditingHeadMask.toggle()
                } label: {
                    Label(isEditingHeadMask ? "Đang sửa viền" : "Sửa viền Đầu & Tóc", systemImage: "paintbrush.pointed.fill")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(isEditingHeadMask ? Color.cyan : Color.white.opacity(0.16))
                        .foregroundColor(isEditingHeadMask ? .black : .cyan)
                        .clipShape(Capsule())
                }

                Button {
                    engine.generateAutoHeadMask(force: true)
                } label: {
                    Label("Tự nhận dạng lại", systemImage: "person.crop.circle.badge.checkmark")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.16))
                        .foregroundColor(.white)
                        .clipShape(Capsule())
                }
                Spacer()
            }
            if isEditingHeadMask {
                Picker("Chế độ cọ", selection: $headMaskBrushAdd) {
                    Text("Tô thêm Đầu/Tóc (+)").tag(true)
                    Text("Tẩy bớt Nền (-)").tag(false)
                }
                .pickerStyle(.segmented)
                sliderRow(
                    title: "Cỡ cọ",
                    value: Binding(
                        get: { Float(headMaskBrushSize) },
                        set: { headMaskBrushSize = CGFloat($0) }
                    ),
                    range: 0.02...0.16,
                    label: "\(Int(headMaskBrushSize * 100))%"
                )
            }
        }
    }

    @ViewBuilder
    private var faceLipSyncSection: some View {
        Divider().background(Color.white.opacity(0.2))

        Toggle("Nhép miệng theo giọng nói (TTS)", isOn: $engine.settings.enableLipSync)
            .font(.subheadline)
            .foregroundColor(.white)

        if engine.settings.enableLipSync {
            HStack(spacing: 8) {
                Button {
                    showingVoicePicker = true
                } label: {
                    Label(
                        engine.settings.voiceFilename ?? "Chọn file giọng nói (TTS)...",
                        systemImage: "waveform.and.mic"
                    )
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.cyan.opacity(0.22))
                    .foregroundColor(.cyan)
                    .clipShape(Capsule())
                }
                Spacer()
                if engine.settings.voiceFilename != nil {
                    Button("Bỏ chọn") {
                        engine.settings.voiceFilename = nil
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.red)
                }
            }
            sliderRow(
                title: "Độ mở miệng",
                value: $engine.settings.lipSyncIntensity,
                range: 0.4...1.6,
                label: String(format: "%.1fx", engine.settings.lipSyncIntensity)
            )
        }
    }

    @ViewBuilder
    private var faceHairSection: some View {
        Divider().background(Color.white.opacity(0.2))

        Toggle("VFX Tóc con đen bay nhẹ", isOn: $engine.settings.enableWind)
            .font(.subheadline)
            .foregroundColor(.white)

        if engine.settings.enableWind {
            Text("Chạm chấm cam để chọn, dùng 4 nút mũi tên bên dưới để nhích từng bước (\(engine.settings.hairClusters.count)/7 cụm).")
                .font(.caption2)
                .foregroundColor(.orange)

            HStack(spacing: 8) {
                Button {
                    engine.addHairCluster()
                } label: {
                    Label("Thêm cụm tóc", systemImage: "plus.circle.fill")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Color.orange).foregroundColor(.black).clipShape(Capsule())
                }
                .disabled(engine.settings.hairClusters.count >= 7)

                Button(role: .destructive) {
                    engine.deleteSelectedHairCluster()
                } label: {
                    Label("Xóa cụm tóc", systemImage: "trash")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Color.red.opacity(0.75)).foregroundColor(.white).clipShape(Capsule())
                }
                .disabled(engine.settings.hairClusters.count <= 1 || engine.selectedHairClusterID == nil)
            }

            if let selClusterID = engine.selectedHairClusterID ?? engine.settings.hairClusters.first?.id,
               let selCluster = engine.settings.hairClusters.first(where: { $0.id == selClusterID }) {
                hairClusterEditorBox(selClusterID: selClusterID, selCluster: selCluster)
            }

            Picker("Hướng gió", selection: $engine.settings.windDirection) {
                ForEach(WindDirection.allCases) { d in
                    Text(d.rawValue).tag(d)
                }
            }
            .pickerStyle(.segmented)
            sliderRow(
                title: "Độ mạnh gió",
                value: $engine.settings.windIntensity,
                range: 0.1...3.0,
                label: String(format: "%.1fx", engine.settings.windIntensity)
            )
            sliderRow(
                title: "Tốc độ gió",
                value: $engine.settings.windSpeed,
                range: 0.3...2.5,
                label: String(format: "%.1fx", engine.settings.windSpeed)
            )
        }
    }

    private func hairClusterEditorBox(selClusterID: UUID, selCluster: HairCluster) -> some View {
        HStack(spacing: 14) {
            VStack(spacing: 4) {
                dpadButton(icon: "chevron.up") {
                    engine.selectedHairClusterID = selClusterID
                    engine.nudgeSelectedHairCluster(dx: 0, dy: -0.012)
                }
                HStack(spacing: 18) {
                    dpadButton(icon: "chevron.left") {
                        engine.selectedHairClusterID = selClusterID
                        engine.nudgeSelectedHairCluster(dx: -0.012, dy: 0)
                    }
                    dpadButton(icon: "chevron.right") {
                        engine.selectedHairClusterID = selClusterID
                        engine.nudgeSelectedHairCluster(dx: 0.012, dy: 0)
                    }
                }
                dpadButton(icon: "chevron.down") {
                    engine.selectedHairClusterID = selClusterID
                    engine.nudgeSelectedHairCluster(dx: 0, dy: 0.012)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                sliderRow(
                    title: "Sợi cụm này",
                    value: Binding(
                        get: {
                            Float(engine.settings.hairClusters.first(where: { $0.id == selClusterID })?.strandCount ?? 80)
                        },
                        set: { newVal in
                            guard let idx = engine.settings.hairClusters.firstIndex(where: { $0.id == selClusterID }) else { return }
                            engine.settings.hairClusters[idx].strandCount = Int((newVal / 5).rounded() * 5)
                        }
                    ),
                    range: 10...200,
                    label: "\(selCluster.strandCount) sợi"
                )
                Toggle("Gom gọn phần trên đầu", isOn: Binding(
                    get: {
                        engine.settings.hairClusters.first(where: { $0.id == selClusterID })?.gatherRoot ?? false
                    },
                    set: { newVal in
                        guard let idx = engine.settings.hairClusters.firstIndex(where: { $0.id == selClusterID }) else { return }
                        engine.settings.hairClusters[idx].gatherRoot = newVal
                    }
                ))
                .font(.caption2.weight(.semibold))
                .foregroundColor(.white)
            }
        }
        .padding(8)
        .background(Color.white.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func dpadButton(icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.caption.weight(.bold))
                .foregroundColor(.white)
                .frame(width: 28, height: 26)
                .background(Color.orange.opacity(0.85))
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    private var vfxTab: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 9) {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    vfxToggleButton(title: "Khói sương mù", icon: "cloud.fog.fill", isOn: $engine.settings.vfxFog)
                    vfxToggleButton(title: "Lá rơi (Lá thật)", icon: "leaf.fill", isOn: $engine.settings.vfxLeaves)
                    vfxToggleButton(title: "Nắng & Mây bay", icon: "sun.max.fill", isOn: $engine.settings.vfxSunClouds)
                    vfxToggleButton(title: "Flash phóng viên", icon: "camera.aperture", isOn: $engine.settings.vfxFlash)
                    vfxToggleButton(title: "Tuyết rơi", icon: "snowflake", isOn: $engine.settings.vfxSnow)
                    vfxToggleButton(title: "Mưa rơi", icon: "cloud.rain.fill", isOn: $engine.settings.vfxRain)
                    vfxToggleButton(title: "Pháo hoa giấy sân khấu", icon: "sparkles", isOn: $engine.settings.vfxFireworks)
                }

                if engine.settings.vfxFog {
                    sliderRow(title: "Độ dày khói", value: $engine.settings.vfxFogIntensity, range: 0.2...1.8, label: String(format: "%.1fx", engine.settings.vfxFogIntensity))
                    HStack(spacing: 8) {
                        Text("Vùng khói")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.85))
                            .frame(width: 82, alignment: .leading)
                        Slider(value: $engine.settings.vfxFogHeight, in: 0.20...1.0)
                            .tint(.cyan)
                        Button("25% dưới") { engine.settings.vfxFogHeight = 0.25 }
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7).padding(.vertical, 4)
                            .background(engine.settings.vfxFogHeight <= 0.35 ? Color.cyan : Color.white.opacity(0.15))
                            .foregroundColor(engine.settings.vfxFogHeight <= 0.35 ? .black : .white)
                            .clipShape(Capsule())
                        Button("Full") { engine.settings.vfxFogHeight = 1.0 }
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7).padding(.vertical, 4)
                            .background(engine.settings.vfxFogHeight >= 0.95 ? Color.cyan : Color.white.opacity(0.15))
                            .foregroundColor(engine.settings.vfxFogHeight >= 0.95 ? .black : .white)
                            .clipShape(Capsule())
                    }
                }
                if engine.settings.vfxLeaves {
                    sliderRow(title: "Độ sáng lá", value: $engine.settings.vfxLeavesIntensity, range: 0.2...1.5, label: String(format: "%.1fx", engine.settings.vfxLeavesIntensity))
                    sliderRow(
                        title: "Số lượng lá",
                        value: Binding(
                            get: { Float(engine.settings.vfxLeavesCount) },
                            set: { engine.settings.vfxLeavesCount = Int(($0 / 5).rounded() * 5) }
                        ),
                        range: 10...160,
                        label: "\(engine.settings.vfxLeavesCount) lá"
                    )
                }
                if engine.settings.vfxSunClouds {
                    sliderRow(title: "Độ sáng nắng", value: $engine.settings.vfxSunCloudsIntensity, range: 0.2...1.8, label: String(format: "%.1fx", engine.settings.vfxSunCloudsIntensity))
                }
                if engine.settings.vfxFlash {
                    sliderRow(title: "Độ chói Flash", value: $engine.settings.vfxFlashIntensity, range: 0.2...1.8, label: String(format: "%.1fx", engine.settings.vfxFlashIntensity))
                }
                if engine.settings.vfxSnow {
                    sliderRow(title: "Mật độ tuyết", value: $engine.settings.vfxSnowIntensity, range: 0.2...1.8, label: String(format: "%.1fx", engine.settings.vfxSnowIntensity))
                }
                if engine.settings.vfxRain {
                    sliderRow(title: "Mật độ mưa", value: $engine.settings.vfxRainIntensity, range: 0.2...1.8, label: String(format: "%.1fx", engine.settings.vfxRainIntensity))
                }
                if engine.settings.vfxFireworks {
                    Text("Kéo chấm hồng để đặt vị trí ống pháo (\(engine.settings.confettiCannons.count)/6), kéo chấm vàng để chỉnh góc bắn.")
                        .font(.caption2)
                        .foregroundColor(.pink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 8) {
                        Button {
                            engine.addConfettiCannon()
                        } label: {
                            Label("Thêm ống pháo", systemImage: "plus.circle.fill")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Color.pink).foregroundColor(.white).clipShape(Capsule())
                        }
                        .disabled(engine.settings.confettiCannons.count >= 6)

                        Button(role: .destructive) {
                            engine.deleteSelectedConfettiCannon()
                        } label: {
                            Label("Xóa ống pháo", systemImage: "trash")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Color.red.opacity(0.75)).foregroundColor(.white).clipShape(Capsule())
                        }
                        .disabled(engine.settings.confettiCannons.count <= 1)
                        Spacer()
                    }
                    sliderRow(title: "Độ dày pháo giấy", value: $engine.settings.vfxFireworksIntensity, range: 0.2...1.8, label: String(format: "%.1fx", engine.settings.vfxFireworksIntensity))
                }
            }
        }
        .frame(maxHeight: 205)
    }

    private func vfxToggleButton(title: String, icon: String, isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(isOn.wrappedValue ? Color.cyan : Color.white.opacity(0.14))
            .foregroundColor(isOn.wrappedValue ? .black : .white)
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    private var exportTab: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Thời lượng")
                    .font(.caption)
                    .foregroundColor(.white)
                Spacer()
                Picker("Thời lượng", selection: $engine.settings.exportDuration) {
                    Text("3s").tag(3.0)
                    Text("6s").tag(6.0)
                    Text("10s").tag(10.0)
                }
                .pickerStyle(.segmented)
                .frame(width: 190)
            }

            HStack {
                Text("Độ phân giải")
                    .font(.caption)
                    .foregroundColor(.white)
                Spacer()
                Picker("Độ phân giải", selection: $exportHeight) {
                    Text("720p").tag(720)
                    Text("1080p").tag(1080)
                }
                .pickerStyle(.segmented)
                .frame(width: 190)
            }

            Toggle("Lưu thêm vào Bộ sưu tập iPhone", isOn: $alsoSaveToPhotos)
                .font(.caption)
                .foregroundColor(.white)

            Button {
                startExport()
            } label: {
                Label("Xuất Video MP4 vào Album", systemImage: "square.and.arrow.down.fill")
                    .font(.subheadline.weight(.bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color.blue)
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .disabled(isExporting)
        }
    }

    private var exportOverlay: some View {
        ZStack {
            Color.black.opacity(0.72).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView(value: exportProgress)
                    .progressViewStyle(.linear)
                    .tint(.cyan)
                    .frame(width: 220)
                Text("Đang xuất MP4... \(Int(exportProgress * 100))%")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
            }
            .padding(24)
            .background(Color(white: 0.14))
            .clipShape(RoundedRectangle(cornerRadius: 16))
        }
    }

    private func sliderRow(title: String, value: Binding<Float>, range: ClosedRange<Float>, label: String) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.caption)
                .foregroundColor(.white.opacity(0.85))
                .frame(width: 112, alignment: .leading)
            Slider(value: value, in: range)
                .tint(.cyan)
            Text(label)
                .font(.caption.monospacedDigit())
                .foregroundColor(.cyan)
                .frame(width: 48, alignment: .trailing)
        }
    }

    private func startExport() {
        isExporting = true
        exportProgress = 0
        Task {
            do {
                let tempURL = try await engine.exportMP4(
                    resolutionHeight: exportHeight,
                    fps: 30,
                    durationSeconds: engine.settings.exportDuration
                ) { prog in
                    Task { @MainActor in
                        exportProgress = prog
                    }
                }

                let targetDir: URL
                if let albumName = item.albumName, !albumName.isEmpty {
                    targetDir = dataManager.dataDirectoryURL.appendingPathComponent(albumName, isDirectory: true)
                } else {
                    targetDir = dataManager.dataDirectoryURL
                }
                try? FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

                let baseName = item.url.deletingPathExtension().lastPathComponent
                let finalName = "\(baseName)_motion_\(Int(Date().timeIntervalSince1970)).mp4"
                let destURL = targetDir.appendingPathComponent(finalName)
                try? FileManager.default.removeItem(at: destURL)
                try FileManager.default.moveItem(at: tempURL, to: destURL)

                if alsoSaveToPhotos {
                    let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                    if status == .authorized || status == .limited {
                        try? await PHPhotoLibrary.shared().performChanges {
                            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: destURL)
                        }
                    }
                }

                dataManager.reloadData()
                onExportedVideo?(destURL)
                isExporting = false
                exportAlertMessage = "Đã xuất video MP4 vào album thành công: \(finalName)"
            } catch {
                isExporting = false
                exportAlertMessage = "Lỗi xuất video: \(error.localizedDescription)"
            }
        }
    }

    private func fittedRect(for contentSize: CGSize, in containerSize: CGSize) -> CGRect {
        guard contentSize.width > 0, contentSize.height > 0,
              containerSize.width > 0, containerSize.height > 0 else {
            return CGRect(origin: .zero, size: containerSize)
        }
        let scale = min(containerSize.width / contentSize.width, containerSize.height / contentSize.height)
        let w = contentSize.width * scale
        let h = contentSize.height * scale
        return CGRect(
            x: (containerSize.width - w) * 0.5,
            y: (containerSize.height - h) * 0.5,
            width: w,
            height: h
        )
    }
}

/// Trình phát Motion tự động khi duyệt ảnh trong MediaViewerView (nạp bất đồng bộ & chỉ giữ 1 engine cho trang đang xem)
struct SavedPhotoMotionPlayerView: View {
    let url: URL
    let isActive: Bool
    let isFullScreenFill: Bool
    var onSingleTap: () -> Void

    @AppStorage("selectedMotionMusicFilename") private var selectedMotionMusicFilename: String = ""
    @AppStorage("selectedMotionMusicListJSON") private var selectedMotionMusicListJSON: String = "[]"
    @AppStorage("motionMusicEnabled") private var motionMusicEnabled: Bool = true
    @State private var engine: PhotoMotionEngine?
    @State private var fallbackImage: UIImage?
    @StateObject private var musicPlayer = MotionMusicLoopPlayer()
    @StateObject private var voicePlayer = MotionVoiceLoopPlayer()

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let engine, isActive {
                    let rect = fittedOrFilledRect(
                        contentSize: engine.imageSize,
                        containerSize: geo.size,
                        fill: isFullScreenFill
                    )
                    MotionMetalCanvas(engine: engine)
                        .frame(width: rect.width, height: rect.height)
                        .position(x: geo.size.width * 0.5, y: geo.size.height * 0.5)
                } else if let fallbackImage {
                    let rect = fittedOrFilledRect(
                        contentSize: fallbackImage.size,
                        containerSize: geo.size,
                        fill: isFullScreenFill
                    )
                    Image(uiImage: fallbackImage)
                        .resizable()
                        .frame(width: rect.width, height: rect.height)
                        .position(x: geo.size.width * 0.5, y: geo.size.height * 0.5)
                } else {
                    ProgressView().tint(.white)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture {
                onSingleTap()
            }
        }
        .ignoresSafeArea()
        .task(id: isActive) {
            if isActive {
                if fallbackImage == nil {
                    fallbackImage = await Task.detached(priority: .userInitiated) {
                        PhotoMotionEngine.loadOptimizedImage(from: url, maxDimension: 1500)
                    }.value
                }
                if engine == nil, let img = fallbackImage {
                    let eng = PhotoMotionEngine(image: img, sourceURL: url)
                    eng.isPlaying = true
                    eng.startSensors()
                    engine = eng
                } else {
                    engine?.isPlaying = true
                    engine?.startSensors()
                }
                musicPlayer.sync(filename: selectedMotionMusicFilename, randomListJSON: selectedMotionMusicListJSON, enabled: motionMusicEnabled, isPlaying: true)
                voicePlayer.sync(engine: engine, isPlaying: true)
            } else {
                engine?.isPlaying = false
                engine?.stopSensors()
                engine = nil
                musicPlayer.stop()
                voicePlayer.stop()
                if fallbackImage == nil {
                    fallbackImage = await Task.detached(priority: .utility) {
                        PhotoMotionEngine.loadOptimizedImage(from: url, maxDimension: 1500)
                    }.value
                }
            }
        }
        .onDisappear {
            engine?.isPlaying = false
            engine?.stopSensors()
            engine = nil
            musicPlayer.stop()
            voicePlayer.stop()
        }
        .onChange(of: motionMusicEnabled) { _ in
            musicPlayer.sync(filename: selectedMotionMusicFilename, randomListJSON: selectedMotionMusicListJSON, enabled: motionMusicEnabled, isPlaying: isActive)
        }
        .onChange(of: selectedMotionMusicListJSON) { newList in
            musicPlayer.sync(filename: selectedMotionMusicFilename, randomListJSON: newList, enabled: motionMusicEnabled, isPlaying: isActive)
        }
    }

    private func fittedOrFilledRect(contentSize: CGSize, containerSize: CGSize, fill: Bool) -> CGRect {
        guard contentSize.width > 0, contentSize.height > 0,
              containerSize.width > 0, containerSize.height > 0 else {
            return CGRect(origin: .zero, size: containerSize)
        }
        let scale = fill
            ? max(containerSize.width / contentSize.width, containerSize.height / contentSize.height)
            : min(containerSize.width / contentSize.width, containerSize.height / contentSize.height)
        let w = contentSize.width * scale
        let h = contentSize.height * scale
        return CGRect(
            x: (containerSize.width - w) * 0.5,
            y: (containerSize.height - h) * 0.5,
            width: w,
            height: h
        )
    }
}

/// Sheet chọn hoặc nhập file giọng nói (TTS) cho hiệu ứng nhép miệng
struct MotionVoicePickerSheet: View {
    @EnvironmentObject private var dataManager: DataManager
    @Environment(\.dismiss) private var dismiss
    @Binding var selectedFilename: String?
    @State private var showingImporter: Bool = false

    var body: some View {
        NavigationView {
            List {
                Section("File giọng nói đã tạo / đã lưu") {
                    if dataManager.voiceFiles.isEmpty {
                        Text("Chưa có file giọng nói nào. Bạn có thể tạo giọng AI trong Cài đặt hoặc bấm \"Nhập từ Tệp\" bên dưới.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(dataManager.voiceFiles, id: \.self) { fileURL in
                            let name = fileURL.lastPathComponent
                            Button {
                                selectedFilename = name
                                dismiss()
                            } label: {
                                HStack {
                                    Image(systemName: "waveform")
                                        .foregroundColor(.cyan)
                                    Text(name)
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                    Spacer()
                                    if selectedFilename == name {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundColor(.cyan)
                                    }
                                }
                            }
                        }
                    }
                }

                Section {
                    Button {
                        showingImporter = true
                    } label: {
                        Label("Nhập file giọng nói từ Tệp (MP3/M4A/WAV)...", systemImage: "folder.badge.plus")
                    }
                }
            }
            .navigationTitle("Chọn giọng nói nhép miệng")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [.audio],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let first = urls.first {
                    let count = dataManager.importVoiceFiles(from: [first])
                    if count > 0, let newest = dataManager.voiceFiles.last {
                        selectedFilename = newest.lastPathComponent
                        dismiss()
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .navigationViewStyle(.stack)
    }
}
