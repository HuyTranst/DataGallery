import Foundation
import SwiftUI
import AVFoundation

/// ViewModel trung tâm của trình Biên tập Video: quản lý Project, Undo/Redo, Real-time Preview đa track (Hình + Âm thanh) và mọi thao tác Timeline
@MainActor
final class VideoEditorViewModel: ObservableObject {
    @Published var project: VideoProject
    @Published var currentTime: Double = 0.0
    @Published var isPlaying: Bool = false
    @Published var previewImage: UIImage? = nil
    @Published var pixelsPerSecond: CGFloat = 56.0
    @Published var isProcessingReverse: Bool = false
    @Published var isExtractingAudio: Bool = false
    @Published var statusBanner: String? = nil

    // Lựa chọn hiện tại trên Timeline
    @Published var selectedVideoClipID: UUID? = nil
    @Published var selectedAudioClipID: UUID? = nil
    @Published var selectedEffectClipID: UUID? = nil
    @Published var selectedTextClipID: UUID? = nil

    // Copy / Paste & Undo / Redo
    @Published private(set) var undoStack: [VideoProject] = []
    @Published private(set) var redoStack: [VideoProject] = []
    @Published var copiedVideoClip: VideoTimelineClip? = nil

    private let frameProvider = VideoTimelineFrameProvider()
    private var playbackTimer: Timer?
    private var renderTask: Task<Void, Never>?
    private var lastTickDate: Date = Date()

    // Audio Preview Players
    private var originalAudioPlayer: AVPlayer?
    private var activeOriginalClipID: UUID?
    private var bgAudioPlayers: [UUID: AVPlayer] = [:]

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    var selectedVideoClip: VideoTimelineClip? {
        guard let id = selectedVideoClipID else { return project.videoClips.first }
        return project.videoClips.first(where: { $0.id == id }) ?? project.videoClips.first
    }

    var selectedAudioClip: AudioTimelineClip? {
        guard let id = selectedAudioClipID else { return project.audioClips.first }
        return project.audioClips.first(where: { $0.id == id })
    }

    var selectedEffectClip: EffectTimelineClip? {
        guard let id = selectedEffectClipID else { return project.effectClips.first }
        return project.effectClips.first(where: { $0.id == id })
    }

    var selectedTextClip: TextTimelineClip? {
        guard let id = selectedTextClipID else { return project.textClips.first }
        return project.textClips.first(where: { $0.id == id })
    }

    init(project: VideoProject) {
        self.project = project
        self.selectedVideoClipID = project.videoClips.first?.id
        refreshPreviewFrame()
    }

    deinit {
        playbackTimer?.invalidate()
    }

    // MARK: - Lưu dự án & Undo / Redo

    func commitMutation(_ mutation: (inout VideoProject) -> Void) {
        undoStack.append(project)
        if undoStack.count > 30 { undoStack.removeFirst() }
        redoStack.removeAll()
        mutation(&project)
        project.updatedAt = Date()
        clampCurrentTime()
        VideoProjectStore.shared.saveProject(project)
        refreshPreviewFrame()
    }

    /// Cập nhật trực tiếp trong khi người dùng đang kéo trên Timeline / Preview (không spam Undo stack)
    func applyLiveMutation(_ mutation: (inout VideoProject) -> Void, refreshPreview: Bool = true) {
        mutation(&project)
        if refreshPreview {
            refreshPreviewFrame()
        }
    }

    /// Ghi nhận 1 bước Undo duy nhất và lưu dự án sau khi kết thúc thao tác kéo
    func finishLiveMutation(previousSnapshot: VideoProject) {
        if previousSnapshot != project {
            undoStack.append(previousSnapshot)
            if undoStack.count > 30 { undoStack.removeFirst() }
            redoStack.removeAll()
            project.updatedAt = Date()
            clampCurrentTime()
            VideoProjectStore.shared.saveProject(project)
            refreshPreviewFrame()
        }
    }

    /// Tìm đoạn Video/Ảnh đang nằm dưới vạch trắng hiện tại (ưu tiên clip đang chọn nếu có)
    var activeVideoClipAtPlayhead: VideoTimelineClip? {
        let placements = project.computedVideoClipRanges()
        if let active = placements.first(where: { currentTime >= $0.start && currentTime <= $0.end }) {
            return active.clip
        }
        return selectedVideoClip
    }

