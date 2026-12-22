import Foundation
import UIKit
import AVFoundation
import CoreImage

/// Trích xuất dạng sóng âm thanh thật (Waveform) từ file MP3/WAV/AAC/M4A để hiển thị trên Track 2
final class WaveformGenerator {
    static let shared = WaveformGenerator()
    private var cache: [URL: [Float]] = [:]
    private let lock = NSLock()

    private init() {}

    func waveform(for url: URL, sampleCount: Int = 72) async -> [Float] {
        lock.lock()
        if let existing = cache[url] {
            lock.unlock()
            return existing
        }
        lock.unlock()

        let samples = await Task.detached(priority: .utility) { () -> [Float] in
            let asset = AVURLAsset(url: url)
            guard let track = (try? await asset.loadTracks(withMediaType: .audio))?.first,
                  let reader = try? AVAssetReader(asset: asset) else {
                return Self.fallbackWaveform(count: sampleCount)
            }

            let outputSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
            guard reader.canAdd(output) else { return Self.fallbackWaveform(count: sampleCount) }
            reader.add(output)
            reader.startReading()

            var rawBuckets = [Float](repeating: 0, count: sampleCount)
            var bucketCounts = [Int](repeating: 0, count: sampleCount)
            var totalSamples = 0
            var allPeaks: [Float] = []

            while reader.status == .reading, let sampleBuffer = output.copyNextSampleBuffer() {
                guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
                var length = 0
                var dataPointer: UnsafeMutablePointer<Int8>?
                if CMBlockBufferGetDataPointer(blockBuffer, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &dataPointer) == noErr,
                   let ptr = dataPointer {
                    let int16Count = length / MemoryLayout<Int16>.size
                    let int16Ptr = UnsafeRawPointer(ptr).bindMemory(to: Int16.self, capacity: int16Count)
                    let step = max(1, int16Count / 32)
                    var localPeak: Float = 0
                    for i in stride(from: 0, to: int16Count, by: step) {
                        let v = abs(Float(int16Ptr[i])) / Float(Int16.max)
                        if v > localPeak { localPeak = v }
                    }
                    allPeaks.append(localPeak)
                    totalSamples += 1
                }
            }

            guard !allPeaks.isEmpty else { return Self.fallbackWaveform(count: sampleCount) }
            for (idx, peak) in allPeaks.enumerated() {
                let b = min(sampleCount - 1, idx * sampleCount / allPeaks.count)
                rawBuckets[b] += peak
                bucketCounts[b] += 1
            }

            var result = [Float](repeating: 0.15, count: sampleCount)
            var maxVal: Float = 0.01
            for i in 0..<sampleCount {
                if bucketCounts[i] > 0 {
                    result[i] = rawBuckets[i] / Float(bucketCounts[i])
                    if result[i] > maxVal { maxVal = result[i] }
                }
            }
            for i in 0..<sampleCount {
                result[i] = max(0.12, min(1.0, result[i] / maxVal))
            }
            return result
        }.value

        lock.lock()
        cache[url] = samples
        lock.unlock()
        return samples
    }

    private static func fallbackWaveform(count: Int) -> [Float] {
        (0..<count).map { i in
            Float(0.25 + 0.55 * abs(sin(Double(i) * 0.45)))
        }
    }
}

