import Foundation
import AVFoundation
import CoreImage

/// Xuất dự án VideoProject thành tệp MP4 thực thụ (H.264 + AAC) với đầy đủ hiệu ứng, chuyển cảnh, chữ và trộn nhiều track âm thanh
@MainActor
final class VideoExporter: ObservableObject {
    @Published var isExporting: Bool = false
    @Published var progress: Double = 0.0
    @Published var statusText: String = ""
    @Published var estimatedSecondsRemaining: Double? = nil
    @Published var exportedFileURL: URL? = nil
    @Published var errorMessage: String? = nil

    private var exportTask: Task<Void, Never>?
    private var isCancelledFlag: Bool = false

    func startExport(project: VideoProject, settings: ExportSettings) {
        cancel()
        isCancelledFlag = false
        isExporting = true
        progress = 0.0
        statusText = "Đang chuẩn bị xuất MP4..."
        estimatedSecondsRemaining = nil
        exportedFileURL = nil
        errorMessage = nil

        exportTask = Task {
            do {
                let outputURL = try await performExport(project: project, settings: settings)
                guard !isCancelledFlag else { return }
                DataManager.shared.reloadData()
                self.progress = 1.0
                self.statusText = "Xuất video hoàn tất!"
                self.exportedFileURL = outputURL
                self.isExporting = false
            } catch {
                if !isCancelledFlag {
                    self.errorMessage = error.localizedDescription
                }
                self.isExporting = false
            }
        }
    }

    func cancel() {
        isCancelledFlag = true
        exportTask?.cancel()
        exportTask = nil
        isExporting = false
        statusText = "Đã hủy xuất video."
    }

    private func performExport(project: VideoProject, settings: ExportSettings) async throws -> URL {
        let totalDuration = project.totalDuration
        guard totalDuration > 0.1, !project.videoClips.isEmpty else {
            throw NSError(domain: "VideoExporter", code: -1, userInfo: [NSLocalizedDescriptionKey: "Dự án chưa có đoạn ảnh hoặc video nào để xuất."])
        }

        let canvasSize = settings.aspectRatio.pixelSize(resolution: settings.resolution)
        let fps = max(24, settings.fps)
        let totalFrames = max(1, Int(ceil(totalDuration * Double(fps))))
        let tempVideoURL = FileManager.default.temporaryDirectory.appendingPathComponent("export_vid_\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: tempVideoURL)

        let writer = try AVAssetWriter(outputURL: tempVideoURL, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(canvasSize.width),
            AVVideoHeightKey: Int(canvasSize.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: settings.quality.videoBitrate(for: settings.resolution),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(canvasSize.width),
                kCVPixelBufferHeightKey as String: Int(canvasSize.height)
            ]
        )

        guard writer.canAdd(videoInput) else {
            throw NSError(domain: "VideoExporter", code: -2, userInfo: [NSLocalizedDescriptionKey: "Không thể cấu hình bộ mã hóa H.264."])
        }
        writer.add(videoInput)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let frameProvider = VideoTimelineFrameProvider()
        let ciContext = VideoEffectRenderer.shared.ciContext
        let startClock = Date()

        // 1. Render từng frame video (0% -> 85%)
        for frameIndex in 0..<totalFrames {
            if isCancelledFlag || Task.isCancelled {
                writer.cancelWriting()
                try? FileManager.default.removeItem(at: tempVideoURL)
                throw CancellationError()
            }

            while !videoInput.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
                if isCancelledFlag || Task.isCancelled {
                    writer.cancelWriting()
                    try? FileManager.default.removeItem(at: tempVideoURL)
                    throw CancellationError()
                }
            }

            let timeSec = Double(frameIndex) / Double(fps)
            let renderedSuccess: Bool = await Task.detached(priority: .userInitiated) {
                autoreleasepool {
                    let ciFrame = frameProvider.compositeFrame(
                        for: project,
                        at: timeSec,
                        canvasSize: canvasSize,
                        isPreview: false
                    )
                    guard let pool = adaptor.pixelBufferPool else { return false }
                    var pxBuf: CVPixelBuffer?
                    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pxBuf)
                    guard let buffer = pxBuf else { return false }
                    ciContext.render(ciFrame, to: buffer)
                    let pts = CMTime(value: CMTimeValue(frameIndex), timescale: CMTimeScale(fps))
                    return adaptor.append(buffer, withPresentationTime: pts)
                }
            }.value

            if !renderedSuccess {
                continue
            }

            if frameIndex % 4 == 0 || frameIndex == totalFrames - 1 {
                let frac = Double(frameIndex + 1) / Double(totalFrames)
                let elapsed = Date().timeIntervalSince(startClock)
                let eta = frac > 0.02 ? (elapsed / frac) * (1.0 - frac) + 1.5 : nil
                self.progress = frac * 0.85
                self.estimatedSecondsRemaining = eta
                self.statusText = "Đang render video (\(Int((frac * 85).rounded()))%)..."
            }
        }