    /// Phóng to tràn khít khung hình (Aspect Fill) hoặc đưa về Vừa khung (1.0x) cho đoạn hiện tại
    func toggleFillFrameForActiveClip() {
        guard let target = activeVideoClipAtPlayhead else { return }
        selectedVideoClipID = target.id

        if abs(target.zoom - 1.0) > 0.08 || abs(target.offsetX) > 0.02 || abs(target.offsetY) > 0.02 {
            commitMutation { proj in
                if let idx = proj.videoClips.firstIndex(where: { $0.id == target.id }) {
                    proj.videoClips[idx].zoom = 1.0
                    proj.videoClips[idx].offsetX = 0.0
                    proj.videoClips[idx].offsetY = 0.0
                }
            }
            showBanner("Đã đưa về vừa khung (Fit 1.0x)")
            return
        }

        let url = VideoProjectStore.resolveURL(for: target.relativePath)
        let aspect = project.aspectRatio
        let rot = ((target.rotationDegrees % 360) + 360) % 360

        Task {
            var mediaSize = CGSize(width: 16, height: 9)
            if target.mediaKind == .image {
                if let uiImg = UIImage(contentsOfFile: url.path) {
                    mediaSize = uiImg.size
                }
            } else {
                let asset = AVURLAsset(url: url)
                if let track = (try? await asset.loadTracks(withMediaType: .video))?.first {
                    let nat = (try? await track.load(.naturalSize)) ?? mediaSize
                    let t = (try? await track.load(.preferredTransform)) ?? .identity
                    let applied = nat.applying(t)
                    mediaSize = CGSize(width: abs(applied.width), height: abs(applied.height))
                }
            }
            if rot == 90 || rot == 270 {
                mediaSize = CGSize(width: mediaSize.height, height: mediaSize.width)
            }

            let canvas = aspect.pixelSize(resolution: .p720)
            let fitScale = min(canvas.width / max(1, mediaSize.width), canvas.height / max(1, mediaSize.height))
            let fillScale = max(canvas.width / max(1, mediaSize.width), canvas.height / max(1, mediaSize.height))
            let neededZoom = max(1.0, min(4.0, Double(fillScale / max(0.0001, fitScale))))

            commitMutation { proj in
                if let idx = proj.videoClips.firstIndex(where: { $0.id == target.id }) {
                    proj.videoClips[idx].zoom = neededZoom
                    proj.videoClips[idx].offsetX = 0.0
                    proj.videoClips[idx].offsetY = 0.0
                }
            }
            showBanner(String(format: "Đã phóng đầy khung (Fill %.2fx)", neededZoom))
        }
    }

    func saveManually() {
        VideoProjectStore.shared.saveProject(project)
        showBanner("✓ Đã lưu dự án \"\(project.name)\"")
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(project)
        project = previous
        clampCurrentTime()
        VideoProjectStore.shared.saveProject(project)
        refreshPreviewFrame()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(project)
        project = next
        clampCurrentTime()
        VideoProjectStore.shared.saveProject(project)
        refreshPreviewFrame()
    }

    private func clampCurrentTime() {
        let total = max(0, project.totalDuration)
        if currentTime > total { currentTime = total }
        if currentTime < 0 { currentTime = 0 }
    }

    func showBanner(_ text: String) {
        withAnimation { statusBanner = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            if self?.statusBanner == text {
                withAnimation { self?.statusBanner = nil }
            }
        }
    }

