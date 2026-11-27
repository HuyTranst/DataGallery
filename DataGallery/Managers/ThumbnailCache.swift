import UIKit
import AVFoundation
import ImageIO

/// Bộ nhớ đệm tạo ảnh thu nhỏ (thumbnail) bất đồng bộ cho ảnh và video
final class ThumbnailCache {
    static let shared = ThumbnailCache()

    private let imageCache = NSCache<NSURL, UIImage>()
    private var durationCache: [URL: TimeInterval] = [:]
    private let lock = NSLock()

    private init() {
        imageCache.countLimit = 400
    }

    func invalidate(url: URL) {
        imageCache.removeObject(forKey: url as NSURL)
        lock.lock()
        durationCache.removeValue(forKey: url)
        lock.unlock()
    }

    func cachedThumbnail(for url: URL) -> UIImage? {
        imageCache.object(forKey: url as NSURL)
    }

    func cachedDuration(for url: URL) -> TimeInterval? {
        lock.lock()
        defer { lock.unlock() }
        return durationCache[url]
    }

    private func setCachedDuration(_ duration: TimeInterval, for url: URL) {
        lock.lock()
        defer { lock.unlock() }
        durationCache[url] = duration
    }

    func loadThumbnail(for item: MediaItem, targetSize: CGFloat = 320) async -> (UIImage?, TimeInterval?) {
        if let cached = cachedThumbnail(for: item.url) {
            return (cached, item.type == .video ? cachedDuration(for: item.url) : nil)
        }

        return await Task.detached(priority: .userInitiated) {
            switch item.type {
            case .image:
                let thumb = Self.generateImageThumbnail(url: item.url, maxPixelSize: targetSize)
                if let thumb {
                    self.imageCache.setObject(thumb, forKey: item.url as NSURL)
                }
                return (thumb, nil)

            case .video:
                let asset = AVURLAsset(url: item.url)
                let durationSeconds = CMTimeGetSeconds(asset.duration)
                let validDuration = durationSeconds.isFinite && durationSeconds > 0 ? durationSeconds : nil

                if let validDuration {
                    self.setCachedDuration(validDuration, for: item.url)
                }

                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: targetSize, height: targetSize)

                let time = CMTime(seconds: 0.1, preferredTimescale: 600)
                if let cgImage = try? generator.copyCGImage(at: time, actualTime: nil) {
                    let thumb = UIImage(cgImage: cgImage)
                    self.imageCache.setObject(thumb, forKey: item.url as NSURL)
                    return (thumb, validDuration)
                }
                return (nil, validDuration)
            }
        }.value
    }

    private static func generateImageThumbnail(url: URL, maxPixelSize: CGFloat) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary) else {
            return UIImage(contentsOfFile: url.path)
        }

        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cgThumb = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return UIImage(contentsOfFile: url.path)
        }
        return UIImage(cgImage: cgThumb)
    }

    static func formatDuration(_ seconds: TimeInterval) -> String {
        let totalSeconds = Int(seconds.rounded())
        let hrs = totalSeconds / 3600
        let mins = (totalSeconds % 3600) / 60
        let secs = totalSeconds % 60
        if hrs > 0 {
            return String(format: "%d:%02d:%02d", hrs, mins, secs)
        }
        return String(format: "%d:%02d", mins, secs)
    }
}