/// Tạo bản sao đảo ngược (Reverse) của riêng 1 đoạn video được chọn, không làm thay đổi file gốc
final class VideoReverseHelper {
    static func createReversedVideo(
        sourceURL: URL,
        trimStart: Double,
        trimEnd: Double,
        fps: Int = 24
    ) async throws -> URL {
        let cacheDir = FileManager.default.temporaryDirectory.appendingPathComponent("DataGalleryReversedCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let outURL = cacheDir.appendingPathComponent("rev_\(UUID().uuidString).mov")
        try? FileManager.default.removeItem(at: outURL)

        let asset = AVURLAsset(url: sourceURL)
        guard let videoTrack = (try? await asset.loadTracks(withMediaType: .video))?.first else {
            throw NSError(domain: "VideoReverse", code: -1, userInfo: [NSLocalizedDescriptionKey: "Không tìm thấy track video."])
        }

        let naturalSize = try await videoTrack.load(.naturalSize)
        let transform = try await videoTrack.load(.preferredTransform)
        let transformedSize = naturalSize.applying(transform)
        let rawW = abs(transformedSize.width)
        let rawH = abs(transformedSize.height)
        let maxSide: CGFloat = 1080
        let scale = min(1.0, maxSide / max(1, max(rawW, rawH)))
        let outW = Int(floor(rawW * scale / 2) * 2)
        let outH = Int(floor(rawH * scale / 2) * 2)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.03, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.03, preferredTimescale: 600)
        generator.maximumSize = CGSize(width: outW, height: outH)

        let span = max(0.2, trimEnd - trimStart)
        let totalFrames = max(2, Int(ceil(span * Double(fps))))

        let writer = try AVAssetWriter(outputURL: outURL, fileType: .mov)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: outW,
            AVVideoHeightKey: outH,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 6_000_000
            ]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: outW,
                kCVPixelBufferHeightKey as String: outH
            ]
        )
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let ciContext = VideoEffectRenderer.shared.ciContext
        for frameIdx in 0..<totalFrames {
            let progress = Double(frameIdx) / Double(max(1, totalFrames - 1))
            let sourceSec = max(trimStart, trimEnd - progress * span)
            let cmSource = CMTime(seconds: sourceSec, preferredTimescale: 600)

            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 10_000_000)
            }

            if let cgImg = try? generator.copyCGImage(at: cmSource, actualTime: nil),
               let pool = adaptor.pixelBufferPool {
                var pxBuf: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pxBuf)
                if let buffer = pxBuf {
                    let ci = CIImage(cgImage: cgImg)
                    let scaleX = CGFloat(outW) / max(1, ci.extent.width)
                    let scaleY = CGFloat(outH) / max(1, ci.extent.height)
                    let scaled = ci.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
                    ciContext.render(scaled, to: buffer)
                    let pts = CMTime(value: CMTimeValue(frameIdx), timescale: CMTimeScale(fps))
                    adaptor.append(buffer, withPresentationTime: pts)
                }
            }
        }

        input.markAsFinished()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            writer.finishWriting { cont.resume() }
        }
        return outURL
    }
}

/// Tạo dải khung hình nối tiếp (Filmstrip) cho Track 1 giống CapCut (cứ mỗi ~1-2 giây load 1 ảnh đại diện)
final class VideoFilmstripGenerator {
    static let shared = VideoFilmstripGenerator()

    private let cache = NSCache<NSString, NSArray>()

    private init() {
        cache.countLimit = 120
    }

    func frames(
        for url: URL,
        isVideo: Bool,
        trimStart: Double,
        trimEnd: Double,
        count: Int
    ) async -> [UIImage] {
        let clampedCount = max(1, min(28, count))
        let key = "\(url.path)|\(isVideo ? 1 : 0)|\(Int(trimStart * 10))|\(Int(trimEnd * 10))|\(clampedCount)" as NSString
        if let cached = cache.object(forKey: key) as? [UIImage], !cached.isEmpty {
            return cached
        }

        let generated: [UIImage] = await Task.detached(priority: .utility) {
            if !isVideo {
                let media = MediaItem(url: url, name: url.lastPathComponent, type: .image, createdAt: Date(), albumName: nil)
                if let img = await ThumbnailCache.shared.loadThumbnail(for: media, targetSize: 160).0 {
                    return [img]
                }
                return []
            }

            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 140, height: 140)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.35, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.35, preferredTimescale: 600)

            let span = max(0.1, trimEnd - trimStart)
            var result: [UIImage] = []
            for i in 0..<clampedCount {
                let frac = clampedCount == 1 ? 0.0 : Double(i) / Double(clampedCount)
                let t = trimStart + span * frac
                let cmTime = CMTime(seconds: t, preferredTimescale: 600)
                if let cg = try? generator.copyCGImage(at: cmTime, actualTime: nil) {
                    result.append(UIImage(cgImage: cg))
                }
            }
            return result
        }.value

        if !generated.isEmpty {
            cache.setObject(generated as NSArray, forKey: key)
        }
        return generated
    }
}