    // MARK: - Phát thử Preview đa track (Video + Hiệu ứng + Chuyển cảnh + Chữ + Âm thanh)

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    func play() {
        guard project.totalDuration > 0.05 else { return }
        if currentTime >= project.totalDuration - 0.05 {
            currentTime = 0.0
        }
        isPlaying = true
        lastTickDate = Date()
        configureAudioSession()
        syncAudioPlayers(forceSeek: true)

        playbackTimer?.invalidate()
        playbackTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.onPlaybackTick()
            }
        }
    }

    func pause() {
        isPlaying = false
        playbackTimer?.invalidate()
        playbackTimer = nil
        stopAllAudioPlayers()
        refreshPreviewFrame()
    }

    func seek(to time: Double) {
        let clamped = min(max(0, time), max(0, project.totalDuration))
        currentTime = clamped
        if isPlaying {
            syncAudioPlayers(forceSeek: true)
        }
        refreshPreviewFrame()
    }

    func stepTime(by delta: Double) {
        seek(to: currentTime + delta)
    }

    private func onPlaybackTick() {
        guard isPlaying else { return }
        let now = Date()
        let dt = now.timeIntervalSince(lastTickDate)
        lastTickDate = now

        let nextTime = currentTime + dt
        if nextTime >= project.totalDuration {
            currentTime = project.totalDuration
            pause()
            return
        }
        currentTime = nextTime
        syncAudioPlayers(forceSeek: false)
        refreshPreviewFrame()
    }

    func refreshPreviewFrame() {
        renderTask?.cancel()
        let snapshot = project
        let time = currentTime
        let aspect = snapshot.aspectRatio
        let previewSize: CGSize
        switch aspect {
        case .portrait9x16: previewSize = CGSize(width: 450, height: 800)
        case .landscape16x9: previewSize = CGSize(width: 800, height: 450)
        case .square1x1: previewSize = CGSize(width: 560, height: 560)
        }

        let provider = frameProvider
        renderTask = Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled else { return }
            let ciFrame = provider.compositeFrame(for: snapshot, at: time, canvasSize: previewSize, isPreview: true)
            guard !Task.isCancelled else { return }
            let uiImg = VideoEffectRenderer.shared.renderToUIImage(ciFrame, size: previewSize)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self.previewImage = uiImg
            }
        }
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)
    }

    private func syncAudioPlayers(forceSeek: Bool) {
        guard isPlaying else {
            stopAllAudioPlayers()
            return
        }

        // 1. Âm thanh gốc của clip Video đang phát trên Track 1
        let placements = project.computedVideoClipRanges()
        if !project.muteAllOriginalAudio,
           let active = placements.first(where: { currentTime >= $0.start && currentTime < $0.end }),
           active.clip.mediaKind == .video,
           !active.clip.isMuted,
           !active.clip.isReversed,
           active.clip.volume > 0.01 {
            let clip = active.clip
            let localOffset = (currentTime - active.start) * max(0.25, clip.speed)
            let targetSec = min(clip.trimEnd, clip.trimStart + localOffset)

            if activeOriginalClipID != clip.id || originalAudioPlayer == nil {
                originalAudioPlayer?.pause()
                let url = VideoProjectStore.resolveURL(for: clip.relativePath)
                let p = AVPlayer(url: url)
                p.volume = Float(clip.volume)
                p.seek(to: CMTime(seconds: targetSec, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                p.playImmediately(atRate: Float(clip.speed))
                originalAudioPlayer = p
                activeOriginalClipID = clip.id
            } else if let p = originalAudioPlayer {
                p.volume = Float(clip.volume)
                if forceSeek {
                    p.seek(to: CMTime(seconds: targetSec, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                    p.playImmediately(atRate: Float(clip.speed))
                }
            }
        } else {
            originalAudioPlayer?.pause()
            originalAudioPlayer = nil
            activeOriginalClipID = nil
        }

        // 2. Các track nhạc nền trên Track 2 (có Volume, Fade In, Fade Out, Loop)
        var activeAudioIDs: Set<UUID> = []
        for audio in project.audioClips {
            guard currentTime >= audio.startTime && currentTime < audio.endTime, audio.volume > 0.01 else {
                continue
            }
            activeAudioIDs.insert(audio.id)

            let elapsed = currentTime - audio.startTime
            let segSpan = max(0.1, audio.trimEnd - audio.trimStart)
            let localSec = audio.isLooping
                ? (audio.trimStart + elapsed.truncatingRemainder(dividingBy: segSpan))
                : min(audio.trimEnd, audio.trimStart + elapsed)

            // Tính hệ số Fade In / Fade Out
            var fadeMultiplier: Double = 1.0
            if audio.fadeIn > 0.05 && elapsed < audio.fadeIn {
                fadeMultiplier = min(fadeMultiplier, elapsed / audio.fadeIn)
            }
            let remaining = audio.endTime - currentTime
            if audio.fadeOut > 0.05 && remaining < audio.fadeOut {
                fadeMultiplier = min(fadeMultiplier, max(0, remaining / audio.fadeOut))
            }
            let finalVol = Float(audio.volume * fadeMultiplier)

            if let existing = bgAudioPlayers[audio.id] {
                existing.volume = finalVol
                if forceSeek {
                    existing.seek(to: CMTime(seconds: localSec, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                    existing.play()
                }
            } else {
                let url = VideoProjectStore.resolveURL(for: audio.relativePath)
                let p = AVPlayer(url: url)
                p.volume = finalVol
                p.seek(to: CMTime(seconds: localSec, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                p.play()
                bgAudioPlayers[audio.id] = p
            }
        }

        // Tắt các audio player không còn nằm trong playhead
        for (id, player) in bgAudioPlayers where !activeAudioIDs.contains(id) {
            player.pause()
            bgAudioPlayers.removeValue(forKey: id)
        }
    }

    func stopAllAudioPlayers() {
        originalAudioPlayer?.pause()
        originalAudioPlayer = nil
        activeOriginalClipID = nil
        for (_, p) in bgAudioPlayers { p.pause() }
        bgAudioPlayers.removeAll()
    }

    // MARK: - Track 1: Thao tác trên Clip Video / Ảnh

    func addMediaItems(_ items: [MediaItem]) {
        Task {
            var newClips: [VideoTimelineClip] = []
            for item in items {
                let clip = await VideoProjectStore.makeVideoClip(from: item)
                newClips.append(clip)
            }
            commitMutation { proj in
                proj.videoClips.append(contentsOf: newClips)
            }
            if selectedVideoClipID == nil {
                selectedVideoClipID = project.videoClips.first?.id
            }
        }
    }

    func replaceSelectedVideoClip(with item: MediaItem) {
        guard let selID = selectedVideoClip?.id else { return }
        Task {
            let fresh = await VideoProjectStore.makeVideoClip(from: item)
            commitMutation { proj in
                if let idx = proj.videoClips.firstIndex(where: { $0.id == selID }) {
                    var updated = fresh
                    updated.id = selID
                    updated.transitionAfter = proj.videoClips[idx].transitionAfter
                    proj.videoClips[idx] = updated
                }
            }
            frameProvider.clearCache()
            showBanner("Đã thay thế tệp thành công")
        }
    }

    func splitSelectedVideoClipAtPlayhead() {
        let placements = project.computedVideoClipRanges()
        guard let active = placements.first(where: { currentTime > $0.start + 0.15 && currentTime < $0.end - 0.15 }) else {
            showBanner("Hãy đặt vạch trắng vào giữa một đoạn để cắt (Split)")
            return
        }

        let clip = active.clip
        let localElapsed = currentTime - active.start

        var leftClip = clip
        var rightClip = clip
        rightClip.id = UUID()

        if clip.mediaKind == .image {
            leftClip.trimEnd = leftClip.trimStart + localElapsed
            leftClip.transitionAfter = nil
            rightClip.trimStart = 0
            rightClip.trimEnd = max(0.2, clip.effectiveDuration - localElapsed)
        } else {
            let splitSourceTime = min(clip.trimEnd - 0.1, clip.trimStart + localElapsed * max(0.25, clip.speed))
            leftClip.trimEnd = splitSourceTime
            leftClip.transitionAfter = nil
            rightClip.trimStart = splitSourceTime
        }

        commitMutation { proj in
            proj.videoClips[active.index] = leftClip
            proj.videoClips.insert(rightClip, at: active.index + 1)
        }
        selectedVideoClipID = rightClip.id
        showBanner("Đã chia đoạn tại \(formatTime(currentTime))")
    }

    func deleteSelectedVideoClip() {
        guard let selID = selectedVideoClip?.id else { return }
        commitMutation { proj in
            proj.videoClips.removeAll { $0.id == selID }
        }
        selectedVideoClipID = project.videoClips.first?.id
        showBanner("Đã xóa đoạn và dồn Timeline (Ripple Delete)")
    }

    func duplicateSelectedVideoClip() {
        guard let clip = selectedVideoClip,
              let idx = project.videoClips.firstIndex(where: { $0.id == clip.id }) else { return }
        var copy = clip
        copy.id = UUID()
        copy.transitionAfter = nil
        commitMutation { proj in
            proj.videoClips.insert(copy, at: idx + 1)
        }
        selectedVideoClipID = copy.id
        showBanner("Đã nhân bản đoạn")
    }

    func copySelectedVideoClip() {
        copiedVideoClip = selectedVideoClip
        showBanner("Đã sao chép đoạn")
    }

    func pasteVideoClip() {
        guard var clip = copiedVideoClip else {
            showBanner("Chưa có đoạn nào được sao chép")
            return
        }
        clip.id = UUID()
        clip.transitionAfter = nil
        commitMutation { proj in
            if let selID = selectedVideoClipID,
               let idx = proj.videoClips.firstIndex(where: { $0.id == selID }) {
                proj.videoClips.insert(clip, at: idx + 1)
            } else {
                proj.videoClips.append(clip)
            }
        }
        selectedVideoClipID = clip.id
        showBanner("Đã dán đoạn vào Timeline")
    }

    func moveVideoClip(from source: IndexSet, to destination: Int) {
        commitMutation { proj in
            proj.videoClips.move(fromOffsets: source, toOffset: destination)
        }
    }

    func updateSelectedVideoClip(_ update: (inout VideoTimelineClip) -> Void) {
        guard let selID = selectedVideoClip?.id else { return }
        commitMutation { proj in
            if let idx = proj.videoClips.firstIndex(where: { $0.id == selID }) {
                update(&proj.videoClips[idx])
            }
        }
    }

    func toggleReverseSelectedVideoClip() {
        guard let clip = selectedVideoClip, clip.mediaKind == .video else {
            showBanner("Chỉ áp dụng Đảo ngược cho đoạn Video")
            return
        }

        if clip.isReversed {
            updateSelectedVideoClip { c in
                c.isReversed = false
            }
            showBanner("Đã tắt Đảo ngược")
            return
        }

        isProcessingReverse = true
        let sourceURL = VideoProjectStore.resolveURL(for: clip.relativePath)
        let tStart = clip.trimStart
        let tEnd = clip.trimEnd
        let clipID = clip.id

        Task {
            do {
                let revURL = try await VideoReverseHelper.createReversedVideo(
                    sourceURL: sourceURL,
                    trimStart: tStart,
                    trimEnd: tEnd
                )
                commitMutation { proj in
                    if let idx = proj.videoClips.firstIndex(where: { $0.id == clipID }) {
                        proj.videoClips[idx].isReversed = true
                        proj.videoClips[idx].reversedTempFileName = revURL.lastPathComponent
                    }
                }
                frameProvider.clearCache()
                isProcessingReverse = false
                showBanner("✓ Đã tạo đoạn video đảo ngược")
            } catch {
                isProcessingReverse = false
                showBanner("Lỗi đảo ngược: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Track 2: Âm thanh

    func addAudioFile(url: URL) {
        Task {
            let nextTrack = project.audioClips.isEmpty ? 0 : (project.audioClips.map(\.trackIndex).max() ?? 0)
            let clip = await VideoProjectStore.makeAudioClip(from: url, startTime: currentTime, trackIndex: nextTrack)
            commitMutation { proj in
                proj.audioClips.append(clip)
            }
            selectedAudioClipID = clip.id
            showBanner("Đã thêm âm thanh: \(clip.displayName)")
        }
    }

    func updateAudioClip(id: UUID, _ update: (inout AudioTimelineClip) -> Void) {
        commitMutation { proj in
            if let idx = proj.audioClips.firstIndex(where: { $0.id == id }) {
                update(&proj.audioClips[idx])
            }
        }
    }

    func splitAudioClipAtPlayhead(id: UUID) {
        guard let idx = project.audioClips.firstIndex(where: { $0.id == id }) else { return }
        let clip = project.audioClips[idx]
        guard currentTime > clip.startTime + 0.15 && currentTime < clip.endTime - 0.15 else {
            showBanner("Hãy đưa vạch trắng vào giữa đoạn âm thanh để chia")
            return
        }
        let elapsed = currentTime - clip.startTime
        var left = clip
        var right = clip
        right.id = UUID()

        left.trimEnd = min(clip.trimEnd, clip.trimStart + elapsed)
        left.isLooping = false
        right.startTime = currentTime
        right.trimStart = left.trimEnd

        commitMutation { proj in
            proj.audioClips[idx] = left
            proj.audioClips.insert(right, at: idx + 1)
        }
        selectedAudioClipID = right.id
        showBanner("Đã chia đoạn âm thanh")
    }

    func deleteAudioClip(id: UUID) {
        commitMutation { proj in
            proj.audioClips.removeAll { $0.id == id }
        }
        if selectedAudioClipID == id { selectedAudioClipID = nil }
    }

    func duplicateAudioClip(id: UUID) {
        guard let clip = project.audioClips.first(where: { $0.id == id }) else { return }
        var copy = clip
        copy.id = UUID()
        copy.startTime = clip.endTime
        commitMutation { proj in
            proj.audioClips.append(copy)
        }
        selectedAudioClipID = copy.id
        showBanner("Đã sao chép đoạn âm thanh")
    }

    /// Trích xuất âm thanh thật (.m4a) từ đoạn Video đang chọn, tắt âm gốc của đoạn video đó và chèn ngay vào Track Âm thanh
    func extractAudioFromSelectedVideoClip() {
        guard let clip = selectedVideoClip, clip.mediaKind == .video else {
            showBanner("Chỉ trích xuất âm thanh được từ đoạn Video")
            return
        }
        guard !isExtractingAudio else { return }
        pause()
        isExtractingAudio = true

        let placements = project.computedVideoClipRanges()
        let clipStartOnTimeline = placements.first(where: { $0.clip.id == clip.id })?.start ?? 0.0
        let sourceURL = VideoProjectStore.resolveURL(for: clip.relativePath)
        let trimStart = clip.trimStart
        let trimEnd = clip.trimEnd
        let clipID = clip.id
        let baseName = sourceURL.deletingPathExtension().lastPathComponent

        Task {
            do {
                let asset = AVURLAsset(url: sourceURL)
                guard let audioTrack = (try? await asset.loadTracks(withMediaType: .audio))?.first else {
                    isExtractingAudio = false
                    showBanner("Video này không có rãnh âm thanh để trích xuất")
                    return
                }

                let comp = AVMutableComposition()
                guard let compAudio = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                    isExtractingAudio = false
                    showBanner("Không thể tạo track âm thanh")
                    return
                }

                let startCM = CMTime(seconds: trimStart, preferredTimescale: 600)
                let durCM = CMTime(seconds: max(0.2, trimEnd - trimStart), preferredTimescale: 600)
                try compAudio.insertTimeRange(CMTimeRange(start: startCM, duration: durCM), of: audioTrack, at: .zero)

                DataManager.shared.ensureDataDirectoryExists()
                let stamp = Int(Date().timeIntervalSince1970)
                let outName = "trich_\(baseName)_\(stamp).m4a"
                let outURL = DataManager.shared.musicDirectoryURL.appendingPathComponent(outName)
                try? FileManager.default.removeItem(at: outURL)

                guard let exporter = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetAppleM4A) else {
                    isExtractingAudio = false
                    showBanner("Không khởi tạo được bộ xuất M4A")
                    return
                }
                exporter.outputURL = outURL
                exporter.outputFileType = .m4a

                await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                    exporter.exportAsynchronously { cont.resume() }
                }

                guard exporter.status == .completed else {
                    isExtractingAudio = false
                    showBanner("Lỗi trích xuất âm thanh: \(exporter.error?.localizedDescription ?? "Không xác định")")
                    return
                }

                DataManager.shared.reloadData()
                let nextTrack = project.audioClips.isEmpty ? 0 : (project.audioClips.map(\.trackIndex).max() ?? 0)
                let audioClip = await VideoProjectStore.makeAudioClip(
                    from: outURL,
                    startTime: clipStartOnTimeline,
                    trackIndex: nextTrack
                )

                commitMutation { proj in
                    if let idx = proj.videoClips.firstIndex(where: { $0.id == clipID }) {
                        proj.videoClips[idx].isMuted = true
                    }
                    proj.audioClips.append(audioClip)
                }
                selectedVideoClipID = nil
                selectedAudioClipID = audioClip.id
                isExtractingAudio = false
                showBanner("✓ Đã trích xuất âm thanh sang Track Nhạc")
            } catch {
                isExtractingAudio = false
                showBanner("Lỗi trích âm thanh: \(error.localizedDescription)")
            }
        }
    }

    func clearAllSelections() {
        selectedVideoClipID = nil
        selectedAudioClipID = nil
        selectedEffectClipID = nil
        selectedTextClipID = nil
    }

    // MARK: - Track 3: Hiệu ứng VFX

    func addEffect(_ type: VideoEffectType, applyToWholeVideo: Bool) {
        let total = max(3.0, project.totalDuration)
        let start = applyToWholeVideo ? 0.0 : currentTime
        let dur = applyToWholeVideo ? total : min(4.0, max(1.0, total - currentTime))
        let clip = EffectTimelineClip(effectType: type, startTime: start, duration: dur)
        commitMutation { proj in
            proj.effectClips.append(clip)
        }
        selectedEffectClipID = clip.id
        selectedVideoClipID = nil
        selectedAudioClipID = nil
        selectedTextClipID = nil
        showBanner("Đã thêm VFX: \(type.displayName)")
    }

    func duplicateEffectClip(id: UUID) {
        guard let clip = project.effectClips.first(where: { $0.id == id }) else { return }
        var copy = clip
        copy.id = UUID()
        copy.startTime = min(max(0, project.totalDuration - 1.0), clip.startTime + 0.5)
        commitMutation { proj in
            proj.effectClips.append(copy)
        }
        selectedEffectClipID = copy.id
        showBanner("Đã nhân bản lớp VFX")
    }

    func moveEffectClip(id: UUID, direction: Int) {
        guard let idx = project.effectClips.firstIndex(where: { $0.id == id }) else { return }
        let target = idx + direction
        guard target >= 0 && target < project.effectClips.count else { return }
        commitMutation { proj in
            proj.effectClips.swapAt(idx, target)
        }
        showBanner(direction > 0 ? "Đã đưa lớp VFX lên trên" : "Đã đưa lớp VFX xuống dưới")
    }

    func updateEffectClip(id: UUID, _ update: (inout EffectTimelineClip) -> Void) {
        commitMutation { proj in
            if let idx = proj.effectClips.firstIndex(where: { $0.id == id }) {
                update(&proj.effectClips[idx])
            }
        }
    }

    func deleteEffectClip(id: UUID) {
        commitMutation { proj in
            proj.effectClips.removeAll { $0.id == id }
        }
        if selectedEffectClipID == id { selectedEffectClipID = nil }
    }

    // MARK: - Track 4: Văn bản

    func addTextClip(initialText: String = "Nhập chữ của bạn") -> TextTimelineClip {
        let total = max(3.0, project.totalDuration)
        let dur = min(3.5, max(1.0, total - currentTime))
        let clip = TextTimelineClip(text: initialText, startTime: currentTime, duration: dur)
        commitMutation { proj in
            proj.textClips.append(clip)
        }
        selectedTextClipID = clip.id
        return clip
    }

    func updateTextClip(id: UUID, _ update: (inout TextTimelineClip) -> Void) {
        commitMutation { proj in
            if let idx = proj.textClips.firstIndex(where: { $0.id == id }) {
                update(&proj.textClips[idx])
            }
        }
    }

    func deleteTextClip(id: UUID) {
        commitMutation { proj in
            proj.textClips.removeAll { $0.id == id }
        }
        if selectedTextClipID == id { selectedTextClipID = project.textClips.first?.id }
    }

    // MARK: - Helpers

    func formatTime(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        let mins = s / 60
        let secs = s % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}