        videoInput.markAsFinished()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            writer.finishWriting { cont.resume() }
        }
        frameProvider.clearCache()

        if writer.status != .completed {
            try? FileManager.default.removeItem(at: tempVideoURL)
            throw writer.error ?? NSError(domain: "VideoExporter", code: -3, userInfo: [NSLocalizedDescriptionKey: "Lỗi ghi tệp video."])
        }

        // 2. Ghép Audio Mix (âm thanh gốc các clip + nhạc nền Track 2 có Fade In/Out/Loop) và xuất MP4 cuối cùng (85% -> 100%)
        self.statusText = "Đang trộn âm thanh AAC và hoàn tất MP4..."
        self.progress = 0.88

        let destURL = resolveFinalDestinationURL(project: project, settings: settings)
        let finalURL = try await muxVideoAndAudio(
            renderedVideoURL: tempVideoURL,
            project: project,
            totalDuration: totalDuration,
            destinationURL: destURL
        )
        try? FileManager.default.removeItem(at: tempVideoURL)
        return finalURL
    }

    private func muxVideoAndAudio(
        renderedVideoURL: URL,
        project: VideoProject,
        totalDuration: Double,
        destinationURL: URL
    ) async throws -> URL {
        let composition = AVMutableComposition()
        let videoAsset = AVURLAsset(url: renderedVideoURL)

        if let srcVideoTrack = (try? await videoAsset.loadTracks(withMediaType: .video))?.first,
           let compVideoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let vidDur = (try? await videoAsset.load(.duration)) ?? CMTime(seconds: totalDuration, preferredTimescale: 600)
            try compVideoTrack.insertTimeRange(CMTimeRange(start: .zero, duration: vidDur), of: srcVideoTrack, at: .zero)
        }

        var audioMixParams: [AVMutableAudioMixInputParameters] = []
        let placements = project.computedVideoClipRanges()

        // A. Âm thanh gốc từ các clip Video trên Track 1 (nếu không tắt âm thanh gốc toàn cục)
        if !project.muteAllOriginalAudio {
            for placement in placements {
                let clip = placement.clip
                guard clip.mediaKind == .video, !clip.isMuted, !clip.isReversed, clip.volume > 0.01 else { continue }
                let clipURL = VideoProjectStore.resolveURL(for: clip.relativePath)
                let asset = AVURLAsset(url: clipURL)
                guard let srcAudio = (try? await asset.loadTracks(withMediaType: .audio))?.first,
                      let compAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                    continue
                }

                let startCM = CMTime(seconds: clip.trimStart, preferredTimescale: 600)
                let rawDurCM = CMTime(seconds: max(0.1, clip.trimEnd - clip.trimStart), preferredTimescale: 600)
                let insertAtCM = CMTime(seconds: placement.start, preferredTimescale: 600)

                do {
                    try compAudio.insertTimeRange(CMTimeRange(start: startCM, duration: rawDurCM), of: srcAudio, at: insertAtCM)
                    if abs(clip.speed - 1.0) > 0.02 {
                        let scaledDurCM = CMTime(seconds: clip.effectiveDuration, preferredTimescale: 600)
                        compAudio.scaleTimeRange(CMTimeRange(start: insertAtCM, duration: rawDurCM), toDuration: scaledDurCM)
                    }
                    let params = AVMutableAudioMixInputParameters(track: compAudio)
                    params.setVolume(Float(clip.volume), at: insertAtCM)
                    audioMixParams.append(params)
                } catch {
                    continue
                }
            }
        }

        // B. Âm thanh nhạc nền từ Track 2 (hỗ trợ nhiều track, trim, loop, volume, fadeIn, fadeOut)
        for audioClip in project.audioClips where audioClip.volume > 0.01 {
            let audioURL = VideoProjectStore.resolveURL(for: audioClip.relativePath)
            let asset = AVURLAsset(url: audioURL)
            guard let srcAudio = (try? await asset.loadTracks(withMediaType: .audio))?.first,
                  let compAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                continue
            }

            let segmentSpan = max(0.1, audioClip.trimEnd - audioClip.trimStart)
            let desiredTotal = min(audioClip.effectiveDuration, max(0.1, totalDuration - audioClip.startTime))
            var written: Double = 0.0

            while written < desiredTotal - 0.05 {
                let remaining = desiredTotal - written
                let chunkDur = min(segmentSpan, remaining)
                let srcRange = CMTimeRange(
                    start: CMTime(seconds: audioClip.trimStart, preferredTimescale: 600),
                    duration: CMTime(seconds: chunkDur, preferredTimescale: 600)
                )
                let insertTime = CMTime(seconds: audioClip.startTime + written, preferredTimescale: 600)
                try? compAudio.insertTimeRange(srcRange, of: srcAudio, at: insertTime)
                written += chunkDur
                if !audioClip.isLooping { break }
            }

            let params = AVMutableAudioMixInputParameters(track: compAudio)
            let vol = Float(audioClip.volume)
            let clipStartCM = CMTime(seconds: audioClip.startTime, preferredTimescale: 600)
            let clipEndSec = audioClip.startTime + written
            params.setVolume(vol, at: clipStartCM)

            if audioClip.fadeIn > 0.05 {
                let fadeDur = min(audioClip.fadeIn, written * 0.5)
                params.setVolumeRamp(
                    fromStartVolume: 0.0,
                    toEndVolume: vol,
                    timeRange: CMTimeRange(start: clipStartCM, duration: CMTime(seconds: fadeDur, preferredTimescale: 600))
                )
            }
            if audioClip.fadeOut > 0.05 {
                let fadeDur = min(audioClip.fadeOut, written * 0.5)
                let fadeStartCM = CMTime(seconds: max(audioClip.startTime, clipEndSec - fadeDur), preferredTimescale: 600)
                params.setVolumeRamp(
                    fromStartVolume: vol,
                    toEndVolume: 0.0,
                    timeRange: CMTimeRange(start: fadeStartCM, duration: CMTime(seconds: fadeDur, preferredTimescale: 600))
                )
            }
            audioMixParams.append(params)
        }

        // Nếu không có track audio nào -> copy thẳng file video render ra đích cho siêu nhanh
        if audioMixParams.isEmpty {
            try? FileManager.default.removeItem(at: destinationURL)
            try FileManager.default.copyItem(at: renderedVideoURL, to: destinationURL)
            return destinationURL
        }

        let audioMix = AVMutableAudioMix()
        audioMix.inputParameters = audioMixParams

        try? FileManager.default.removeItem(at: destinationURL)
        guard let exportSession = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw NSError(domain: "VideoExporter", code: -4, userInfo: [NSLocalizedDescriptionKey: "Không khởi tạo được AVAssetExportSession."])
        }
        exportSession.outputURL = destinationURL
        exportSession.outputFileType = .mp4
        exportSession.audioMix = audioMix
        exportSession.shouldOptimizeForNetworkUse = true

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            exportSession.exportAsynchronously {
                cont.resume()
            }
        }

        if exportSession.status != .completed {
            throw exportSession.error ?? NSError(domain: "VideoExporter", code: -5, userInfo: [NSLocalizedDescriptionKey: "Lỗi ghép âm thanh khi xuất MP4."])
        }
        return destinationURL
    }

    private func resolveFinalDestinationURL(project: VideoProject, settings: ExportSettings) -> URL {
        let fm = FileManager.default
        let baseData = DataManager.shared.dataDirectoryURL
        let targetDir: URL
        if settings.targetAlbumName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            targetDir = baseData
        } else {
            targetDir = baseData.appendingPathComponent(settings.targetAlbumName, isDirectory: true)
            try? fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
        }

        let rawName = settings.outputFileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = rawName.isEmpty ? project.name : rawName
        let safeBase = baseName.components(separatedBy: CharacterSet(charactersIn: "/:\\?%*|\"<>")).joined(separator: "_")
        var candidate = targetDir.appendingPathComponent("\(safeBase).mp4")
        var idx = 1
        while fm.fileExists(atPath: candidate.path) {
            candidate = targetDir.appendingPathComponent("\(safeBase)_\(idx).mp4")
            idx += 1
        }
        return candidate
    }
}
