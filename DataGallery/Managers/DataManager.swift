import Foundation
import CryptoKit
import Photos
import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// Nhóm các tệp ảnh/video trùng lặp hoàn toàn (cùng kích thước và mã băm SHA-256)
struct DuplicateGroup: Identifiable {
    let id: String // SHA-256 hash
    let fileSize: Int64
    var items: [MediaItem]
}

/// Quản lý toàn bộ tệp ảnh, video và album chỉ trong thư mục `Documents/data` của ứng dụng
@MainActor
final class DataManager: ObservableObject {
    static let shared = DataManager()

    @Published private(set) var allItems: [MediaItem] = []
    @Published private(set) var albums: [AlbumItem] = []
    @Published private(set) var musicFiles: [URL] = []
    @Published private(set) var voiceFiles: [URL] = []
    @Published private(set) var ipaFiles: [URL] = []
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

    /// Đường dẫn kho bảo mật riêng tư `Library/Application Support/.vault_data` (ẩn hoàn toàn khỏi ứng dụng Tệp / Files của iOS)
    nonisolated static var secureDataDirectoryURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return appSupport.appendingPathComponent(".vault_data", isDirectory: true)
    }

    /// Đường dẫn thư mục gốc cũ `Documents/data` (chỉ dùng để di trú tự động sang kho bảo mật mới)
    nonisolated static var legacyDocumentsDataDirectoryURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("data", isDirectory: true)
    }

    /// Đường dẫn thư mục gốc bảo mật của ứng dụng
    var dataDirectoryURL: URL {
        Self.secureDataDirectoryURL
    }

    /// Đường dẫn thư mục nhạc trong kho bảo mật
    var musicDirectoryURL: URL {
        dataDirectoryURL.appendingPathComponent("music", isDirectory: true)
    }

    /// Đường dẫn thư mục giọng nói AI trong kho bảo mật
    var voicesDirectoryURL: URL {
        dataDirectoryURL.appendingPathComponent("voices", isDirectory: true)
    }

    /// Đường dẫn thư mục chứa file cài đặt `.ipa`
    var ipaDirectoryURL: URL {
        dataDirectoryURL.appendingPathComponent("ipa", isDirectory: true)
    }

    private init() {
        migrateLegacyDocumentsDataIfNeeded()
        ensureDataDirectoryExists()
        reloadData()
    }

    /// Di chuyển AN TOÀN 100% toàn bộ dữ liệu cũ từ `Documents/data` sang kho riêng tư `Library/Application Support/.vault_data`
    /// Đảm bảo KHÔNG MẤT BẤT KỲ ẢNH, VIDEO, ALBUM, THÔNG TIN, NHẠC, GIỌNG NÓI HAY DỰ ÁN VIDEO NÀO
    private func migrateLegacyDocumentsDataIfNeeded() {
        let legacyDir = Self.legacyDocumentsDataDirectoryURL
        let secureDir = Self.secureDataDirectoryURL
        let appSupportDir = secureDir.deletingLastPathComponent()

        guard fileManager.fileExists(atPath: legacyDir.path) else { return }

        if !fileManager.fileExists(atPath: appSupportDir.path) {
            try? fileManager.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
        }

        // Trường hợp 1: Kho bảo mật mới chưa tồn tại -> move nguyên tử toàn bộ thư mục cũ sang (nhanh tức thì, giữ nguyên 100% cấu trúc)
        if !fileManager.fileExists(atPath: secureDir.path) {
            do {
                try fileManager.moveItem(at: legacyDir, to: secureDir)
                applyFileProtection(to: secureDir)
                return
            } catch {
                // Nếu moveItem trực tiếp thất bại, fallback sang merge từng mục an toàn bên dưới
                try? fileManager.createDirectory(at: secureDir, withIntermediateDirectories: true)
            }
        }

        // Trường hợp 2: Kho bảo mật mới đã tồn tại -> gộp an toàn từng tệp & thư mục con (kể cả tệp ẩn .album_info.json, .video_projects)
        let allMovedCleanly = mergeDirectorySafely(from: legacyDir, to: secureDir)
        applyFileProtection(to: secureDir)

        // Chỉ xóa thư mục Documents/data cũ nếu đã chuyển thành công 100% và không còn tệp nào sót lại
        if allMovedCleanly {
            if let remaining = try? fileManager.contentsOfDirectory(atPath: legacyDir.path), remaining.isEmpty {
                try? fileManager.removeItem(at: legacyDir)
            }
        }
    }

    /// Gộp an toàn nội dung từ `srcDir` sang `dstDir` (không ghi đè, không mất dữ liệu)
    private func mergeDirectorySafely(from srcDir: URL, to dstDir: URL) -> Bool {
        if !fileManager.fileExists(atPath: dstDir.path) {
            do {
                try fileManager.createDirectory(at: dstDir, withIntermediateDirectories: true)
            } catch {
                return false
            }
        }

        guard let items = try? fileManager.contentsOfDirectory(
            at: srcDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [] // KHÔNG skip hidden files để giữ nguyên .album_info.json và .video_projects
        ) else {
            return false
        }

        var allSuccess = true
        for srcItem in items {
            let isDir = (try? srcItem.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            let dstItem = dstDir.appendingPathComponent(srcItem.lastPathComponent, isDirectory: isDir)

            if isDir {
                if !fileManager.fileExists(atPath: dstItem.path) {
                    do {
                        try fileManager.moveItem(at: srcItem, to: dstItem)
                    } catch {
                        if !mergeDirectorySafely(from: srcItem, to: dstItem) {
                            allSuccess = false
                        } else {
                            try? fileManager.removeItem(at: srcItem)
                        }
                    }
                } else {
                    if mergeDirectorySafely(from: srcItem, to: dstItem) {
                        if let rem = try? fileManager.contentsOfDirectory(atPath: srcItem.path), rem.isEmpty {
                            try? fileManager.removeItem(at: srcItem)
                        }
                    } else {
                        allSuccess = false
                    }
                }
            } else {
                let finalDst: URL
                if fileManager.fileExists(atPath: dstItem.path) {
                    // Nếu là file cấu hình ẩn đã có ở đích thì bỏ qua bản cũ; còn ảnh/video/nhạc thì đổi tên duy nhất tránh ghi đè
                    if srcItem.lastPathComponent.hasPrefix(".") {
                        try? fileManager.removeItem(at: srcItem)
                        continue
                    }
                    finalDst = uniqueDestinationURL(in: dstDir, preferredFilename: srcItem.lastPathComponent)
                } else {
                    finalDst = dstItem
                }

                do {
                    try fileManager.moveItem(at: srcItem, to: finalDst)
                } catch {
                    do {
                        try fileManager.copyItem(at: srcItem, to: finalDst)
                        try? fileManager.removeItem(at: srcItem)
                    } catch {
                        allSuccess = false
                    }
                }
            }
        }
        return allSuccess
    }

    private func applyFileProtection(to dir: URL) {
        try? fileManager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: dir.path)
    }

    /// Đảm bảo thư mục `Documents/data`, `music` và `voices` luôn tồn tại
    func ensureDataDirectoryExists() {
        if !fileManager.fileExists(atPath: dataDirectoryURL.path) {
            try? fileManager.createDirectory(at: dataDirectoryURL, withIntermediateDirectories: true)
        }
        if !fileManager.fileExists(atPath: musicDirectoryURL.path) {
            try? fileManager.createDirectory(at: musicDirectoryURL, withIntermediateDirectories: true)
        }
        if !fileManager.fileExists(atPath: voicesDirectoryURL.path) {
            try? fileManager.createDirectory(at: voicesDirectoryURL, withIntermediateDirectories: true)
        }
        if !fileManager.fileExists(atPath: ipaDirectoryURL.path) {
            try? fileManager.createDirectory(at: ipaDirectoryURL, withIntermediateDirectories: true)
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
                let lowerName = url.lastPathComponent.lowercased()
                return isDir && lowerName != "music" && lowerName != "voices" && lowerName != "ipa"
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
        self.musicFiles = scanAudioFiles(in: musicDirectoryURL)
        self.voiceFiles = scanAudioFiles(in: voicesDirectoryURL)
        self.ipaFiles = scanIPAFiles(in: ipaDirectoryURL)
    }

    private func scanIPAFiles(in directory: URL) -> [URL] {
        guard let contents = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return contents.filter { url in
            let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            return isFile && url.pathExtension.lowercased() == "ipa"
        }.sorted {
            $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending
        }
    }

    /// Xóa file `.ipa` khỏi `Documents/data/ipa`
    func deleteIPAFile(at url: URL) {
        do {
            try fileManager.removeItem(at: url)
            reloadData()
        } catch {
            lastErrorMessage = "Không thể xóa file .ipa: \(error.localizedDescription)"
        }
    }

    /// Xóa nhiều file `.ipa` hoặc dọn sạch toàn bộ `Documents/data/ipa`
    func deleteIPAFiles(at urls: [URL]) {
        for url in urls {
            try? fileManager.removeItem(at: url)
        }
        reloadData()
    }

    private func scanAudioFiles(in directory: URL) -> [URL] {
        guard let contents = try? fileManager.contentsOfDirectory(
            at: directory,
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

    /// Lưu dữ liệu file giọng nói AI (`.mp3`) vào `Documents/data/voices`
    func saveVoiceFile(data: Data, preferredName: String) throws -> URL {
        ensureDataDirectoryExists()
        let cleaned = sanitizeFolderName(preferredName)
        let baseName = cleaned.isEmpty ? "voice_\(Int(Date().timeIntervalSince1970))" : cleaned
        let filename = baseName.lowercased().hasSuffix(".mp3") ? baseName : "\(baseName).mp3"
        let destURL = uniqueDestinationURL(in: voicesDirectoryURL, preferredFilename: filename)
        try data.write(to: destURL, options: .atomic)
        reloadData()
        return destURL
    }

    /// Xóa file giọng nói khỏi `Documents/data/voices`
    func deleteVoiceFile(at url: URL) {
        do {
            try fileManager.removeItem(at: url)
            reloadData()
        } catch {
            lastErrorMessage = "Không thể xóa file giọng nói: \(error.localizedDescription)"
        }
    }

    /// Nhập các tệp nhạc từ Document Picker vào `Documents/data/music`
    @discardableResult
    func importMusicFiles(from urls: [URL]) -> Int {
        ensureDataDirectoryExists()
        var importedCount = 0
        for sourceURL in urls {
            let accessing = sourceURL.startAccessingSecurityScopedResource()
            defer {
                if accessing { sourceURL.stopAccessingSecurityScopedResource() }
            }
            let destURL = uniqueDestinationURL(in: musicDirectoryURL, preferredFilename: sourceURL.lastPathComponent)
            do {
                if fileManager.fileExists(atPath: destURL.path) {
                    try fileManager.removeItem(at: destURL)
                }
                try fileManager.copyItem(at: sourceURL, to: destURL)
                importedCount += 1
            } catch {
                lastErrorMessage = "Không thể chép file nhạc \(sourceURL.lastPathComponent): \(error.localizedDescription)"
            }
        }
        reloadData()
        return importedCount
    }

    /// Nhập các tệp giọng nói có sẵn vào `Documents/data/voices`
    @discardableResult
    func importVoiceFiles(from urls: [URL]) -> Int {
        ensureDataDirectoryExists()
        var importedCount = 0
        for sourceURL in urls {
            let accessing = sourceURL.startAccessingSecurityScopedResource()
            defer {
                if accessing { sourceURL.stopAccessingSecurityScopedResource() }
            }
            let destURL = uniqueDestinationURL(in: voicesDirectoryURL, preferredFilename: sourceURL.lastPathComponent)
            do {
                if fileManager.fileExists(atPath: destURL.path) {
                    try fileManager.removeItem(at: destURL)
                }
                try fileManager.copyItem(at: sourceURL, to: destURL)
                importedCount += 1
            } catch {
                lastErrorMessage = "Không thể chép file giọng nói \(sourceURL.lastPathComponent): \(error.localizedDescription)"
            }
        }
        reloadData()
        return importedCount
    }

    // MARK: - Tìm tệp trùng lặp trong thư mục data

    /// Quét toàn bộ ảnh và video trong `Documents/data` để tìm các tệp giống hệt nhau
    func findDuplicateFiles() async -> [DuplicateGroup] {
        let itemsSnapshot = allItems
        return await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var sizeGroups: [Int64: [MediaItem]] = [:]

            for item in itemsSnapshot {
                guard let attrs = try? fm.attributesOfItem(atPath: item.url.path),
                      let size = (attrs[.size] as? NSNumber)?.int64Value,
                      size > 0 else {
                    continue
                }
                sizeGroups[size, default: []].append(item)
            }

            var resultGroups: [DuplicateGroup] = []
            for (size, candidates) in sizeGroups where candidates.count > 1 {
                var hashGroups: [String: [MediaItem]] = [:]
                for item in candidates {
                    if let hash = Self.sha256Hex(of: item.url) {
                        hashGroups[hash, default: []].append(item)
                    }
                }
                for (hash, dupItems) in hashGroups where dupItems.count > 1 {
                    let sorted = dupItems.sorted { $0.createdAt > $1.createdAt }
                    resultGroups.append(DuplicateGroup(id: hash, fileSize: size, items: sorted))
                }
            }

            return resultGroups.sorted {
                ($0.fileSize * Int64($0.items.count - 1)) > ($1.fileSize * Int64($1.items.count - 1))
            }
        }.value
    }

    nonisolated private static func sha256Hex(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        var hasher = SHA256()
        let chunkSize = 1024 * 1024 // 1 MB
        while autoreleasepool(invoking: {
            guard let data = try? handle.read(upToCount: chunkSize), !data.isEmpty else {
                return false
            }
            hasher.update(data: data)
            return true
        }) {}

        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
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

    // MARK: - Export Album thành file ZIP

    /// Nén toàn bộ thư mục Album thành tệp `.zip` trong thư mục tạm để xuất ra ngoài
    func exportAlbumAsZip(_ album: AlbumItem) async -> URL? {
        let sourceURL = album.url
        let albumName = album.name

        return await Task.detached(priority: .userInitiated) {
            var coordinatorError: NSError?
            var resultZipURL: URL?

            let coordinator = NSFileCoordinator()
            coordinator.coordinate(readingItemAt: sourceURL, options: .forUploading, error: &coordinatorError) { zippedTempURL in
                let fm = FileManager.default
                let destURL = fm.temporaryDirectory.appendingPathComponent("\(albumName).zip")
                try? fm.removeItem(at: destURL)
                do {
                    try fm.copyItem(at: zippedTempURL, to: destURL)
                    resultZipURL = destURL
                } catch {
                    resultZipURL = nil
                }
            }

            if let coordinatorError {
                await MainActor.run {
                    self.lastErrorMessage = "Lỗi nén album: \(coordinatorError.localizedDescription)"
                }
            }
            return resultZipURL
        }.value
    }

    // MARK: - Chuyển toàn bộ ảnh PNG sang JPG trong Album và xóa file PNG gốc

    func convertAllPNGToJPG(in album: AlbumItem) async -> Int {
        let albumURL = album.url
        let convertedCount = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            guard let contents = try? fm.contentsOfDirectory(
                at: albumURL,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else {
                return 0
            }

            var count = 0
            for pngURL in contents where pngURL.pathExtension.lowercased() == "png" {
                guard let image = UIImage(contentsOfFile: pngURL.path),
                      let jpgData = image.jpegData(compressionQuality: 0.95) else {
                    continue
                }

                let baseName = (pngURL.lastPathComponent as NSString).deletingPathExtension
                let jpgURL = self.uniqueFileURLSync(in: albumURL, preferredFilename: "\(baseName).jpg", fm: fm)

                do {
                    try jpgData.write(to: jpgURL, options: .atomic)
                    try fm.removeItem(at: pngURL)
                    ThumbnailCache.shared.invalidate(url: pngURL)
                    count += 1
                } catch {
                    continue
                }
            }
            return count
        }.value

        reloadData()
        return convertedCount
    }

    /// Quét toàn bộ thư mục gốc `data/` và tất cả các Album để chuyển mọi file `.png` sang `.jpg` và xóa file `.png` gốc
    func convertAllPNGToJPGInAllAlbums() async -> Int {
        let rootURL = dataDirectoryURL
        let totalConverted = await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var dirsToScan: [URL] = [rootURL]

            if let contents = try? fm.contentsOfDirectory(
                at: rootURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) {
                for url in contents {
                    let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                    let lower = url.lastPathComponent.lowercased()
                    if isDir && lower != "music" && lower != "voices" && lower != "ipa" {
                        dirsToScan.append(url)
                    }
                }
            }

            var count = 0
            for dirURL in dirsToScan {
                guard let files = try? fm.contentsOfDirectory(
                    at: dirURL,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                ) else {
                    continue
                }
                for pngURL in files where pngURL.pathExtension.lowercased() == "png" {
                    guard let image = UIImage(contentsOfFile: pngURL.path),
                          let jpgData = image.jpegData(compressionQuality: 0.95) else {
                        continue
                    }
                    let baseName = (pngURL.lastPathComponent as NSString).deletingPathExtension
                    let jpgURL = self.uniqueFileURLSync(in: dirURL, preferredFilename: "\(baseName).jpg", fm: fm)
                    do {
                        try jpgData.write(to: jpgURL, options: .atomic)
                        try fm.removeItem(at: pngURL)
                        ThumbnailCache.shared.invalidate(url: pngURL)
                        count += 1
                    } catch {
                        continue
                    }
                }
            }
            return count
        }.value

        reloadData()
        return totalConverted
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

    /// Đọc thông tin TikTok / Facebook của một Album từ tệp ẩn `.album_info.json`
    func loadAlbumInfo(for album: AlbumItem) -> AlbumProfileInfo {
        let infoURL = album.url.appendingPathComponent(".album_info.json")
        guard let data = try? Data(contentsOf: infoURL),
              let decoded = try? JSONDecoder().decode(AlbumProfileInfo.self, from: data) else {
            return AlbumProfileInfo()
        }
        return decoded
    }

    /// Lưu thông tin TikTok / Facebook của một Album vào tệp ẩn `.album_info.json`
    func saveAlbumInfo(_ info: AlbumProfileInfo, for album: AlbumItem) {
        let infoURL = album.url.appendingPathComponent(".album_info.json")
        do {
            let data = try JSONEncoder().encode(info)
            try data.write(to: infoURL, options: .atomic)
        } catch {
            lastErrorMessage = "Không thể lưu thông tin album: \(error.localizedDescription)"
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
    /// Trả về danh sách `assetIdentifier` đã sao chép thành công để hỏi xóa file gốc
    func importFromPickerResults(_ results: [PHPickerResult], into targetAlbum: AlbumItem?) async -> [String] {
        guard !results.isEmpty else { return [] }

        let destinationDir = targetAlbum?.url ?? dataDirectoryURL
        ensureDataDirectoryExists()

        isImporting = true
        let total = results.count
        var importedAssetIDs: [String] = []

        for (index, result) in results.enumerated() {
            importProgressText = "Đang chép \(index + 1)/\(total)..."
            let provider = result.itemProvider
            var copied = false

            if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
                copied = await copyFileRepresentation(
                    from: provider,
                    typeIdentifier: UTType.movie.identifier,
                    defaultExtension: "mov",
                    to: destinationDir
                )
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                copied = await copyFileRepresentation(
                    from: provider,
                    typeIdentifier: UTType.image.identifier,
                    defaultExtension: "jpg",
                    to: destinationDir
                )
            }

            if copied, let assetID = result.assetIdentifier {
                importedAssetIDs.append(assetID)
            }
        }

        isImporting = false
        importProgressText = ""
        reloadData()
        return importedAssetIDs
    }

    /// Xóa ảnh/video gốc khỏi Bộ sưu tập iPhone theo danh sách localIdentifiers
    func deleteOriginalPhotoAssets(identifiers: [String]) async {
        guard !identifiers.isEmpty else { return }
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            lastErrorMessage = "Ứng dụng chưa được cấp quyền xóa ảnh/video trong Bộ sưu tập."
            return
        }

        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
        guard fetchResult.count > 0 else { return }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(fetchResult)
            }
        } catch {
            lastErrorMessage = "Không thể xóa file gốc: \(error.localizedDescription)"
        }
    }

    /// Lưu một ảnh hoặc video từ thư mục `data` vào Bộ sưu tập ảnh (Photos) của iOS
    func saveMediaToPhotosLibrary(_ item: MediaItem) async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            lastErrorMessage = "Ứng dụng chưa được cấp quyền lưu vào Bộ sưu tập ảnh."
            return false
        }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                switch item.type {
                case .image:
                    PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: item.url)
                case .video:
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: item.url)
                }
            }
            return true
        } catch {
            lastErrorMessage = "Không thể lưu vào Bộ sưu tập: \(error.localizedDescription)"
            return false
        }
    }

    private func copyFileRepresentation(
        from provider: NSItemProvider,
        typeIdentifier: String,
        defaultExtension: String,
        to destinationDir: URL
    ) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { tempURL, error in
                guard let tempURL = tempURL, error == nil else {
                    continuation.resume(returning: false)
                    return
                }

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
                do {
                    try fm.copyItem(at: tempURL, to: destURL)
                    continuation.resume(returning: true)
                } catch {
                    continuation.resume(returning: false)
                }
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
