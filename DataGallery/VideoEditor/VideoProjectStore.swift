import Foundation
import AVFoundation

/// Lưu trữ và quản lý các dự án biên tập video trong `Documents/data/.video_projects/` (ẩn khỏi danh sách Album ảnh)
@MainActor
final class VideoProjectStore: ObservableObject {
    static let shared = VideoProjectStore()

    @Published private(set) var projects: [VideoProject] = []

    private let fm = FileManager.default

    var projectsDirectoryURL: URL {
        DataManager.shared.dataDirectoryURL.appendingPathComponent(".video_projects", isDirectory: true)
    }

    var reversedCacheDirectoryURL: URL {
        fm.temporaryDirectory.appendingPathComponent("DataGalleryReversedCache", isDirectory: true)
    }

    private init() {
        ensureDirectories()
        loadAllProjects()
    }

    private func ensureDirectories() {
        try? fm.createDirectory(at: projectsDirectoryURL, withIntermediateDirectories: true)
        try? fm.createDirectory(at: reversedCacheDirectoryURL, withIntermediateDirectories: true)
    }

    func loadAllProjects() {
        ensureDirectories()
        guard let files = try? fm.contentsOfDirectory(at: projectsDirectoryURL, includingPropertiesForKeys: nil) else {
            projects = []
            return
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var loaded: [VideoProject] = []

        for file in files where file.pathExtension.lowercased() == "json" {
            if let data = try? Data(contentsOf: file),
               let project = try? decoder.decode(VideoProject.self, from: data) {
                loaded.append(project)
            }
        }
        projects = loaded.sorted { $0.updatedAt > $1.updatedAt }
    }

    func saveProject(_ project: VideoProject) {
        ensureDirectories()
        var toSave = project
        toSave.updatedAt = Date()

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601

        let fileURL = projectsDirectoryURL.appendingPathComponent("\(toSave.id.uuidString).json")
        if let data = try? encoder.encode(toSave) {
            try? data.write(to: fileURL, options: .atomic)
        }
        loadAllProjects()
    }

    func deleteProject(_ project: VideoProject) {
        let fileURL = projectsDirectoryURL.appendingPathComponent("\(project.id.uuidString).json")
        try? fm.removeItem(at: fileURL)
        loadAllProjects()
    }

    /// Chuyển đổi URL tuyệt đối trong kho bảo mật sang đường dẫn tương đối để lưu dự án bền vững
    nonisolated static func relativePath(for fileURL: URL) -> String {
        let dataRoot = DataManager.secureDataDirectoryURL.standardizedFileURL.path
        let legacyRoot = DataManager.legacyDocumentsDataDirectoryURL.standardizedFileURL.path
        let filePath = fileURL.standardizedFileURL.path
        if filePath.hasPrefix(dataRoot) {
            let trimmed = String(filePath.dropFirst(dataRoot.count))
            return trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        if filePath.hasPrefix(legacyRoot) {
            let trimmed = String(filePath.dropFirst(legacyRoot.count))
            return trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        return fileURL.path
    }

    /// Giải mã đường dẫn tương đối thành URL thật trong kho bảo mật (tự tương thích đường dẫn cũ đã di trú)
    nonisolated static func resolveURL(for relativePath: String) -> URL {
        if relativePath.hasPrefix("/") {
            let legacyRoot = DataManager.legacyDocumentsDataDirectoryURL.standardizedFileURL.path
            if relativePath.hasPrefix(legacyRoot) {
                let rel = String(relativePath.dropFirst(legacyRoot.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                return DataManager.secureDataDirectoryURL.appendingPathComponent(rel)
            }
            return URL(fileURLWithPath: relativePath)
        }
        return DataManager.secureDataDirectoryURL.appendingPathComponent(relativePath)
    }

    /// Tạo `VideoTimelineClip` từ một `MediaItem` trong Album (không sao chép hay sửa file gốc)
    nonisolated static func makeVideoClip(from item: MediaItem) async -> VideoTimelineClip {
        let rel = relativePath(for: item.url)
        if item.type == .image {
            return VideoTimelineClip(
                relativePath: rel,
                displayName: item.name,
                mediaKind: .image,
                sourceDuration: 3.0,
                trimStart: 0.0,
                trimEnd: 3.0
            )
        } else {
            let asset = AVURLAsset(url: item.url)
            let cmDur = (try? await asset.load(.duration)) ?? CMTime(seconds: 5, preferredTimescale: 600)
            let secs = max(0.5, CMTimeGetSeconds(cmDur).isFinite ? CMTimeGetSeconds(cmDur) : 5.0)
            return VideoTimelineClip(
                relativePath: rel,
                displayName: item.name,
                mediaKind: .video,
                sourceDuration: secs,
                trimStart: 0.0,
                trimEnd: secs
            )
        }
    }

    /// Tạo `AudioTimelineClip` từ file nhạc trong `Documents/data/music`
    nonisolated static func makeAudioClip(from url: URL, startTime: Double = 0.0, trackIndex: Int = 0) async -> AudioTimelineClip {
        let rel = relativePath(for: url)
        let asset = AVURLAsset(url: url)
        let cmDur = (try? await asset.load(.duration)) ?? CMTime(seconds: 10, preferredTimescale: 600)
        let secs = max(0.5, CMTimeGetSeconds(cmDur).isFinite ? CMTimeGetSeconds(cmDur) : 10.0)
        return AudioTimelineClip(
            relativePath: rel,
            displayName: url.lastPathComponent,
            trackIndex: trackIndex,
            startTime: startTime,
            sourceDuration: secs,
            trimStart: 0.0,
            trimEnd: secs
        )
    }
}
