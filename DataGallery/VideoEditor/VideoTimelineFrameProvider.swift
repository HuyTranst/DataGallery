import Foundation
import AVFoundation
import CoreImage
import UIKit

/// Cung cấp khung hình tổng hợp (Track 1 Video/Ảnh + Transition + Track 3 Hiệu ứng + Track 4 Chữ)
/// tại bất kỳ mốc thời gian `time` nào — dùng chung cho cả Preview và Xuất MP4 để kết quả giống nhau 100%.
final class VideoTimelineFrameProvider {
    private var imageCache: [String: CIImage] = [:]
    private var generatorCache: [String: AVAssetImageGenerator] = [:]
    private let lock = NSLock()

    func clearCache() {
        lock.lock()
        imageCache.removeAll()
        generatorCache.removeAll()
        lock.unlock()
    }

    func compositeFrame(
        for project: VideoProject,
        at time: Double,
        canvasSize: CGSize,
        isPreview: Bool
    ) -> CIImage {
        let canvasRect = CGRect(origin: .zero, size: canvasSize)
        let placements = project.computedVideoClipRanges()
        guard !placements.isEmpty else {
            return CIImage(color: .black).cropped(to: canvasRect)
        }

        let renderer = VideoEffectRenderer.shared

        // Tìm các clip đang xuất hiện tại `time` (có thể 2 clip nếu đang trong vùng chuyển cảnh)
        let activePlacements = placements.filter { time >= $0.start && time <= $0.end }

        var baseFrame: CIImage
        if activePlacements.count >= 2 {
            let pA = activePlacements[0]
            let pB = activePlacements[1]
            let imgA = frameForClip(pA.clip, localTimelineTime: time - pA.start, canvasSize: canvasSize, isPreview: isPreview)
            let imgB = frameForClip(pB.clip, localTimelineTime: time - pB.start, canvasSize: canvasSize, isPreview: isPreview)

            let overlapStart = pB.start
            let overlapEnd = pA.end
            let span = max(0.05, overlapEnd - overlapStart)
            let progress = min(max((time - overlapStart) / span, 0.0), 1.0)
            let transition = pA.clip.transitionAfter ?? ClipTransition(type: .crossfade, duration: span, intensity: 1.0)
            baseFrame = renderer.applyTransition(from: imgA, to: imgB, transition: transition, progress: progress, canvasSize: canvasSize)
        } else if let p = activePlacements.first {
            baseFrame = frameForClip(p.clip, localTimelineTime: time - p.start, canvasSize: canvasSize, isPreview: isPreview)
        } else if let last = placements.last, time > last.end {
            baseFrame = frameForClip(last.clip, localTimelineTime: last.clip.effectiveDuration, canvasSize: canvasSize, isPreview: isPreview)
        } else {
            baseFrame = CIImage(color: .black).cropped(to: canvasRect)
        }

        // Áp dụng các Hiệu ứng (Track 3) đang hoạt động tại `time`
        for effect in project.effectClips where time >= effect.startTime && time <= effect.endTime {
            baseFrame = renderer.applyEffect(effect, to: baseFrame, time: time, canvasSize: canvasSize)
        }

        // Áp dụng các lớp Văn bản (Track 4) đang hoạt động tại `time`
        for textClip in project.textClips where time >= textClip.startTime && time <= textClip.endTime {
            if let textCI = renderer.renderTextOverlay(textClip, at: time, canvasSize: canvasSize) {
                baseFrame = textCI.composited(over: baseFrame).cropped(to: canvasRect)
            }
        }

        return baseFrame.cropped(to: canvasRect)
    }

    private func frameForClip(
        _ clip: VideoTimelineClip,
        localTimelineTime: Double,
        canvasSize: CGSize,
        isPreview: Bool
    ) -> CIImage {
        let renderer = VideoEffectRenderer.shared

        if clip.mediaKind == .image {
            let key = "\(clip.relativePath)_\(isPreview ? "prev" : "full")"
            if let cached = cachedImage(forKey: key) {
                return renderer.prepareClipImage(cached, clip: clip, canvasSize: canvasSize)
            }
            let url = VideoProjectStore.resolveURL(for: clip.relativePath)
            if let uiImg = UIImage(contentsOfFile: url.path) {
                let normalized = ImageEnhancer.normalizedUpImage(uiImg)
                let sized = isPreview ? ImageEnhancer.resizeIfNeeded(normalized, maxDimension: 900) : normalized
                if let ci = CIImage(image: sized) {
                    setCachedImage(ci, forKey: key)
                    return renderer.prepareClipImage(ci, clip: clip, canvasSize: canvasSize)
                }
            }
            return CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: canvasSize))
        } else {
            // Tính thời điểm chính xác trên file video nguồn (có hỗ trợ speed + reverse)
            let scaledOffset = max(0, localTimelineTime) * max(0.25, clip.speed)
            let sourceTime: Double
            let targetURL: URL

            if clip.isReversed, let revName = clip.reversedTempFileName {
                let revURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("DataGalleryReversedCache", isDirectory: true)
                    .appendingPathComponent(revName)
                if FileManager.default.fileExists(atPath: revURL.path) {
                    targetURL = revURL
                    sourceTime = min(max(0, scaledOffset), max(0, clip.trimEnd - clip.trimStart))
                } else {
                    targetURL = VideoProjectStore.resolveURL(for: clip.relativePath)
                    sourceTime = max(clip.trimStart, clip.trimEnd - scaledOffset)
                }
            } else if clip.isReversed {
                targetURL = VideoProjectStore.resolveURL(for: clip.relativePath)
                sourceTime = max(clip.trimStart, clip.trimEnd - scaledOffset)
            } else {
                targetURL = VideoProjectStore.resolveURL(for: clip.relativePath)
                sourceTime = min(clip.trimEnd, clip.trimStart + scaledOffset)
            }

            let gen = generator(for: targetURL, maxSide: isPreview ? 720 : max(canvasSize.width, canvasSize.height), isPreview: isPreview)
            let cmTime = CMTime(seconds: sourceTime, preferredTimescale: 600)
            if let cgImg = try? gen.copyCGImage(at: cmTime, actualTime: nil) {
                let ci = CIImage(cgImage: cgImg)
                return renderer.prepareClipImage(ci, clip: clip, canvasSize: canvasSize)
            }
            return CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: canvasSize))
        }
    }

    private func cachedImage(forKey key: String) -> CIImage? {
        lock.lock()
        defer { lock.unlock() }
        return imageCache[key]
    }

    private func setCachedImage(_ image: CIImage, forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        imageCache[key] = image
    }

    private func generator(for url: URL, maxSide: CGFloat, isPreview: Bool) -> AVAssetImageGenerator {
        let key = "\(url.path)_\(Int(maxSide))_\(isPreview)"
        lock.lock()
        if let existing = generatorCache[key] {
            lock.unlock()
            return existing
        }
        lock.unlock()

        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: maxSide, height: maxSide)
        let tol = isPreview ? CMTime(seconds: 0.04, preferredTimescale: 600) : CMTime(seconds: 0.015, preferredTimescale: 600)
        gen.requestedTimeToleranceBefore = tol
        gen.requestedTimeToleranceAfter = tol

        lock.lock()
        generatorCache[key] = gen
        lock.unlock()
        return gen
    }
}
