import Foundation
import PhotosUI
import UniformTypeIdentifiers

/// Quản lý toàn bộ tệp ảnh, video và album chỉ trong thư mục `Documents/data` của ứng dụng
@MainActor
final class DataManager: ObservableObject {
    static let shared = DataManager()

    @Published private(set) var allItems: [MediaItem] = []
    @Published private(set) var albums: [AlbumItem] = []
    @Published private(set) var musicFiles: [URL] = []
    @Published var isImporting: Bool = false
    @Published var importProgressText: String = ""
    @Published var lastErrorMessage: String?

    private let fileManager = FileManager.default

    private let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "bmp", "tiff", "tif"
    ]
    private let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "avi", "mkv", "3gp"
    ]
    private let audioExtensions: Set<String> = [
        "mp3", "m4a", "wav", "aac", "flac", "caf", "ogg"
    ]

    /// Đường dẫn thư mục gốc `Documents/data`
    var dataDirectoryURL: URL {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("data", isDirectory: true)
    }

    /// Đường dẫn thư mục nhạc `Documents/data/music`
    var musicDirectoryURL: URL {
        dataDirectoryURL.appendingPathComponent("music", isDirectory: true)
    }

    private init() {
        ensureDataDirectoryExists()
        reloadData()
    }

    /// Đảm bảo thư mục `Documents/data` và `Documents/data/music` luôn tồn tại
    func ensureDataDirectoryExists() {
        if !fileManager.fileExists(atPath: dataDirectoryURL.path) {
            try? fileManager.createDirectory(at: dataDirectoryURL, withIntermediateDirectories: true)
        }
        if !fileManager.fileExists(atPath: musicDirectoryURL.path) {
            try? fileManager.createDirectory(at: musicDirectoryURL, withIntermediateDirectories: true)
        }
    }

    /// Quét lại toàn bộ ảnh, video và album trong `Documents/data`
    func reloadData() {
        ensureDataDirectoryExists()

        var collectedItems: [MediaItem] = []
        var collectedAlbums: [AlbumItem] = []

        // 1. Lấy các file nằm trực tiếp trong `Documents/data` (Chưa phân loại)
        let rootItems = scanMediaFiles(in: dataDirectoryURL, albumName: nil)
        collectedItems.append(contentsOf: rootItems)

        // 2. Lấy các thư mục con trong `Documents/data` làm Album
        if let contents = try? fileManager.contentsOfDirectory(
            at: dataDirectoryURL,
            includingPropertiesForKeys: [.isDirectoryKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            let subdirs = contents.filter { url in
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                return isDir && url.lastPathComponent.lowercased() != "music"
            }.sorted {
                $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending
            }

            for dirURL in subdirs {
                let albumName = dirURL.lastPathComponent
                let albumItems = scanMediaFiles(in: dirURL, albumName: albumName)
                collectedItems.append(contentsOf: albumItems)

                let album = AlbumItem(
                    name: albumName,
                    url: dirURL,
                    itemCount: albumItems.count,
                    coverItem: albumItems.first
                )
                collectedAlbums.append(album)
            }
        }

        // Sắp xếp toàn bộ theo thời gian mới nhất lên trước
        self.allItems = collectedItems.sorted { $0.createdAt > $1.createdAt }
        self.albums = collectedAlbums
        self.musicFiles = scanMusicFiles()
    }

    private func scanMusicFiles() -> [URL] {
        guard let contents = try? fileManager.contentsOfDirectory(
            at: musicDirectoryURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        return contents.filter { url in
            let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            return isFile && audioExtensions.contains(url.pathExtension.lowercased())
        }.sorted {
            $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending
        }
    }

    /// Nhập các tệp nhạc từ Document Picker vào `Documents/data/music`
    func importMusicFiles(from urls: [URL]) {
        ensureDataDirectoryExists()
        for sourceURL in urls {
            let accessing = sourceURL.startAccessingSecurityScopedResource()
            defer {
                if accessing { sourceURL.stopAccessingSecurityScopedResource() }
            }
            let destURL = uniqueDestinationURL(in: musicDirectoryURL, preferredFilename: sourceURL.lastPathComponent)
            do {
                try fileManager.copyItem(at: sourceURL, to: destURL)
            } catch {
                lastErrorMessage = "Không thể chép file nhạc \(sourceURL.lastPathComponent): \(error.localizedDescription)"
            }
        }
        reloadData()
    }

    /// Xóa file nhạc khỏi `Documents/data/music`
    func deleteMusicFile(at url: URL) {
        do {
            try fileManager.removeItem(at: url)
            reloadData()
        } catch {
            lastErrorMessage = "Không thể xóa file nhạc: \(error.localizedDescription)"
        }
    }

    /// Lọc danh sách item theo album (nil = Tất cả)
    func items(for album: AlbumItem?) -> [MediaItem] {
        guard let album = album else {
            return allItems
        }
        return allItems.filter { $0.albumName == album.name }
    }

    /// Danh sách các item chưa thuộc album nào (nằm ở gốc `data/`)
    var uncategorizedItems: [MediaItem] {
        allItems.filter { $0.albumName == nil }
    }

    private func scanMediaFiles(in directory: URL, albumName: String?) -> [MediaItem] {
        guard let contents = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .creationDateKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var items: [MediaItem] = []
        for url in contents {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .creationDateKey, .contentModificationDateKey])
            guard values?.isRegularFile == true else { continue }

            let ext = url.pathExtension.lowercased()
            let mediaType: MediaType
            if imageExtensions.contains(ext) {
                mediaType = .image
            } else if videoExtensions.contains(ext) {
                mediaType = .video
            } else {
                continue
            }

            let date = values?.creationDate ?? values?.contentModificationDate ?? Date.distantPast
            items.append(MediaItem(
                url: url,
                name: url.lastPathComponent,
                type: mediaType,
                createdAt: date,
                albumName: albumName
            ))
        }

        return items.sorted { $0.createdAt > $1.createdAt }
    }

    // MARK: - Quản lý Album

    /// Tạo album mới (thư mục con trong `Documents/data`)
    func createAlbum(name: String) {
        let trimmed = sanitizeFolderName(name)
        guard !trimmed.isEmpty else {
            lastErrorMessage = "Tên album không hợp lệ."
            return
        }

        let targetURL = dataDirectoryURL.appendingPathComponent(trimmed, isDirectory: true)
        if fileManager.fileExists(atPath: targetURL.path) {
            lastErrorMessage = "Album \"\(trimmed)\" đã tồn tại."
            return
        }

        do {
            try fileManager.createDirectory(at: targetURL, withIntermediateDirectories: true)
            reloadData()
        } catch {
            lastErrorMessage = "Không thể tạo album: \(error.localizedDescription)"
        }
    }

    /// Đổi tên album
    func renameAlbum(_ album: AlbumItem, to newName: String) {
        let trimmed = sanitizeFolderName(newName)
        guard !trimmed.isEmpty else {
            lastErrorMessage = "Tên album không hợp lệ."
            return
        }

        let newURL = dataDirectoryURL.appendingPathComponent(trimmed, isDirectory: true)
        if newURL == album.url { return }
        if fileManager.fileExists(atPath: newURL.path) {
            lastErrorMessage = "Album \"\(trimmed)\" đã tồn tại."
            return
        }

        do {
            try fileManager.moveItem(at: album.url, to: newURL)
            reloadData()
        } catch {
            lastErrorMessage = "Không thể đổi tên album: \(error.localizedDescription)"
        }
    }

    /// Xóa album (xóa toàn bộ thư mục và tệp bên trong)
    func deleteAlbum(_ album: AlbumItem) {
        do {
            let itemsInAlbum = items(for: album)
            for item in itemsInAlbum {
                ThumbnailCache.shared.invalidate(url: item.url)
            }
            try fileManager.removeItem(at: album.url)
            reloadData()
        } catch {
            lastErrorMessage = "Không thể xóa album: \(error.localizedDescription)"
        }
    }

    // MARK: - Xóa & Di chuyển Media

    /// Xóa danh sách ảnh/video khỏi thư mục data
    func deleteItems(_ items: [MediaItem]) {
        for item in items {
            do {
                ThumbnailCache.shared.invalidate(url: item.url)
                try fileManager.removeItem(at: item.url)
            } catch {
                lastErrorMessage = "Lỗi khi xóa \(item.name): \(error.localizedDescription)"
            }
        }
        reloadData()
    }

    /// Di chuyển danh sách ảnh/video sang album đích (nil = chuyển về thư mục gốc data)
    func moveItems(_ items: [MediaItem], to targetAlbum: AlbumItem?) {
        let destinationDir = targetAlbum?.url ?? dataDirectoryURL

        for item in items {
            let currentDir = item.url.deletingLastPathComponent()
            if currentDir.standardizedFileURL == destinationDir.standardizedFileURL {
                continue
            }

            let targetURL = uniqueDestinationURL(in: destinationDir, preferredFilename: item.name)
            do {
                ThumbnailCache.shared.invalidate(url: item.url)
                try fileManager.moveItem(at: item.url, to: targetURL)
            } catch {
                lastErrorMessage = "Lỗi khi di chuyển \(item.name): \(error.localizedDescription)"
            }
        }
        reloadData()
    }

    // MARK: - Nhập từ Bộ sưu tập ảnh (PHPicker)

    /// Sao chép ảnh/video được chọn từ Bộ sưu tập iOS vào thư mục `data` (hoặc album đích)
    func importFromPickerResults(_ results: [PHPickerResult], into targetAlbum: AlbumItem?) async {
        guard !results.isEmpty else { return }

        let destinationDir = targetAlbum?.url ?? dataDirectoryURL
        ensureDataDirectoryExists()

        isImporting = true
        let total = results.count

        for (index, result) in results.enumerated() {
            importProgressText = "Đang chép \(index + 1)/\(total)..."
            let provider = result.itemProvider

            if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                await copyFileRepresentation(
                    from: provider,
                    typeIdentifier: UTType.movie.identifier,
                    defaultExtension: "mov",
                    to: destinationDir
                )
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                await copyFileRepresentation(
                    from: provider,
                    typeIdentifier: UTType.image.identifier,
                    defaultExtension: "jpg",
                    to: destinationDir
                )
            }
        }

        isImporting = false
        importProgressText = ""
        reloadData()
    }

    private func copyFileRepresentation(
        from provider: NSItemProvider,
        typeIdentifier: String,
        defaultExtension: String,
        to destinationDir: URL
    ) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { tempURL, error in
                defer { continuation.resume() }
                guard let tempURL = tempURL, error == nil else { return }

                let fm = FileManager.default
                let originalName = tempURL.lastPathComponent
                let filename: String
                if originalName.isEmpty || tempURL.pathExtension.isEmpty {
                    let base = provider.suggestedName ?? "media_\(Int(Date().timeIntervalSince1970))"
                    filename = "\(base).\(defaultExtension)"
                } else {
                    filename = originalName
                }

                let destURL = self.uniqueFileURLSync(in: destinationDir, preferredFilename: filename, fm: fm)
                try? fm.copyItem(at: tempURL, to: destURL)
            }
        }
    }

    // MARK: - Helpers

    private func sanitizeFolderName(_ name: String) -> String {
        let invalidChars = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = name.components(separatedBy: invalidChars).joined(separator: "_")
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func uniqueDestinationURL(in directory: URL, preferredFilename: String) -> URL {
        uniqueFileURLSync(in: directory, preferredFilename: preferredFilename, fm: fileManager)
    }

    nonisolated private func uniqueFileURLSync(in directory: URL, preferredFilename: String, fm: FileManager) -> URL {
        var candidate = directory.appendingPathComponent(preferredFilename)
        if !fm.fileExists(atPath: candidate.path) {
            return candidate
        }

        let baseName = (preferredFilename as NSString).deletingPathExtension
        let ext = (preferredFilename as NSString).pathExtension
        var counter = 1

        while fm.fileExists(atPath: candidate.path) {
            let newName = ext.isEmpty ? "\(baseName)_\(counter)" : "\(baseName)_\(counter).\(ext)"
            candidate = directory.appendingPathComponent(newName)
            counter += 1
        }
        return candidate
    }
}
