import Foundation
import Network
import UIKit
import ImageIO
import AVFoundation
import Photos
import CoreSpotlight

/// Thư mục ứng dụng Tệp (Files) trên iOS đã được người dùng cấp quyền truy cập (Security-Scoped Bookmark)
struct IOSFilesBookmarkEntry: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    var bookmarkData: Data
}

/// HTTP Server nội bộ chạy qua Wi-Fi local (giống AirDroid):
/// - Upload ảnh/video từ máy tính vào Album trên iPhone
/// - Xem lưới thumbnail ảnh/video theo từng Album, tự động làm mới sau khi upload
/// - Chọn nhiều, tải về máy tính, xem to và xóa ảnh/video từ trình duyệt web
final class WiFiTransferServer: ObservableObject {
    @Published var isRunning: Bool = false
    @Published var serverURLString: String = ""
    @Published var receivedLog: [String] = []
    @Published var errorMessage: String?

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.huytranst.datagallery.wifiserver", qos: .userInitiated)
    private var activePort: UInt16 = 8080

    private let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "bmp", "tiff", "tif"
    ]
    private let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "avi", "mkv", "3gp"
    ]

    private var dataDirectoryURL: URL {
        DataManager.secureDataDirectoryURL
    }

    func start(port: UInt16 = 8080) {
        stop()
        errorMessage = nil

        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            errorMessage = "Cổng mạng không hợp lệ."
            return
        }

        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let newListener = try NWListener(using: params, on: nwPort)
            self.activePort = port

            newListener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                DispatchQueue.main.async {
                    switch state {
                    case .ready:
                        let ip = Self.getWiFiIPAddress() ?? "127.0.0.1"
                        self.isRunning = true
                        self.serverURLString = "http://\(ip):\(self.activePort)"
                    case .failed(let err):
                        self.isRunning = false
                        self.errorMessage = "Lỗi khởi động Server: \(err.localizedDescription)"
                    case .cancelled:
                        self.isRunning = false
                    default:
                        break
                    }
                }
            }

            newListener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }

            newListener.start(queue: queue)
            self.listener = newListener
        } catch {
            DispatchQueue.main.async {
                self.isRunning = false
                self.errorMessage = "Không thể mở cổng \(port): \(error.localizedDescription)"
            }
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        DispatchQueue.main.async {
            self.isRunning = false
            self.serverURLString = ""
        }
    }

    func clearLog() {
        DispatchQueue.main.async {
            self.receivedLog.removeAll()
        }
    }

    // MARK: - Xử lý HTTP Request & Streaming

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveHeaders(on: connection, buffer: Data())
    }

    private func receiveHeaders(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }

            if error != nil {
                connection.cancel()
                return
            }

            var currentBuffer = buffer
            if let data, !data.isEmpty {
                currentBuffer.append(data)
            }

            let separator = Data("\r\n\r\n".utf8)
            if let range = currentBuffer.range(of: separator) {
                let headerData = currentBuffer[..<range.lowerBound]
                let remainingBody = Data(currentBuffer[range.upperBound...])
                let headerText = String(data: headerData, encoding: .utf8) ?? ""
                self.routeRequest(headerText: headerText, initialBody: remainingBody, connection: connection)
            } else if isComplete || currentBuffer.count > 65536 {
                connection.cancel()
            } else {
                self.receiveHeaders(on: connection, buffer: currentBuffer)
            }
        }
    }

    private func routeRequest(headerText: String, initialBody: Data, connection: NWConnection) {
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendResponse(connection: connection, status: "400 Bad Request", contentType: "text/plain", body: Data("Bad Request".utf8))
            return
        }

        let parts = requestLine.split(separator: " ", maxSplits: 2)
        guard parts.count >= 2 else {
            sendResponse(connection: connection, status: "400 Bad Request", contentType: "text/plain", body: Data("Bad Request".utf8))
            return
        }

        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colonIdx = line.firstIndex(of: ":") {
                let key = line[..<colonIdx].trimmingCharacters(in: .whitespaces).lowercased()
                let val = line[line.index(after: colonIdx)...].trimmingCharacters(in: .whitespaces)
                headers[key] = val
            }
        }

        let urlComponents = URLComponents(string: "http://localhost\(rawTarget)")
        let path = urlComponents?.path ?? "/"
        let contentLength = Int64(headers["content-length"] ?? "0") ?? 0

        if method == "GET" && path == "/" {
            let html = Self.webInterfaceHTML()
            sendResponse(connection: connection, status: "200 OK", contentType: "text/html; charset=utf-8", body: Data(html.utf8))
        } else if method == "GET" && path == "/albums" {
            Task { @MainActor in
                DataManager.shared.reloadData()
                let names = DataManager.shared.albums.map(\.name)
                let json = (try? JSONSerialization.data(withJSONObject: ["albums": names])) ?? Data("{\"albums\":[]}".utf8)
                self.sendResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: json)
            }
        } else if method == "POST" && path == "/albums" {
            readFullSmallBody(connection: connection, accumulated: initialBody, expectedLength: contentLength) { bodyData in
                let obj = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any]
                let albumName = (obj?["name"] as? String) ?? ""
                Task { @MainActor in
                    DataManager.shared.createAlbum(name: albumName)
                    let names = DataManager.shared.albums.map(\.name)
                    let json = (try? JSONSerialization.data(withJSONObject: ["ok": true, "albums": names])) ?? Data("{\"ok\":true}".utf8)
                    self.sendResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: json)
                }
            }
        } else if method == "GET" && path == "/items" {
            let albumParam = urlComponents?.queryItems?.first(where: { $0.name == "album" })?.value ?? ""
            handleListItems(albumParam: albumParam, connection: connection)
        } else if method == "GET" && path == "/thumb" {
            let relPath = urlComponents?.queryItems?.first(where: { $0.name == "path" })?.value ?? ""
            handleServeThumbnail(relativePath: relPath, connection: connection)
        } else if method == "GET" && path == "/file" {
            let relPath = urlComponents?.queryItems?.first(where: { $0.name == "path" })?.value ?? ""
            let isDownload = urlComponents?.queryItems?.first(where: { $0.name == "download" })?.value == "1"
            handleServeFile(relativePath: relPath, asAttachment: isDownload, connection: connection)
        } else if method == "POST" && path == "/delete" {
            readFullSmallBody(connection: connection, accumulated: initialBody, expectedLength: contentLength) { bodyData in
                self.handleDeleteItems(bodyData: bodyData, connection: connection)
            }
        } else if method == "POST" && path == "/move" {
            readFullSmallBody(connection: connection, accumulated: initialBody, expectedLength: contentLength) { bodyData in
                self.handleMoveItems(bodyData: bodyData, connection: connection)
            }
        } else if method == "POST" && path == "/download-zip" {
            readFullSmallBody(connection: connection, accumulated: initialBody, expectedLength: contentLength) { bodyData in
                self.handleDownloadZip(bodyData: bodyData, connection: connection)
            }
        } else if method == "POST" && path == "/upload" {
            let albumParam = urlComponents?.queryItems?.first(where: { $0.name == "album" })?.value ?? ""
            let encodedName = headers["x-file-name"] ?? "upload_\(Int(Date().timeIntervalSince1970)).jpg"
            let rawFilename = encodedName.removingPercentEncoding ?? encodedName
            handleStreamingUpload(
                connection: connection,
                albumName: albumParam,
                filename: rawFilename,
                contentLength: contentLength,
                initialBody: initialBody
            )
        } else if method == "POST" && path == "/upload-ipa" {
            let encodedName = headers["x-file-name"] ?? "app_\(Int(Date().timeIntervalSince1970)).ipa"
            let rawFilename = encodedName.removingPercentEncoding ?? encodedName
            handleStreamingIPAUpload(
                connection: connection,
                filename: rawFilename,
                contentLength: contentLength,
                initialBody: initialBody
            )
        } else if method == "GET" && path == "/ipa" {
            let nameParam = urlComponents?.queryItems?.first(where: { $0.name == "name" })?.value ?? ""
            handleServeIPAFile(filename: nameParam, connection: connection)
        } else if method == "GET" && path == "/ios-files" {
            let folderId = urlComponents?.queryItems?.first(where: { $0.name == "folderId" })?.value ?? "all"
            handleScanIOSFiles(folderId: folderId, connection: connection)
        } else if method == "GET" && path == "/ios-file-thumb" {
            let folderId = urlComponents?.queryItems?.first(where: { $0.name == "folderId" })?.value ?? ""
            let relPath = urlComponents?.queryItems?.first(where: { $0.name == "path" })?.value ?? ""
            handleServeIOSFileThumb(folderId: folderId, relativePath: relPath, connection: connection)
        } else if method == "GET" && path == "/ios-file" {
            let folderId = urlComponents?.queryItems?.first(where: { $0.name == "folderId" })?.value ?? ""
            let relPath = urlComponents?.queryItems?.first(where: { $0.name == "path" })?.value ?? ""
            let isDownload = urlComponents?.queryItems?.first(where: { $0.name == "download" })?.value == "1"
            handleServeIOSFile(folderId: folderId, relativePath: relPath, asAttachment: isDownload, connection: connection)
        } else if method == "POST" && path == "/ios-files-delete" {
            readFullSmallBody(connection: connection, accumulated: initialBody, expectedLength: contentLength) { bodyData in
                self.handleDeleteIOSFiles(bodyData: bodyData, connection: connection)
            }
        } else if method == "POST" && path == "/ios-files-clear-trash" {
            readFullSmallBody(connection: connection, accumulated: initialBody, expectedLength: contentLength) { bodyData in
                self.handleClearIOSTrash(bodyData: bodyData, connection: connection)
            }
        } else if method == "POST" && path == "/ios-files-clear-recents" {
            readFullSmallBody(connection: connection, accumulated: initialBody, expectedLength: contentLength) { bodyData in
                self.handleClearIOSRecentsAndBroken(bodyData: bodyData, connection: connection)
            }
        } else if method == "POST" && path == "/ios-files-to-photos" {
            readFullSmallBody(connection: connection, accumulated: initialBody, expectedLength: contentLength) { bodyData in
                self.handleSaveIOSFilesToPhotos(bodyData: bodyData, connection: connection)
            }
        } else {
            sendResponse(connection: connection, status: "404 Not Found", contentType: "text/plain", body: Data("Not Found".utf8))
        }
    }

    // MARK: - Danh sách ảnh/video, Thumbnail, Download & Xóa

    private func handleListItems(albumParam: String, connection: NWConnection) {
        let baseDataURL = dataDirectoryURL
        let fm = FileManager.default
        var targetFiles: [(url: URL, relPath: String, type: String, size: Int64, date: Date)] = []

        func scanDir(_ dir: URL, prefix: String) {
            guard let contents = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .creationDateKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { return }

            for url in contents {
                let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .creationDateKey, .contentModificationDateKey])
                guard vals?.isRegularFile == true else { continue }
                let ext = url.pathExtension.lowercased()
                let type: String
                if imageExtensions.contains(ext) {
                    type = "image"
                } else if videoExtensions.contains(ext) {
                    type = "video"
                } else {
                    continue
                }
                let size = Int64(vals?.fileSize ?? 0)
                let date = vals?.creationDate ?? vals?.contentModificationDate ?? Date.distantPast
                let rel = prefix.isEmpty ? url.lastPathComponent : "\(prefix)/\(url.lastPathComponent)"
                targetFiles.append((url, rel, type, size, date))
            }
        }

        if albumParam == "__photos__" {
            handleListPhotosLibraryItems(connection: connection)
            return
        }

        if albumParam == "__all__" {
            scanDir(baseDataURL, prefix: "")
            if let subdirs = try? fm.contentsOfDirectory(at: baseDataURL, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                for dir in subdirs {
                    let isDir = (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                    let name = dir.lastPathComponent
                    if isDir && name.lowercased() != "music" && name.lowercased() != "voices" {
                        scanDir(dir, prefix: name)
                    }
                }
            }
        } else if albumParam.isEmpty {
            scanDir(baseDataURL, prefix: "")
        } else {
            let safeAlbum = sanitizeFilename(albumParam)
            let albumDir = baseDataURL.appendingPathComponent(safeAlbum, isDirectory: true)
            scanDir(albumDir, prefix: safeAlbum)
        }

        targetFiles.sort { $0.date > $1.date }

        let isoFormatter = ISO8601DateFormatter()
        let itemsJSON: [[String: Any]] = targetFiles.map { entry in
            [
                "path": entry.relPath,
                "name": entry.url.lastPathComponent,
                "type": entry.type,
                "size": entry.size,
                "date": isoFormatter.string(from: entry.date)
            ]
        }

        let payload = (try? JSONSerialization.data(withJSONObject: ["items": itemsJSON])) ?? Data("{\"items\":[]}".utf8)
        sendResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: payload)
    }

    private func resolveSafeMediaURL(relativePath: String) -> URL? {
        let cleaned = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleaned.isEmpty, !cleaned.contains("..") else { return nil }
        let candidate = dataDirectoryURL.appendingPathComponent(cleaned).standardizedFileURL
        let baseStd = dataDirectoryURL.standardizedFileURL
        guard candidate.path.hasPrefix(baseStd.path) else { return nil }
        guard FileManager.default.fileExists(atPath: candidate.path) else { return nil }
        return candidate
    }

    private func handleServeThumbnail(relativePath: String, connection: NWConnection) {
        if relativePath.hasPrefix("photos://") {
            let localID = String(relativePath.dropFirst("photos://".count))
            handleServePhotosThumbnail(localIdentifier: localID, connection: connection)
            return
        }

        guard let fileURL = resolveSafeMediaURL(relativePath: relativePath) else {
            sendResponse(connection: connection, status: "404 Not Found", contentType: "text/plain", body: Data("Not Found".utf8))
            return
        }

        let ext = fileURL.pathExtension.lowercased()
        var jpegData: Data?

        if imageExtensions.contains(ext) {
            if let source = CGImageSourceCreateWithURL(fileURL as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) {
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 280
                ]
                if let cgImg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                    jpegData = UIImage(cgImage: cgImg).jpegData(compressionQuality: 0.72)
                }
            }
        } else if videoExtensions.contains(ext) {
            let asset = AVURLAsset(url: fileURL)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 280, height: 280)
            let time = CMTime(seconds: 0.1, preferredTimescale: 600)
            if let cgImg = try? generator.copyCGImage(at: time, actualTime: nil) {
                jpegData = UIImage(cgImage: cgImg).jpegData(compressionQuality: 0.72)
            }
        }

        if let jpegData {
            sendResponse(
                connection: connection,
                status: "200 OK",
                contentType: "image/jpeg",
                extraHeaders: "Cache-Control: public, max-age=3600\r\n",
                body: jpegData
            )
        } else {
            sendResponse(connection: connection, status: "404 Not Found", contentType: "text/plain", body: Data("No Thumb".utf8))
        }
    }

    private func handleServeFile(relativePath: String, asAttachment: Bool, connection: NWConnection) {
        if relativePath.hasPrefix("photos://") {
            let localID = String(relativePath.dropFirst("photos://".count))
            handleServePhotosFile(localIdentifier: localID, asAttachment: asAttachment, connection: connection)
            return
        }

        guard let fileURL = resolveSafeMediaURL(relativePath: relativePath),
              let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let fileSize = (attrs[.size] as? NSNumber)?.int64Value,
              let handle = try? FileHandle(forReadingFrom: fileURL) else {
            sendResponse(connection: connection, status: "404 Not Found", contentType: "text/plain", body: Data("Not Found".utf8))
            return
        }

        let mimeType = mimeTypeForExtension(fileURL.pathExtension.lowercased())
        let filename = fileURL.lastPathComponent
        let disposition = asAttachment ? "Content-Disposition: attachment; filename=\"\(filename)\"\r\n" : ""
        let header = "HTTP/1.1 200 OK\r\nContent-Type: \(mimeType)\r\nContent-Length: \(fileSize)\r\n\(disposition)Connection: close\r\nAccess-Control-Allow-Origin: *\r\n\r\n"

        connection.send(content: Data(header.utf8), completion: .contentProcessed { [weak self] err in
            if err != nil {
                try? handle.close()
                connection.cancel()
                return
            }
            self?.streamNextFileChunk(connection: connection, handle: handle)
        })
    }

    private func streamNextFileChunk(connection: NWConnection, handle: FileHandle) {
        let chunkSize = 256 * 1024 // 256 KB
        let chunk = (try? handle.read(upToCount: chunkSize)) ?? Data()
        if chunk.isEmpty {
            try? handle.close()
            connection.cancel()
            return
        }
        connection.send(content: chunk, completion: .contentProcessed { [weak self] err in
            if err != nil {
                try? handle.close()
                connection.cancel()
                return
            }
            self?.streamNextFileChunk(connection: connection, handle: handle)
        })
    }

    private func handleDeleteItems(bodyData: Data, connection: NWConnection) {
        let obj = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any]
        let paths = (obj?["paths"] as? [String]) ?? []
        var deletedCount = 0
        var photoIDsToDelete: [String] = []

        for relPath in paths {
            if relPath.hasPrefix("photos://") {
                photoIDsToDelete.append(String(relPath.dropFirst("photos://".count)))
            } else if let fileURL = resolveSafeMediaURL(relativePath: relPath) {
                ThumbnailCache.shared.invalidate(url: fileURL)
                if (try? FileManager.default.removeItem(at: fileURL)) != nil {
                    deletedCount += 1
                }
            }
        }

        if !photoIDsToDelete.isEmpty {
            Task {
                let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                var photoDeleted = 0
                if status == .authorized || status == .limited {
                    let assets = PHAsset.fetchAssets(withLocalIdentifiers: photoIDsToDelete, options: nil)
                    if assets.count > 0 {
                        do {
                            try await PHPhotoLibrary.shared().performChanges {
                                PHAssetChangeRequest.deleteAssets(assets)
                            }
                            photoDeleted = assets.count
                        } catch {}
                    }
                }
                let total = deletedCount + photoDeleted
                DispatchQueue.main.async {
                    DataManager.shared.reloadData()
                    if total > 0 {
                        self.receivedLog.insert("🗑 Đã xóa \(total) tệp từ Web", at: 0)
                    }
                }
                let json = (try? JSONSerialization.data(withJSONObject: ["ok": true, "deleted": total])) ?? Data("{\"ok\":true}".utf8)
                self.sendResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: json)
            }
            return
        }

        DispatchQueue.main.async {
            DataManager.shared.reloadData()
            if deletedCount > 0 {
                self.receivedLog.insert("🗑 Đã xóa \(deletedCount) tệp từ Web", at: 0)
            }
        }

        let json = (try? JSONSerialization.data(withJSONObject: ["ok": true, "deleted": deletedCount])) ?? Data("{\"ok\":true}".utf8)
        sendResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: json)
    }

    // MARK: - Bộ sưu tập iPhone (PHPhotoLibrary) cho Web UI

    private func handleListPhotosLibraryItems(connection: NWConnection) {
        Task {
            let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            guard status == .authorized || status == .limited else {
                let errJSON = Data("{\"items\":[],\"error\":\"Chưa cấp quyền Bộ sưu tập iPhone\"}".utf8)
                self.sendResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: errJSON)
                return
            }

            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.fetchLimit = 300
            let fetchResult = PHAsset.fetchAssets(with: options)

            let isoFormatter = ISO8601DateFormatter()
            var itemsJSON: [[String: Any]] = []
            fetchResult.enumerateObjects { asset, _, _ in
                let typeStr: String
                switch asset.mediaType {
                case .image: typeStr = "image"
                case .video: typeStr = "video"
                default: return
                }
                let resources = PHAssetResource.assetResources(for: asset)
                let primaryRes = resources.first(where: { $0.type == .photo || $0.type == .video || $0.type == .fullSizePhoto || $0.type == .fullSizeVideo }) ?? resources.first
                let filename = primaryRes?.originalFilename ?? (typeStr == "video" ? "video.mov" : "image.jpg")
                let fileSize = (primaryRes?.value(forKey: "fileSize") as? Int64) ?? 0
                let dateStr = isoFormatter.string(from: asset.creationDate ?? Date.distantPast)

                itemsJSON.append([
                    "path": "photos://\(asset.localIdentifier)",
                    "name": filename,
                    "type": typeStr,
                    "size": fileSize,
                    "date": dateStr
                ])
            }

            let payload = (try? JSONSerialization.data(withJSONObject: ["items": itemsJSON])) ?? Data("{\"items\":[]}".utf8)
            self.sendResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: payload)
        }
    }

    private func handleServePhotosThumbnail(localIdentifier: String, connection: NWConnection) {
        let result = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
        guard let asset = result.firstObject else {
            sendResponse(connection: connection, status: "404 Not Found", contentType: "text/plain", body: Data("Not Found".utf8))
            return
        }

        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        options.isSynchronous = false

        PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: 280, height: 280),
            contentMode: .aspectFill,
            options: options
        ) { image, info in
            let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            if isDegraded { return }
            if let image, let jpegData = image.jpegData(compressionQuality: 0.72) {
                self.sendResponse(
                    connection: connection,
                    status: "200 OK",
                    contentType: "image/jpeg",
                    extraHeaders: "Cache-Control: public, max-age=3600\r\n",
                    body: jpegData
                )
            } else {
                self.sendResponse(connection: connection, status: "404 Not Found", contentType: "text/plain", body: Data("No Thumb".utf8))
            }
        }
    }

    private func handleServePhotosFile(localIdentifier: String, asAttachment: Bool, connection: NWConnection) {
        let result = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
        guard let asset = result.firstObject else {
            sendResponse(connection: connection, status: "404 Not Found", contentType: "text/plain", body: Data("Not Found".utf8))
            return
        }

        let resources = PHAssetResource.assetResources(for: asset)
        guard let resource = resources.first(where: { $0.type == .fullSizeVideo || $0.type == .video || $0.type == .fullSizePhoto || $0.type == .photo }) ?? resources.first else {
            sendResponse(connection: connection, status: "404 Not Found", contentType: "text/plain", body: Data("Not Found".utf8))
            return
        }

        let filename = resource.originalFilename
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("ph_\(UUID().uuidString)_\(filename)")
        try? FileManager.default.removeItem(at: tempURL)

        let reqOptions = PHAssetResourceRequestOptions()
        reqOptions.isNetworkAccessAllowed = true

        PHAssetResourceManager.default().writeData(for: resource, toFile: tempURL, options: reqOptions) { error in
            if error != nil {
                try? FileManager.default.removeItem(at: tempURL)
                self.sendResponse(connection: connection, status: "500 Internal Server Error", contentType: "text/plain", body: Data("Error".utf8))
                return
            }

            guard let attrs = try? FileManager.default.attributesOfItem(atPath: tempURL.path),
                  let fileSize = (attrs[.size] as? NSNumber)?.int64Value,
                  let handle = try? FileHandle(forReadingFrom: tempURL) else {
                try? FileManager.default.removeItem(at: tempURL)
                self.sendResponse(connection: connection, status: "404 Not Found", contentType: "text/plain", body: Data("Not Found".utf8))
                return
            }

            let ext = (filename as NSString).pathExtension.lowercased()
            let mimeType = self.mimeTypeForExtension(ext)
            let disposition = asAttachment ? "Content-Disposition: attachment; filename=\"\(filename)\"\r\n" : ""
            let header = "HTTP/1.1 200 OK\r\nContent-Type: \(mimeType)\r\nContent-Length: \(fileSize)\r\n\(disposition)Connection: close\r\nAccess-Control-Allow-Origin: *\r\n\r\n"

            connection.send(content: Data(header.utf8), completion: .contentProcessed { err in
                if err != nil {
                    try? handle.close()
                    try? FileManager.default.removeItem(at: tempURL)
                    connection.cancel()
                    return
                }
                self.streamTempFileAndDelete(connection: connection, handle: handle, tempURL: tempURL)
            })
        }
    }

    private func streamTempFileAndDelete(connection: NWConnection, handle: FileHandle, tempURL: URL) {
        let chunkSize = 256 * 1024
        let chunk = (try? handle.read(upToCount: chunkSize)) ?? Data()
        if chunk.isEmpty {
            try? handle.close()
            try? FileManager.default.removeItem(at: tempURL)
            connection.cancel()
            return
        }
        connection.send(content: chunk, completion: .contentProcessed { [weak self] err in
            if err != nil {
                try? handle.close()
                try? FileManager.default.removeItem(at: tempURL)
                connection.cancel()
                return
            }
            self?.streamTempFileAndDelete(connection: connection, handle: handle, tempURL: tempURL)
        })
    }

    private func handleMoveItems(bodyData: Data, connection: NWConnection) {
        let obj = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any]
        let paths = (obj?["paths"] as? [String]) ?? []
        let targetAlbum = (obj?["targetAlbum"] as? String) ?? ""

        let fm = FileManager.default
        let destDir: URL
        if targetAlbum.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || targetAlbum == "__all__" {
            destDir = dataDirectoryURL
        } else {
            let safeAlbum = sanitizeFilename(targetAlbum)
            destDir = dataDirectoryURL.appendingPathComponent(safeAlbum, isDirectory: true)
            try? fm.createDirectory(at: destDir, withIntermediateDirectories: true)
        }

        var movedCount = 0
        for relPath in paths {
            guard let sourceURL = resolveSafeMediaURL(relativePath: relPath) else { continue }
            if sourceURL.deletingLastPathComponent().standardizedFileURL == destDir.standardizedFileURL {
                continue
            }
            let destURL = uniqueFileURL(in: destDir, preferred: sourceURL.lastPathComponent, fm: fm)
            do {
                ThumbnailCache.shared.invalidate(url: sourceURL)
                try fm.moveItem(at: sourceURL, to: destURL)
                movedCount += 1
            } catch {
                continue
            }
        }

        let targetLabel = targetAlbum.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Chưa phân loại" : targetAlbum
        DispatchQueue.main.async {
            DataManager.shared.reloadData()
            if movedCount > 0 {
                self.receivedLog.insert("📦 Đã chuyển \(movedCount) tệp → \(targetLabel)", at: 0)
            }
        }

        let json = (try? JSONSerialization.data(withJSONObject: ["ok": true, "moved": movedCount])) ?? Data("{\"ok\":true}".utf8)
        sendResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: json)
    }

    private func handleDownloadZip(bodyData: Data, connection: NWConnection) {
        let obj = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any]
        let paths = (obj?["paths"] as? [String]) ?? []

        guard !paths.isEmpty else {
            sendResponse(connection: connection, status: "400 Bad Request", contentType: "text/plain", body: Data("No paths".utf8))
            return
        }

        Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let stageDir = fm.temporaryDirectory.appendingPathComponent("zip_stage_\(UUID().uuidString)", isDirectory: true)
            try? fm.createDirectory(at: stageDir, withIntermediateDirectories: true)

            for relPath in paths {
                if relPath.hasPrefix("photos://") {
                    let localID = String(relPath.dropFirst("photos://".count))
                    let result = PHAsset.fetchAssets(withLocalIdentifiers: [localID], options: nil)
                    if let asset = result.firstObject {
                        let resources = PHAssetResource.assetResources(for: asset)
                        if let resource = resources.first(where: { $0.type == .fullSizeVideo || $0.type == .video || $0.type == .fullSizePhoto || $0.type == .photo }) ?? resources.first {
                            let dest = self.uniqueFileURL(in: stageDir, preferred: resource.originalFilename, fm: fm)
                            let reqOpts = PHAssetResourceRequestOptions()
                            reqOpts.isNetworkAccessAllowed = true
                            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                                PHAssetResourceManager.default().writeData(for: resource, toFile: dest, options: reqOpts) { _ in
                                    cont.resume()
                                }
                            }
                        }
                    }
                } else if let sourceURL = self.resolveSafeMediaURL(relativePath: relPath) {
                    let dest = self.uniqueFileURL(in: stageDir, preferred: sourceURL.lastPathComponent, fm: fm)
                    try? fm.copyItem(at: sourceURL, to: dest)
                }
            }

            let tempZipURL = fm.temporaryDirectory.appendingPathComponent("DataGallery_\(Int(Date().timeIntervalSince1970)).zip")
            try? fm.removeItem(at: tempZipURL)

            var coordError: NSError?
            var zippedSuccess = false
            let coordinator = NSFileCoordinator()
            coordinator.coordinate(readingItemAt: stageDir, options: .forUploading, error: &coordError) { zippedURL in
                do {
                    try fm.copyItem(at: zippedURL, to: tempZipURL)
                    zippedSuccess = true
                } catch {
                    zippedSuccess = false
                }
            }

            try? fm.removeItem(at: stageDir)

            guard zippedSuccess,
                  let attrs = try? fm.attributesOfItem(atPath: tempZipURL.path),
                  let fileSize = (attrs[.size] as? NSNumber)?.int64Value,
                  let handle = try? FileHandle(forReadingFrom: tempZipURL) else {
                try? fm.removeItem(at: tempZipURL)
                self.sendResponse(connection: connection, status: "500 Internal Server Error", contentType: "text/plain", body: Data("ZIP Error".utf8))
                return
            }

            let header = "HTTP/1.1 200 OK\r\nContent-Type: application/zip\r\nContent-Length: \(fileSize)\r\nContent-Disposition: attachment; filename=\"DataGallery_Selected.zip\"\r\nConnection: close\r\nAccess-Control-Allow-Origin: *\r\n\r\n"
            connection.send(content: Data(header.utf8), completion: .contentProcessed { err in
                if err != nil {
                    try? handle.close()
                    try? fm.removeItem(at: tempZipURL)
                    connection.cancel()
                    return
                }
                self.streamTempFileAndDelete(connection: connection, handle: handle, tempURL: tempZipURL)
            })
        }
    }

    private func mimeTypeForExtension(_ ext: String) -> String {
        switch ext {
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "heic", "heif": return "image/heic"
        case "mp4", "m4v": return "video/mp4"
        case "mov": return "video/quicktime"
        default: return "application/octet-stream"
        }
    }

    // MARK: - Upload & Phục vụ file .IPA cho TrollStore

    private func handleServeIPAFile(filename: String, connection: NWConnection) {
        let safeName = sanitizeFilename(filename)
        let ipaURL = dataDirectoryURL
            .appendingPathComponent("ipa", isDirectory: true)
            .appendingPathComponent(safeName)

        guard !safeName.isEmpty,
              FileManager.default.fileExists(atPath: ipaURL.path),
              let attrs = try? FileManager.default.attributesOfItem(atPath: ipaURL.path),
              let fileSize = (attrs[.size] as? NSNumber)?.int64Value,
              let handle = try? FileHandle(forReadingFrom: ipaURL) else {
            sendResponse(connection: connection, status: "404 Not Found", contentType: "text/plain", body: Data("IPA Not Found".utf8))
            return
        }

        let header = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: \(fileSize)\r\nContent-Disposition: attachment; filename=\"\(safeName)\"\r\nConnection: close\r\nAccess-Control-Allow-Origin: *\r\n\r\n"
        connection.send(content: Data(header.utf8), completion: .contentProcessed { [weak self] err in
            if err != nil {
                try? handle.close()
                connection.cancel()
                return
            }
            self?.streamNextFileChunk(connection: connection, handle: handle)
        })
    }

    private func handleStreamingIPAUpload(
        connection: NWConnection,
        filename: String,
        contentLength: Int64,
        initialBody: Data
    ) {
        let fm = FileManager.default
        let ipaDir = dataDirectoryURL.appendingPathComponent("ipa", isDirectory: true)
        try? fm.createDirectory(at: ipaDir, withIntermediateDirectories: true)

        var safeFile = sanitizeFilename(filename)
        if !safeFile.lowercased().hasSuffix(".ipa") {
            safeFile += ".ipa"
        }
        let destURL = uniqueFileURL(in: ipaDir, preferred: safeFile, fm: fm)

        fm.createFile(atPath: destURL.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: destURL) else {
            sendResponse(connection: connection, status: "500 Internal Server Error", contentType: "application/json", body: Data("{\"ok\":false}".utf8))
            return
        }

        var receivedBytes: Int64 = 0
        if !initialBody.isEmpty {
            let toWrite = Int64(initialBody.count) > contentLength
                ? Data(initialBody.prefix(Int(contentLength)))
                : initialBody
            try? handle.write(contentsOf: toWrite)
            receivedBytes += Int64(toWrite.count)
        }

        if receivedBytes >= contentLength {
            finishUpload(handle: handle, destURL: destURL, albumName: "IPA (TrollStore)", connection: connection)
            return
        }

        receiveUploadChunk(
            connection: connection,
            handle: handle,
            destURL: destURL,
            albumName: "IPA (TrollStore)",
            receivedBytes: receivedBytes,
            contentLength: contentLength
        )
    }

    // MARK: - Xử lý Upload Streaming

    private func readFullSmallBody(
        connection: NWConnection,
        accumulated: Data,
        expectedLength: Int64,
        completion: @escaping (Data) -> Void
    ) {
        if Int64(accumulated.count) >= expectedLength {
            completion(Data(accumulated.prefix(Int(expectedLength))))
            return
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self, error == nil else {
                connection.cancel()
                return
            }
            var nextData = accumulated
            if let data { nextData.append(data) }
            if Int64(nextData.count) >= expectedLength || isComplete {
                completion(Data(nextData.prefix(Int(expectedLength))))
            } else {
                self.readFullSmallBody(connection: connection, accumulated: nextData, expectedLength: expectedLength, completion: completion)
            }
        }
    }

    private func handleStreamingUpload(
        connection: NWConnection,
        albumName: String,
        filename: String,
        contentLength: Int64,
        initialBody: Data
    ) {
        let fm = FileManager.default
        let isPhotosTarget = (albumName == "__photos__")
        let targetDir: URL
        if isPhotosTarget {
            targetDir = fm.temporaryDirectory
        } else if albumName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || albumName == "__all__" {
            targetDir = dataDirectoryURL
        } else {
            let safeAlbum = sanitizeFilename(albumName)
            targetDir = dataDirectoryURL.appendingPathComponent(safeAlbum, isDirectory: true)
            try? fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
        }

        let safeFile = sanitizeFilename(filename)
        let destURL = uniqueFileURL(in: targetDir, preferred: safeFile.isEmpty ? "media.bin" : safeFile, fm: fm)

        fm.createFile(atPath: destURL.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: destURL) else {
            sendResponse(connection: connection, status: "500 Internal Server Error", contentType: "application/json", body: Data("{\"ok\":false}".utf8))
            return
        }

        var receivedBytes: Int64 = 0
        if !initialBody.isEmpty {
            let toWrite = Int64(initialBody.count) > contentLength
                ? Data(initialBody.prefix(Int(contentLength)))
                : initialBody
            try? handle.write(contentsOf: toWrite)
            receivedBytes += Int64(toWrite.count)
        }

        if receivedBytes >= contentLength {
            finishUpload(handle: handle, destURL: destURL, albumName: albumName, connection: connection)
            return
        }

        receiveUploadChunk(
            connection: connection,
            handle: handle,
            destURL: destURL,
            albumName: albumName,
            receivedBytes: receivedBytes,
            contentLength: contentLength
        )
    }

    private func receiveUploadChunk(
        connection: NWConnection,
        handle: FileHandle,
        destURL: URL,
        albumName: String,
        receivedBytes: Int64,
        contentLength: Int64
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else {
                try? handle.close()
                connection.cancel()
                return
            }

            if error != nil {
                try? handle.close()
                try? FileManager.default.removeItem(at: destURL)
                connection.cancel()
                return
            }

            var updatedReceived = receivedBytes
            if let data, !data.isEmpty {
                let remaining = max(0, contentLength - updatedReceived)
                let slice = Int64(data.count) > remaining ? Data(data.prefix(Int(remaining))) : data
                try? handle.write(contentsOf: slice)
                updatedReceived += Int64(slice.count)
            }

            if updatedReceived >= contentLength || isComplete {
                self.finishUpload(handle: handle, destURL: destURL, albumName: albumName, connection: connection)
            } else {
                self.receiveUploadChunk(
                    connection: connection,
                    handle: handle,
                    destURL: destURL,
                    albumName: albumName,
                    receivedBytes: updatedReceived,
                    contentLength: contentLength
                )
            }
        }
    }

    private func finishUpload(handle: FileHandle, destURL: URL, albumName: String, connection: NWConnection) {
        try? handle.close()
        let savedName = destURL.lastPathComponent

        if albumName == "__photos__" {
            let ext = destURL.pathExtension.lowercased()
            let isVideo = videoExtensions.contains(ext)
            Task {
                let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                var ok = false
                if status == .authorized || status == .limited {
                    do {
                        try await PHPhotoLibrary.shared().performChanges {
                            if isVideo {
                                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: destURL)
                            } else {
                                PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: destURL)
                            }
                        }
                        ok = true
                    } catch {
                        ok = false
                    }
                }
                try? FileManager.default.removeItem(at: destURL)
                DispatchQueue.main.async {
                    if ok {
                        self.receivedLog.insert("✓ \(savedName) → Bộ sưu tập iPhone", at: 0)
                        if self.receivedLog.count > 50 { self.receivedLog.removeLast() }
                    }
                }
                let json = (try? JSONSerialization.data(withJSONObject: ["ok": ok, "file": savedName])) ?? Data("{\"ok\":false}".utf8)
                self.sendResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: json)
            }
            return
        }

        let targetLabel = (albumName.isEmpty || albumName == "__all__") ? "Chưa phân loại" : albumName

        DispatchQueue.main.async {
            DataManager.shared.reloadData()
            self.receivedLog.insert("✓ \(savedName) → \(targetLabel)", at: 0)
            if self.receivedLog.count > 50 {
                self.receivedLog.removeLast()
            }
        }

        let json = (try? JSONSerialization.data(withJSONObject: ["ok": true, "file": savedName])) ?? Data("{\"ok\":true}".utf8)
        sendResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: json)
    }

    private func sendResponse(
        connection: NWConnection,
        status: String,
        contentType: String,
        extraHeaders: String = "",
        body: Data
    ) {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\n\(extraHeaders)Connection: close\r\nAccess-Control-Allow-Origin: *\r\n\r\n"
        var fullData = Data(header.utf8)
        fullData.append(body)
        connection.send(content: fullData, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    // MARK: - Quản lý File trong ứng dụng Tệp (Files) của iOS (Hỗ trợ nhiều thư mục Security-Scoped Bookmarks, .Trash, File lỗi/không tồn tại & NSFileCoordinator)

    private static let legacyIOSFilesFolderBookmarkKey = "wifiIOSFilesFolderBookmarkData"
    private static let iosFilesFoldersListKey = "wifiIOSFilesFoldersListData"
    static let defaultIPAFolderID = "__default_ipa__"

    /// Tự động chuyển đổi bookmark cũ (1 thư mục) sang danh sách nhiều thư mục nếu có
    private static func migrateLegacyBookmarkIfNeeded() {
        let defaults = UserDefaults.standard
        guard defaults.data(forKey: iosFilesFoldersListKey) == nil,
              let legacyData = defaults.data(forKey: legacyIOSFilesFolderBookmarkKey) else {
            return
        }
        var isStale = false
        let name: String
        if let url = try? URL(resolvingBookmarkData: legacyData, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale) {
            name = url.lastPathComponent
        } else {
            name = "Thư mục Tệp iOS"
        }
        let entry = IOSFilesBookmarkEntry(id: UUID().uuidString, name: name, bookmarkData: legacyData)
        if let encoded = try? JSONEncoder().encode([entry]) {
            defaults.set(encoded, forKey: iosFilesFoldersListKey)
        }
        defaults.removeObject(forKey: legacyIOSFilesFolderBookmarkKey)
    }

    /// Danh sách các thư mục ứng dụng Tệp (Files) iOS đã được người dùng cấp quyền
    static func loadCustomIOSFilesFolders() -> [IOSFilesBookmarkEntry] {
        migrateLegacyBookmarkIfNeeded()
        guard let data = UserDefaults.standard.data(forKey: iosFilesFoldersListKey),
              let list = try? JSONDecoder().decode([IOSFilesBookmarkEntry].self, from: data) else {
            return []
        }
        return list
    }

    private static func saveCustomIOSFilesFolders(_ entries: [IOSFilesBookmarkEntry]) {
        if let encoded = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(encoded, forKey: iosFilesFoldersListKey)
        }
    }

    /// Tên hiển thị tóm tắt các thư mục iOS Files đang gắn
    static var selectedIOSFilesFolderDisplayName: String {
        let folders = loadCustomIOSFilesFolders()
        if folders.isEmpty {
            return "Chưa gắn thư mục Tệp iOS (chỉ có data/ipa)"
        }
        if folders.count == 1 {
            return folders[0].name
        }
        return "\(folders.count) thư mục: " + folders.map(\.name).joined(separator: ", ")
    }

    static var hasCustomIOSFilesFolder: Bool {
        !loadCustomIOSFilesFolders().isEmpty
    }

    /// Thêm (hoặc cập nhật) một thư mục từ ứng dụng Tệp (Files) iOS vào danh sách quản lý
    @discardableResult
    static func saveCustomIOSFilesFolder(url: URL) -> Bool {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        guard let bookmark = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) else {
            return false
        }
        var list = loadCustomIOSFilesFolders()
        let stdPath = url.standardizedFileURL.path
        let folderName = url.lastPathComponent.isEmpty ? "Thư mục Tệp iOS" : url.lastPathComponent

        // Nếu đã có thư mục trùng đường dẫn thì cập nhật lại bookmark thay vì tạo trùng
        if let existingIdx = list.firstIndex(where: { entry in
            var stale = false
            if let existingURL = try? URL(resolvingBookmarkData: entry.bookmarkData, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) {
                return existingURL.standardizedFileURL.path == stdPath
            }
            return false
        }) {
            list[existingIdx].name = folderName
            list[existingIdx].bookmarkData = bookmark
        } else {
            list.append(IOSFilesBookmarkEntry(id: UUID().uuidString, name: folderName, bookmarkData: bookmark))
        }
        saveCustomIOSFilesFolders(list)
        return true
    }

    static func removeCustomIOSFilesFolder(id: String) {
        var list = loadCustomIOSFilesFolders()
        list.removeAll { $0.id == id }
        saveCustomIOSFilesFolders(list)
    }

    static func clearCustomIOSFilesFolder() {
        UserDefaults.standard.removeObject(forKey: iosFilesFoldersListKey)
        UserDefaults.standard.removeObject(forKey: legacyIOSFilesFolderBookmarkKey)
    }

    private static func resolveBookmarkEntry(_ entry: IOSFilesBookmarkEntry) -> URL? {
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: entry.bookmarkData, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale) else {
            return nil
        }
        if isStale {
            _ = saveCustomIOSFilesFolder(url: url)
        }
        return url
    }

    private var defaultIPADirectoryURL: URL {
        dataDirectoryURL.appendingPathComponent("ipa", isDirectory: true)
    }

    /// Thực thi tác vụ an toàn trên một thư mục nguồn cụ thể theo `folderId`
    private func withIOSFilesRoot<T>(folderId: String, _ body: (URL, String, Bool) -> T) -> T? {
        if folderId == Self.defaultIPAFolderID || folderId.isEmpty {
            let ipaDir = defaultIPADirectoryURL.standardizedFileURL
            return body(ipaDir, "data/ipa (TrollStore)", false)
        }
        let entries = Self.loadCustomIOSFilesFolders()
        guard let entry = entries.first(where: { $0.id == folderId }),
              let customURL = Self.resolveBookmarkEntry(entry) else {
            return nil
        }
        let accessed = customURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { customURL.stopAccessingSecurityScopedResource() }
        }
        return body(customURL.standardizedFileURL, entry.name, true)
    }

    /// Kiểm tra đường dẫn tương đối an toàn (hỗ trợ cả file thường lẫn symlink hỏng không còn đích)
    private func resolveSafeDocumentsURL(relativePath: String, in root: URL, allowBrokenSymlink: Bool = false) -> URL? {
        let cleaned = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleaned.isEmpty, !cleaned.contains("..") else { return nil }
        let baseStd = root.standardizedFileURL
        let candidate = baseStd.appendingPathComponent(cleaned).standardizedFileURL
        guard candidate.path.hasPrefix(baseStd.path + "/") || candidate.path == baseStd.path else { return nil }
        let fm = FileManager.default
        if fm.fileExists(atPath: candidate.path) {
            return candidate
        }
        if allowBrokenSymlink, (try? fm.attributesOfItem(atPath: candidate.path)) != nil {
            return candidate
        }
        return nil
    }

    /// Xóa tệp chuẩn qua NSFileCoordinator (.forDeleting) để đồng bộ ngay với iOS Files (FileProvider) và tránh tạo mục "bóng ma" trong Gần đây
    private func coordinatedRemoveItem(at url: URL) -> Bool {
        let fm = FileManager.default
        var coordError: NSError?
        var removed = false
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(writingItemAt: url, options: .forDeleting, error: &coordError) { targetURL in
            if (try? fm.removeItem(at: targetURL)) != nil {
                removed = true
            }
        }
        if !removed {
            // Fallback xóa trực tiếp (ví dụ symlink hỏng mà coordinator bỏ qua)
            if (try? fm.removeItem(at: url)) != nil {
                removed = true
            }
        }
        return removed
    }

    /// Dọn chỉ mục Spotlight/Recents của app và các file/thư mục rác cũ còn sót trong Documents/ (tuyệt đối không chạm vào .vault_data)
    static func clearAppRecentsAndLegacyDocuments() -> Int {
        CSSearchableIndex.default().deleteAllSearchableItems(completionHandler: nil)
        let fm = FileManager.default
        guard let docsURL = fm.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return 0
        }
        var cleaned = 0
        if let contents = try? fm.contentsOfDirectory(at: docsURL, includingPropertiesForKeys: nil, options: []) {
            for item in contents {
                // Chỉ dọn các tệp rác/thư mục sót trong Documents cũ (vì toàn bộ dữ liệu mật đã nằm ở Library/Application Support/.vault_data)
                if item.lastPathComponent == "data" {
                    // Chỉ xóa nếu thư mục data cũ đã trống hoàn toàn
                    let sub = (try? fm.contentsOfDirectory(atPath: item.path)) ?? []
                    if sub.isEmpty, (try? fm.removeItem(at: item)) != nil {
                        cleaned += 1
                    }
                    continue
                }
                if (try? fm.removeItem(at: item)) != nil {
                    cleaned += 1
                }
            }
        }
        return cleaned
    }

    private func classifyFileCategory(ext: String, inTrash: Bool) -> String {
        if inTrash { return "trash" }
        let lower = ext.lowercased()
        let docExts: Set<String> = ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "rtf", "csv"]
        let textExts: Set<String> = ["txt", "md", "json", "xml", "html", "htm", "css", "js", "swift", "py", "log", "ini", "yaml", "yml"]
        if imageExtensions.contains(lower) { return "picture" }
        if videoExtensions.contains(lower) { return "video" }
        if docExts.contains(lower) { return "doc" }
        if textExts.contains(lower) { return "text" }
        if lower == "ipa" { return "ipa" }
        return "other"
    }

    private struct ScannedIOSFile {
        let folderId: String
        let folderName: String
        let relPath: String
        let fullPath: String
        let name: String
        let ext: String
        let category: String
        let size: Int64
        let date: Date
        let inTrash: Bool
        let isBroken: Bool
    }

    private func scanDirectoryForIOSFiles(root: URL, folderId: String, folderName: String) -> [ScannedIOSFile] {
        let fm = FileManager.default
        var collected: [ScannedIOSFile] = []

        // Không dùng .skipsHiddenFiles để có thể phát hiện thư mục .Trash / .Trashes và tệp placeholder .icloud
        let keys: [URLResourceKey] = [
            .isRegularFileKey,
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .fileSizeKey,
            .contentModificationDateKey,
            .creationDateKey
        ]

        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants]
        ) else {
            return collected
        }

        for case let fileURL as URL in enumerator {
            let stdPath = fileURL.standardizedFileURL.path
            let name = fileURL.lastPathComponent
            let pathComponents = fileURL.pathComponents
            let inTrash = pathComponents.contains(where: { $0 == ".Trash" || $0 == ".Trashes" || $0.lowercased() == "recently deleted" })

            // Bỏ qua các file hệ thống ẩn không liên quan (trừ .Trash/.Trashes và .icloud)
            if name.hasPrefix(".") && !inTrash && !name.lowercased().hasSuffix(".icloud") {
                if name != ".Trash" && name != ".Trashes" {
                    let isDir = (try? fileURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                    if isDir { enumerator.skipDescendants() }
                    continue
                }
            }

            let vals = try? fileURL.resourceValues(forKeys: Set(keys))
            if vals?.isDirectory == true {
                continue
            }

            let isSymlink = vals?.isSymbolicLink == true
            let existsTarget = fm.fileExists(atPath: stdPath)
            let isIcloudStub = name.lowercased().hasSuffix(".icloud")
            let size = Int64(vals?.fileSize ?? 0)
            let isBroken = (isSymlink && !existsTarget) || isIcloudStub || (size == 0 && !existsTarget)

            guard vals?.isRegularFile == true || isSymlink || isBroken else { continue }

            let rel = stdPath.hasPrefix(root.path)
                ? String(stdPath.dropFirst(root.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                : name
            let ext = fileURL.pathExtension.lowercased()
            let category = classifyFileCategory(ext: ext, inTrash: inTrash)
            let date = vals?.contentModificationDate ?? vals?.creationDate ?? Date.distantPast

            collected.append(
                ScannedIOSFile(
                    folderId: folderId,
                    folderName: folderName,
                    relPath: rel,
                    fullPath: stdPath,
                    name: name,
                    ext: ext,
                    category: category,
                    size: size,
                    date: date,
                    inTrash: inTrash,
                    isBroken: isBroken
                )
            )
        }
        return collected
    }

    private func handleScanIOSFiles(folderId: String, connection: NWConnection) {
        let customEntries = Self.loadCustomIOSFilesFolders()
        var foldersJSON: [[String: Any]] = []
        var allScanned: [ScannedIOSFile] = []

        // 1. Quét tất cả thư mục ứng dụng Tệp (Files) iOS đã được gắn quyền
        for entry in customEntries {
            guard let url = Self.resolveBookmarkEntry(entry) else { continue }
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            let stdRoot = url.standardizedFileURL
            foldersJSON.append([
                "id": entry.id,
                "name": entry.name,
                "path": stdRoot.path,
                "isCustom": true
            ])
            if folderId == "all" || folderId == entry.id {
                allScanned.append(contentsOf: scanDirectoryForIOSFiles(root: stdRoot, folderId: entry.id, folderName: entry.name))
            }
        }

        // 2. Luôn bổ sung nguồn data/ipa (TrollStore) như một mục chọn riêng
        let ipaRoot = defaultIPADirectoryURL.standardizedFileURL
        foldersJSON.append([
            "id": Self.defaultIPAFolderID,
            "name": "data/ipa (TrollStore)",
            "path": ipaRoot.path,
            "isCustom": false
        ])
        if folderId == Self.defaultIPAFolderID || (folderId == "all" && customEntries.isEmpty) || folderId == "all" {
            allScanned.append(contentsOf: scanDirectoryForIOSFiles(root: ipaRoot, folderId: Self.defaultIPAFolderID, folderName: "data/ipa (TrollStore)"))
        }

        allScanned.sort { $0.date > $1.date }

        let iso = ISO8601DateFormatter()
        let jsonList: [[String: Any]] = allScanned.map { item in
            [
                "id": "\(item.folderId)::\(item.relPath)",
                "folderId": item.folderId,
                "folderName": item.folderName,
                "path": item.relPath,
                "fullPath": item.fullPath,
                "name": item.name,
                "ext": item.ext.isEmpty ? "FILE" : item.ext.uppercased(),
                "category": item.category,
                "size": item.size,
                "date": iso.string(from: item.date),
                "inTrash": item.inTrash,
                "isBroken": item.isBroken
            ]
        }

        let activeLabel: String
        if folderId == "all" {
            activeLabel = customEntries.isEmpty
                ? "Chưa gắn thư mục Tệp iOS (đang hiện data/ipa)"
                : "Tất cả (\(customEntries.count) thư mục Tệp iOS + data/ipa)"
        } else if folderId == Self.defaultIPAFolderID {
            activeLabel = "data/ipa (TrollStore)"
        } else {
            activeLabel = customEntries.first(where: { $0.id == folderId })?.name ?? "Thư mục Tệp iOS"
        }

        let payload: [String: Any] = [
            "folder": activeLabel,
            "hasCustomFolders": !customEntries.isEmpty,
            "folders": foldersJSON,
            "files": jsonList
        ]
        let body = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{\"files\":[]}".utf8)
        sendResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: body)
    }

    private func handleServeIOSFileThumb(folderId: String, relativePath: String, connection: NWConnection) {
        let jpegData: Data? = withIOSFilesRoot(folderId: folderId) { root, _, _ in
            guard let fileURL = resolveSafeDocumentsURL(relativePath: relativePath, in: root) else {
                return nil
            }
            let ext = fileURL.pathExtension.lowercased()
            if imageExtensions.contains(ext) {
                if let source = CGImageSourceCreateWithURL(fileURL as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) {
                    let options: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 280
                    ]
                    if let cgImg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                        return UIImage(cgImage: cgImg).jpegData(compressionQuality: 0.72)
                    }
                }
            } else if videoExtensions.contains(ext) {
                let asset = AVURLAsset(url: fileURL)
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 280, height: 280)
                let time = CMTime(seconds: 0.1, preferredTimescale: 600)
                if let cgImg = try? generator.copyCGImage(at: time, actualTime: nil) {
                    return UIImage(cgImage: cgImg).jpegData(compressionQuality: 0.72)
                }
            }
            return nil
        } ?? nil

        if let jpegData {
            sendResponse(
                connection: connection,
                status: "200 OK",
                contentType: "image/jpeg",
                extraHeaders: "Cache-Control: public, max-age=3600\r\n",
                body: jpegData
            )
        } else {
            sendResponse(connection: connection, status: "404 Not Found", contentType: "text/plain", body: Data("No Thumb".utf8))
        }
    }

    private func handleServeIOSFile(folderId: String, relativePath: String, asAttachment: Bool, connection: NWConnection) {
        let result: (data: Data, mime: String, filename: String)? = withIOSFilesRoot(folderId: folderId) { root, _, _ in
            guard let fileURL = resolveSafeDocumentsURL(relativePath: relativePath, in: root),
                  let data = try? Data(contentsOf: fileURL) else {
                return nil
            }
            let ext = fileURL.pathExtension.lowercased()
            let mime: String
            switch ext {
            case "jpg", "jpeg": mime = "image/jpeg"
            case "png": mime = "image/png"
            case "gif": mime = "image/gif"
            case "webp": mime = "image/webp"
            case "mp4", "m4v": mime = "video/mp4"
            case "mov": mime = "video/quicktime"
            case "pdf": mime = "application/pdf"
            case "txt", "md", "log", "json": mime = "text/plain; charset=utf-8"
            default: mime = "application/octet-stream"
            }
            return (data, mime, fileURL.lastPathComponent)
        } ?? nil

        guard let result else {
            sendResponse(connection: connection, status: "404 Not Found", contentType: "text/plain", body: Data("Not Found".utf8))
            return
        }
        let disp = asAttachment ? "attachment; filename=\"\(result.filename)\"" : "inline"
        var headerStr = "HTTP/1.1 200 OK\r\n"
        headerStr += "Content-Type: \(result.mime)\r\n"
        headerStr += "Content-Disposition: \(disp)\r\n"
        headerStr += "Content-Length: \(result.data.count)\r\n"
        headerStr += "Connection: close\r\n\r\n"
        var packet = Data(headerStr.utf8)
        packet.append(result.data)
        connection.send(content: packet, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    /// Tách danh sách item (folderId, relPath) từ payload JSON (hỗ trợ cả `items: [{folderId, path}]` lẫn `paths: [...]` cũ)
    private func parseIOSFileTargets(from bodyData: Data) -> [(folderId: String, path: String)] {
        guard let obj = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any] else {
            return []
        }
        var results: [(folderId: String, path: String)] = []
        if let items = obj["items"] as? [[String: Any]] {
            for item in items {
                let fid = (item["folderId"] as? String) ?? Self.defaultIPAFolderID
                if let p = item["path"] as? String, !p.isEmpty {
                    results.append((folderId: fid, path: p))
                }
            }
        } else if let paths = obj["paths"] as? [String] {
            for raw in paths {
                if let sepRange = raw.range(of: "::") {
                    let fid = String(raw[..<sepRange.lowerBound])
                    let rel = String(raw[sepRange.upperBound...])
                    results.append((folderId: fid, path: rel))
                } else {
                    results.append((folderId: Self.defaultIPAFolderID, path: raw))
                }
            }
        }
        return results
    }

    private func handleDeleteIOSFiles(bodyData: Data, connection: NWConnection) {
        let targets = parseIOSFileTargets(from: bodyData)
        let grouped = Dictionary(grouping: targets, by: { $0.folderId })

        var deleted = 0
        var failed = 0

        for (fid, groupItems) in grouped {
            let countPair: (Int, Int) = withIOSFilesRoot(folderId: fid) { root, _, _ in
                var okCount = 0
                var failCount = 0
                for item in groupItems {
                    if let fileURL = resolveSafeDocumentsURL(relativePath: item.path, in: root, allowBrokenSymlink: true) {
                        if coordinatedRemoveItem(at: fileURL) {
                            okCount += 1
                        } else {
                            failCount += 1
                        }
                    } else {
                        failCount += 1
                    }
                }
                return (okCount, failCount)
            } ?? (0, groupItems.count)
            deleted += countPair.0
            failed += countPair.1
        }

        Task { @MainActor in
            DataManager.shared.reloadData()
            self.receivedLog.insert("🗑 Đã xóa vĩnh viễn \(deleted) tệp trong Quản lý File iOS", at: 0)
        }
        let json = (try? JSONSerialization.data(withJSONObject: ["ok": true, "deleted": deleted, "failed": failed])) ?? Data("{\"ok\":true}".utf8)
        sendResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: json)
    }

    /// Dọn sạch toàn bộ tệp nằm trong thư mục `.Trash` / `.Trashes` của các thư mục iOS Files đã gắn quyền
    private func handleClearIOSTrash(bodyData: Data, connection: NWConnection) {
        let obj = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any]
        let requestedFolderId = (obj?["folderId"] as? String) ?? "all"
        let customEntries = Self.loadCustomIOSFilesFolders()
        var deletedCount = 0

        for entry in customEntries {
            if requestedFolderId != "all" && requestedFolderId != entry.id { continue }
            guard let url = Self.resolveBookmarkEntry(entry) else { continue }
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            let stdRoot = url.standardizedFileURL
            let scanned = scanDirectoryForIOSFiles(root: stdRoot, folderId: entry.id, folderName: entry.name)
            for item in scanned where item.inTrash {
                if let fileURL = resolveSafeDocumentsURL(relativePath: item.relPath, in: stdRoot, allowBrokenSymlink: true) {
                    if coordinatedRemoveItem(at: fileURL) {
                        deletedCount += 1
                    }
                }
            }
        }

        Task { @MainActor in
            self.receivedLog.insert("🗑 Đã dọn \(deletedCount) tệp trong Thùng rác (.Trash) của thư mục Tệp iOS", at: 0)
        }
        let payload: [String: Any] = [
            "ok": true,
            "deleted": deletedCount,
            "message": deletedCount > 0
                ? "Đã xóa vĩnh viễn \(deletedCount) tệp trong thùng rác (.Trash) của các thư mục đã gắn."
                : "Không tìm thấy tệp nào trong .Trash của các thư mục đã gắn. (Lưu ý: Mục 'Đã xóa gần đây' cấp hệ thống của ứng dụng Tệp iOS cần mở app Tệp để bấm 'Xóa tất cả' do giới hạn bảo mật iOS.)"
        ]
        let json = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{\"ok\":true}".utf8)
        sendResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: json)
    }

    /// Xóa chỉ mục Gần đây (Spotlight/Recents), dọn tệp sót trong Documents cũ và xóa các symlink hỏng / file không tồn tại đích trong thư mục đã gắn
    private func handleClearIOSRecentsAndBroken(bodyData: Data, connection: NWConnection) {
        let appCleaned = Self.clearAppRecentsAndLegacyDocuments()
        let customEntries = Self.loadCustomIOSFilesFolders()
        var brokenDeleted = 0

        for entry in customEntries {
            guard let url = Self.resolveBookmarkEntry(entry) else { continue }
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            let stdRoot = url.standardizedFileURL
            let scanned = scanDirectoryForIOSFiles(root: stdRoot, folderId: entry.id, folderName: entry.name)
            for item in scanned where item.isBroken {
                if let fileURL = resolveSafeDocumentsURL(relativePath: item.relPath, in: stdRoot, allowBrokenSymlink: true) {
                    if coordinatedRemoveItem(at: fileURL) {
                        brokenDeleted += 1
                    }
                }
            }
        }

        let total = appCleaned + brokenDeleted
        Task { @MainActor in
            self.receivedLog.insert("🧹 Đã dọn chỉ mục Gần đây & \(total) tệp lỗi/sót", at: 0)
        }
        let payload: [String: Any] = [
            "ok": true,
            "deleted": total,
            "brokenDeleted": brokenDeleted,
            "appCleaned": appCleaned,
            "message": "Đã làm sạch chỉ mục Gần đây (CoreSpotlight), dọn \(appCleaned) tệp sót cũ và xóa \(brokenDeleted) tệp lỗi/không tồn tại trong các thư mục đã gắn."
        ]
        let json = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{\"ok\":true}".utf8)
        sendResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: json)
    }

    private func handleSaveIOSFilesToPhotos(bodyData: Data, connection: NWConnection) {
        let targets = parseIOSFileTargets(from: bodyData)
        let grouped = Dictionary(grouping: targets, by: { $0.folderId })
        let fm = FileManager.default

        // Sao chép tạm sang temp directory trước khi đóng security-scoped access để PHPhotoLibrary đọc chắc chắn 100%
        var tempEntries: [(url: URL, isVideo: Bool)] = []
        for (fid, groupItems) in grouped {
            let copied: [(url: URL, isVideo: Bool)] = withIOSFilesRoot(folderId: fid) { root, _, _ in
                var list: [(url: URL, isVideo: Bool)] = []
                for item in groupItems {
                    guard let fileURL = resolveSafeDocumentsURL(relativePath: item.path, in: root) else { continue }
                    let ext = fileURL.pathExtension.lowercased()
                    let isVid: Bool
                    if imageExtensions.contains(ext) {
                        isVid = false
                    } else if videoExtensions.contains(ext) {
                        isVid = true
                    } else {
                        continue
                    }
                    let tmpURL = fm.temporaryDirectory.appendingPathComponent("ios_to_photos_\(UUID().uuidString).\(ext)")
                    try? fm.removeItem(at: tmpURL)
                    if (try? fm.copyItem(at: fileURL, to: tmpURL)) != nil {
                        list.append((url: tmpURL, isVideo: isVid))
                    }
                }
                return list
            } ?? []
            tempEntries.append(contentsOf: copied)
        }

        guard !tempEntries.isEmpty else {
            let json = (try? JSONSerialization.data(withJSONObject: ["ok": false, "saved": 0, "message": "Không có file ảnh/video hợp lệ nào được chọn."])) ?? Data("{\"ok\":false}".utf8)
            sendResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: json)
            return
        }

        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                for e in tempEntries { try? fm.removeItem(at: e.url) }
                let json = (try? JSONSerialization.data(withJSONObject: ["ok": false, "saved": 0, "message": "Chưa được cấp quyền lưu vào Bộ sưu tập iOS."])) ?? Data("{\"ok\":false}".utf8)
                self.sendResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: json)
                return
            }

            PHPhotoLibrary.shared().performChanges({
                for entry in tempEntries {
                    if entry.isVideo {
                        PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: entry.url)
                    } else {
                        PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: entry.url)
                    }
                }
            }) { success, error in
                for e in tempEntries { try? fm.removeItem(at: e.url) }
                let savedCount = success ? tempEntries.count : 0
                if success {
                    Task { @MainActor in
                        self.receivedLog.insert("✓ Đã chuyển \(savedCount) ảnh/video từ Files vào Bộ sưu tập iOS", at: 0)
                    }
                }
                let payload: [String: Any] = [
                    "ok": success,
                    "saved": savedCount,
                    "message": success ? "Đã chuyển \(savedCount) ảnh/video vào Bộ sưu tập iOS." : (error?.localizedDescription ?? "Không thể lưu vào Bộ sưu tập.")
                ]
                let json = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{\"ok\":false}".utf8)
                self.sendResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: json)
            }
        }
    }

    private func sanitizeFilename(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        return name.components(separatedBy: invalid).joined(separator: "_").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func uniqueFileURL(in dir: URL, preferred: String, fm: FileManager) -> URL {
        var candidate = dir.appendingPathComponent(preferred)
        if !fm.fileExists(atPath: candidate.path) { return candidate }
        let base = (preferred as NSString).deletingPathExtension
        let ext = (preferred as NSString).pathExtension
        var count = 1
        while fm.fileExists(atPath: candidate.path) {
            let next = ext.isEmpty ? "\(base)_\(count)" : "\(base)_\(count).\(ext)"
            candidate = dir.appendingPathComponent(next)
            count += 1
        }
        return candidate
    }

    // MARK: - Lấy địa chỉ IP Wi-Fi (en0)

    static func getWiFiIPAddress() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let interface = ptr.pointee
            let addrFamily = interface.ifa_addr.pointee.sa_family
            if addrFamily == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name == "en0" || name == "en1" {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(
                        interface.ifa_addr,
                        socklen_t(interface.ifa_addr.pointee.sa_len),
                        &hostname,
                        socklen_t(hostname.count),
                        nil,
                        socklen_t(0),
                        NI_NUMERICHOST
                    )
                    address = String(cString: hostname)
                    if name == "en0" { break }
                }
            }
        }
        return address
    }

    // MARK: - Giao diện Web AirDroid-style đầy đủ Thumbnail, Chọn nhiều, Tải về, Xóa

    private static func webInterfaceHTML() -> String {
        """
        <!DOCTYPE html>
        <html lang="vi">
        <head>
          <meta charset="UTF-8" />
          <meta name="viewport" content="width=device-width, initial-scale=1.0" />
          <title>Wi-Fi Transfer - Quản lý Album</title>
          <style>
            * { box-sizing: border-box; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; }
            body { margin: 0; background: #0f172a; color: #f8fafc; min-height: 100vh; padding: 20px; }
            .container { max-width: 1080px; margin: 0 auto; }
            .card { background: #1e293b; border-radius: 16px; padding: 20px; box-shadow: 0 14px 35px rgba(0,0,0,0.35); margin-bottom: 18px; }
            h1 { margin: 0 0 4px; font-size: 22px; }
            p.sub { margin: 0 0 16px; color: #94a3b8; font-size: 13px; }
            label { display: block; font-size: 13px; color: #cbd5e1; margin-bottom: 6px; font-weight: 600; }
            .row { display: flex; gap: 8px; margin-bottom: 14px; flex-wrap: wrap; }
            select, input[type=text] { flex: 1; min-width: 200px; padding: 10px 12px; border-radius: 10px; border: 1px solid #334155; background: #0f172a; color: #fff; font-size: 14px; }
            button { padding: 9px 14px; border: none; border-radius: 10px; background: #3b82f6; color: #fff; font-weight: 600; cursor: pointer; font-size: 13px; transition: 0.15s; }
            button:hover { opacity: 0.9; }
            button:disabled { opacity: 0.45; cursor: not-allowed; }
            button.secondary { background: #334155; }
            button.danger { background: #ef4444; }
            button.success { background: #10b981; }
            .dropzone { border: 2px dashed #475569; border-radius: 14px; padding: 28px 16px; text-align: center; cursor: pointer; background: #0f172a; transition: 0.2s; }
            .dropzone.drag { border-color: #3b82f6; background: #172554; }
            .progress-wrap { margin-top: 14px; display: none; }
            progress { width: 100%; height: 10px; border-radius: 8px; }
            .status { margin-top: 6px; font-size: 13px; color: #38bdf8; }
            .toolbar { display: flex; align-items: center; justify-content: space-between; flex-wrap: wrap; gap: 10px; margin-bottom: 14px; }
            .toolbar-actions { display: flex; gap: 8px; flex-wrap: wrap; }
            .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(155px, 1fr)); gap: 12px; }
            .item-card { position: relative; background: #0f172a; border-radius: 12px; overflow: hidden; border: 2px solid transparent; transition: 0.15s; }
            .item-card.selected { border-color: #3b82f6; }
            .thumb-wrap { position: relative; width: 100%; aspect-ratio: 1 / 1; background: #020617; cursor: pointer; overflow: hidden; }
            .thumb-wrap img { width: 100%; height: 100%; object-fit: cover; display: block; }
            .check-box { position: absolute; top: 8px; left: 8px; width: 22px; height: 22px; accent-color: #3b82f6; cursor: pointer; z-index: 2; }
            .video-badge { position: absolute; bottom: 8px; right: 8px; background: rgba(0,0,0,0.72); color: #fff; font-size: 11px; font-weight: 700; padding: 2px 7px; border-radius: 999px; }
            .item-meta { padding: 8px 10px; }
            .item-name { font-size: 12px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; color: #e2e8f0; }
            .item-sub { font-size: 11px; color: #94a3b8; margin-top: 2px; }
            .item-btns { display: flex; gap: 6px; margin-top: 8px; }
            .item-btns button { flex: 1; padding: 5px 6px; font-size: 11px; border-radius: 7px; }
            .empty { text-align: center; padding: 40px 16px; color: #64748b; font-size: 14px; }
            .modal { display: none; position: fixed; inset: 0; background: rgba(0,0,0,0.92); z-index: 99; align-items: center; justify-content: center; flex-direction: column; padding: 20px; }
            .modal.open { display: flex; }
            .modal-content { max-width: 92vw; max-height: 82vh; border-radius: 10px; }
            .modal-close { position: fixed; top: 16px; right: 20px; font-size: 15px; padding: 8px 14px; }
          </style>
        </head>
        <body>
          <div class="container">
            <div class="card">
              <h1>Wi-Fi Transfer & Quản lý Album</h1>
              <p class="sub">Chọn Album để xem ảnh/video bên dưới hoặc kéo thả tệp từ máy tính để tải lên.</p>

              <div class="row">
                <div style="flex:1;min-width:220px;">
                  <label for="albumSelect">Album đang xem / nhận tệp:</label>
                  <select id="albumSelect" onchange="onAlbumChanged()"></select>
                </div>
                <div style="flex:1;min-width:220px;">
                  <label>Tạo Album mới:</label>
                  <div style="display:flex;gap:8px;">
                    <input id="newAlbumName" type="text" placeholder="Nhập tên album mới..." />
                    <button onclick="createAlbum()">Tạo</button>
                  </div>
                </div>
              </div>

              <div class="dropzone" id="dropzone" onclick="document.getElementById('fileInput').click()">
                <strong>Kéo thả ảnh / video vào đây để tải lên Album đang chọn</strong><br />
                <span style="color:#94a3b8;font-size:13px;">hoặc bấm để chọn nhiều tệp từ máy tính</span>
                <input id="fileInput" type="file" multiple accept="image/*,video/*" style="display:none" />
              </div>

              <div class="progress-wrap" id="progressWrap">
                <progress id="progressBar" value="0" max="100"></progress>
                <div class="status" id="statusText">Đang chuẩn bị...</div>
              </div>
            </div>

            <div class="card">
              <div class="toolbar">
                <div>
                  <strong id="albumTitle">Danh sách trong Album</strong>
                  <span id="itemCount" style="color:#94a3b8;font-size:13px;margin-left:8px;">(0 mục)</span>
                </div>
                <div class="toolbar-actions">
                  <button class="secondary" onclick="loadItems()">Làm mới</button>
                  <button class="secondary" onclick="selectAll()">Chọn tất cả</button>
                  <button class="secondary" onclick="deselectAll()">Bỏ chọn</button>
                  <select id="moveTargetSelect" style="min-width:150px;flex:0;padding:8px 10px;"></select>
                  <button id="btnMoveSel" onclick="moveSelected()" disabled>Di chuyển (0)</button>
                  <button class="success" id="btnDownloadSel" onclick="downloadSelected()" disabled>Tải đã chọn (0)</button>
                  <button class="danger" id="btnDeleteSel" onclick="deleteSelected()" disabled>Xóa đã chọn (0)</button>
                </div>
              </div>

              <div id="gridContainer" class="grid"></div>
              <div id="emptyBox" class="empty" style="display:none;">Chưa có ảnh hoặc video nào trong mục này.</div>
            </div>

            <div class="card">
              <h2 style="margin:0 0 6px;font-size:18px;">Upload file .IPA (Tùy chọn cài qua TrollStore)</h2>
              <p class="sub">Gửi tệp <code>.ipa</code> từ máy tính vào thư mục <code>data/ipa</code> trên iPhone để bấm cài trực tiếp bằng TrollStore.</p>
              <div class="row">
                <input id="ipaInput" type="file" accept=".ipa" />
                <button onclick="uploadIPA()">Tải lên .IPA</button>
              </div>
              <div id="ipaStatus" style="font-size:13px;color:#38bdf8;"></div>
            </div>

            <div class="card">
              <div class="toolbar">
                <div>
                  <h2 style="margin:0 0 4px;font-size:18px;">Quản lý File (Các thư mục ứng dụng Tệp trên iOS)</h2>
                  <p class="sub" style="margin:0;">Quét các thư mục Tệp (Files) iOS đã gắn quyền, xem đường dẫn thực tế, lọc định dạng, dọn Thùng rác (.Trash), dọn mục lỗi/Gần đây, xóa nhiều tệp hoặc chuyển ảnh/video vào Bộ sưu tập iOS.</p>
                </div>
                <div class="toolbar-actions">
                  <button onclick="scanIOSFiles()">🔍 Quét File iOS</button>
                  <button class="danger" onclick="clearIOSTrash()">🗑 Dọn Thùng rác (.Trash)</button>
                  <button class="secondary" onclick="clearIOSRecents()">🧹 Dọn Gần đây & File lỗi</button>
                </div>
              </div>

              <div id="iosFolderHint" style="display:none;background:#172554;border:1px solid #3b82f6;border-radius:10px;padding:10px 12px;margin-bottom:12px;font-size:13px;color:#bfdbfe;">
                💡 <strong>Chưa gắn thư mục từ ứng dụng Tệp (Files) iOS:</strong> Trên iPhone, trong màn hình <em>Chuyển qua Wi-Fi</em> → bấm <strong>"Thêm thư mục từ ứng dụng Tệp (Files)..."</strong> để cấp quyền cho thư mục <em>Trên iPhone của tôi</em>, <em>Tải về (Downloads)</em> hoặc <em>iCloud Drive</em>, sau đó bấm <strong>Quét File iOS</strong> lại.
              </div>

              <div class="row" style="margin-bottom:12px;">
                <select id="iosFolderSelect" onchange="scanIOSFiles()" style="max-width:340px;">
                  <option value="all">📂 Tất cả thư mục Tệp iOS đã gắn</option>
                </select>
                <input id="iosSearchInput" type="text" placeholder="Tìm theo tên tệp hoặc đường dẫn trên iOS..." oninput="renderIOSFiles()" />
              </div>

              <div class="row" id="iosFilterBar" style="margin-bottom:12px;">
                <button class="secondary" id="flt_all" onclick="setIOSFilter('all')">All File (0)</button>
                <button class="secondary" id="flt_picture" onclick="setIOSFilter('picture')">Picture (0)</button>
                <button class="secondary" id="flt_video" onclick="setIOSFilter('video')">Video (0)</button>
                <button class="secondary" id="flt_doc" onclick="setIOSFilter('doc')">Doc File (0)</button>
                <button class="secondary" id="flt_text" onclick="setIOSFilter('text')">Text File (0)</button>
                <button class="secondary" id="flt_ipa" onclick="setIOSFilter('ipa')">IPA File (0)</button>
                <button class="secondary" id="flt_other" onclick="setIOSFilter('other')">Khác (0)</button>
                <button class="secondary" id="flt_trash" onclick="setIOSFilter('trash')">🗑 Đã xóa (.Trash) (0)</button>
                <button class="secondary" id="flt_broken" onclick="setIOSFilter('broken')">⚠️ Lỗi / Không tồn tại (0)</button>
              </div>

              <div class="toolbar" style="margin-bottom:12px;">
                <div id="iosFileStatus" style="font-size:13px;color:#38bdf8;">Nhấn "Quét File iOS" để tải danh sách tệp.</div>
                <div class="toolbar-actions">
                  <button class="secondary" onclick="selectAllIOSFiles()">Chọn tất cả</button>
                  <button class="secondary" onclick="deselectAllIOSFiles()">Bỏ chọn</button>
                  <button class="success" id="btnIOSToPhotos" onclick="saveSelectedIOSFilesToPhotos()" disabled>Chuyển vào Bộ sưu tập (0)</button>
                  <button class="danger" id="btnIOSDelete" onclick="deleteSelectedIOSFiles()" disabled>Xóa đã chọn (0)</button>
                </div>
              </div>

              <div id="iosFilesGrid" class="grid"></div>
              <div id="iosFilesEmpty" class="empty" style="display:none;">Không có tệp nào trong bộ lọc này.</div>
            </div>
          </div>

          <div id="previewModal" class="modal" onclick="closePreview(event)">
            <button class="secondary modal-close" onclick="forceClosePreview()">Đóng ✕</button>
            <div id="modalBody"></div>
          </div>

          <script>
            let currentItems = [];
            let selectedPaths = new Set();

            function formatSize(bytes) {
              if (!bytes) return '0 B';
              const k = 1024;
              const sizes = ['B', 'KB', 'MB', 'GB'];
              const i = Math.floor(Math.log(bytes) / Math.log(k));
              return (bytes / Math.pow(k, i)).toFixed(i > 1 ? 1 : 0) + ' ' + sizes[i];
            }

            async function loadAlbums(selectName) {
              const res = await fetch('/albums');
              const data = await res.json();
              const sel = document.getElementById('albumSelect');
              const prevVal = selectName !== undefined ? selectName : sel.value;
              sel.innerHTML = '';

              const optUncat = document.createElement('option');
              optUncat.value = '';
              optUncat.textContent = 'Chưa phân loại (Thư mục gốc data)';
              sel.appendChild(optUncat);

              const optAll = document.createElement('option');
              optAll.value = '__all__';
              optAll.textContent = 'Tất cả ảnh & video trong data';
              sel.appendChild(optAll);

              const optPhotos = document.createElement('option');
              optPhotos.value = '__photos__';
              optPhotos.textContent = '📱 Bộ sưu tập iPhone (Photos)';
              sel.appendChild(optPhotos);

              (data.albums || []).forEach(name => {
                const opt = document.createElement('option');
                opt.value = name;
                opt.textContent = name;
                sel.appendChild(opt);
              });

              if (prevVal !== undefined) sel.value = prevVal;

              const moveSel = document.getElementById('moveTargetSelect');
              if (moveSel) {
                const prevMove = moveSel.value;
                moveSel.innerHTML = '<option value="">→ Chưa phân loại</option>';
                (data.albums || []).forEach(name => {
                  const opt = document.createElement('option');
                  opt.value = name;
                  opt.textContent = '→ ' + name;
                  moveSel.appendChild(opt);
                });
                if (prevMove) moveSel.value = prevMove;
              }

              await loadItems();
            }

            async function onAlbumChanged() {
              selectedPaths.clear();
              await loadItems();
            }

            async function loadItems() {
              const album = document.getElementById('albumSelect').value;
              const res = await fetch('/items?album=' + encodeURIComponent(album));
              const data = await res.json();
              currentItems = data.items || [];
              selectedPaths = new Set([...selectedPaths].filter(p => currentItems.some(it => it.path === p)));
              renderGrid();
            }

            function renderGrid() {
              const grid = document.getElementById('gridContainer');
              const empty = document.getElementById('emptyBox');
              const countEl = document.getElementById('itemCount');
              countEl.textContent = `(${currentItems.length} mục)`;

              grid.innerHTML = '';
              if (currentItems.length === 0) {
                empty.style.display = 'block';
                updateSelectionButtons();
                return;
              }
              empty.style.display = 'none';

              currentItems.forEach(item => {
                const isSelected = selectedPaths.has(item.path);
                const card = document.createElement('div');
                card.className = 'item-card' + (isSelected ? ' selected' : '');

                const thumbUrl = '/thumb?path=' + encodeURIComponent(item.path);
                const safePathAttr = encodeURIComponent(item.path);

                card.innerHTML = `
                  <div class="thumb-wrap" onclick="openPreview('${safePathAttr}', '${item.type}')">
                    <input type="checkbox" class="check-box" ${isSelected ? 'checked' : ''} onclick="event.stopPropagation(); toggleSelect('${safePathAttr}')" />
                    <img src="${thumbUrl}" loading="lazy" alt="" />
                    ${item.type === 'video' ? '<span class="video-badge">VIDEO</span>' : ''}
                  </div>
                  <div class="item-meta">
                    <div class="item-name" title="${item.name}">${item.name}</div>
                    <div class="item-sub">${formatSize(item.size)}</div>
                    <div class="item-btns">
                      <button class="secondary" onclick="downloadOne('${safePathAttr}')">Tải về</button>
                      <button class="danger" onclick="deleteOne('${safePathAttr}', '${item.name.replace(/'/g, "\\'")}')">Xóa</button>
                    </div>
                  </div>
                `;
                grid.appendChild(card);
              });

              updateSelectionButtons();
            }

            function toggleSelect(encodedPath) {
              const path = decodeURIComponent(encodedPath);
              if (selectedPaths.has(path)) {
                selectedPaths.delete(path);
              } else {
                selectedPaths.add(path);
              }
              renderGrid();
            }

            function selectAll() {
              currentItems.forEach(it => selectedPaths.add(it.path));
              renderGrid();
            }

            function deselectAll() {
              selectedPaths.clear();
              renderGrid();
            }

            function updateSelectionButtons() {
              const count = selectedPaths.size;
              const btnMove = document.getElementById('btnMoveSel');
              const btnDl = document.getElementById('btnDownloadSel');
              const btnDel = document.getElementById('btnDeleteSel');
              btnMove.textContent = `Di chuyển (${count})`;
              btnDl.textContent = `Tải đã chọn (${count})`;
              btnDel.textContent = `Xóa đã chọn (${count})`;
              btnMove.disabled = count === 0;
              btnDl.disabled = count === 0;
              btnDel.disabled = count === 0;
            }

            async function moveSelected() {
              const list = [...selectedPaths];
              if (list.length === 0) return;
              const targetAlbum = document.getElementById('moveTargetSelect').value;
              await fetch('/move', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ paths: list, targetAlbum })
              });
              selectedPaths.clear();
              await loadItems();
            }

            function downloadOne(encodedPath) {
              const a = document.createElement('a');
              a.href = '/file?download=1&path=' + encodedPath;
              a.download = '';
              document.body.appendChild(a);
              a.click();
              a.remove();
            }

            async function downloadSelected() {
              const list = [...selectedPaths];
              if (list.length === 0) return;
              if (list.length === 1) {
                downloadOne(encodeURIComponent(list[0]));
                return;
              }
              const btnDl = document.getElementById('btnDownloadSel');
              const origText = btnDl.textContent;
              btnDl.disabled = true;
              btnDl.textContent = `Đang nén ${list.length} tệp...`;
              try {
                const res = await fetch('/download-zip', {
                  method: 'POST',
                  headers: { 'Content-Type': 'application/json' },
                  body: JSON.stringify({ paths: list })
                });
                if (!res.ok) throw new Error('ZIP failed');
                const blob = await res.blob();
                const blobUrl = URL.createObjectURL(blob);
                const a = document.createElement('a');
                a.href = blobUrl;
                a.download = 'DataGallery_Selected.zip';
                document.body.appendChild(a);
                a.click();
                a.remove();
                setTimeout(() => URL.revokeObjectURL(blobUrl), 5000);
              } catch (e) {
                alert('Không thể nén và tải nhiều tệp. Vui lòng thử lại.');
              } finally {
                btnDl.disabled = false;
                btnDl.textContent = origText;
              }
            }

            async function deleteOne(encodedPath, name) {
              if (!confirm(`Bạn có chắc muốn xóa "${name}" khỏi iPhone?`)) return;
              const path = decodeURIComponent(encodedPath);
              await fetch('/delete', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ paths: [path] })
              });
              selectedPaths.delete(path);
              await loadItems();
            }

            async function deleteSelected() {
              const list = [...selectedPaths];
              if (list.length === 0) return;
              if (!confirm(`Bạn có chắc muốn xóa ${list.length} tệp đã chọn khỏi iPhone?`)) return;
              await fetch('/delete', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ paths: list })
              });
              selectedPaths.clear();
              await loadItems();
            }

            function openPreview(encodedPath, type) {
              const modal = document.getElementById('previewModal');
              const body = document.getElementById('modalBody');
              const url = '/file?path=' + encodedPath;
              if (type === 'video') {
                body.innerHTML = `<video class="modal-content" src="${url}" controls autoplay></video>`;
              } else {
                body.innerHTML = `<img class="modal-content" src="${url}" />`;
              }
              modal.classList.add('open');
            }

            function closePreview(e) {
              if (e.target.id === 'previewModal') forceClosePreview();
            }

            function forceClosePreview() {
              document.getElementById('modalBody').innerHTML = '';
              document.getElementById('previewModal').classList.remove('open');
            }

            async function createAlbum() {
              const input = document.getElementById('newAlbumName');
              const name = input.value.trim();
              if (!name) return;
              await fetch('/albums', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ name })
              });
              input.value = '';
              await loadAlbums(name);
            }

            async function uploadFiles(files) {
              if (!files || !files.length) return;
              const album = document.getElementById('albumSelect').value;
              const wrap = document.getElementById('progressWrap');
              const bar = document.getElementById('progressBar');
              const status = document.getElementById('statusText');

              wrap.style.display = 'block';
              for (let i = 0; i < files.length; i++) {
                const file = files[i];
                status.textContent = `Đang gửi (${i + 1}/${files.length}): ${file.name}...`;
                bar.value = Math.round((i / files.length) * 100);
                try {
                  await fetch('/upload?album=' + encodeURIComponent(album), {
                    method: 'POST',
                    headers: { 'X-File-Name': encodeURIComponent(file.name) },
                    body: file
                  });
                } catch (e) {}
                bar.value = Math.round(((i + 1) / files.length) * 100);
              }
              status.textContent = `Hoàn tất ${files.length} tệp! Đang tải lại danh sách...`;
              await loadItems();
              status.textContent = `Đã cập nhật danh sách (${currentItems.length} mục).`;
            }

            const dz = document.getElementById('dropzone');
            dz.addEventListener('dragover', e => { e.preventDefault(); dz.classList.add('drag'); });
            dz.addEventListener('dragleave', () => dz.classList.remove('drag'));
            dz.addEventListener('drop', e => {
              e.preventDefault();
              dz.classList.remove('drag');
              uploadFiles(e.dataTransfer.files);
            });
            document.getElementById('fileInput').addEventListener('change', e => uploadFiles(e.target.files));

            async function uploadIPA() {
              const input = document.getElementById('ipaInput');
              const status = document.getElementById('ipaStatus');
              if (!input.files || !input.files.length) {
                status.textContent = 'Vui lòng chọn file .ipa trước.';
                return;
              }
              const file = input.files[0];
              status.textContent = `Đang tải lên ${file.name}...`;
              try {
                const res = await fetch('/upload-ipa', {
                  method: 'POST',
                  headers: { 'X-File-Name': encodeURIComponent(file.name) },
                  body: file
                });
                const json = await res.json();
                if (json.ok) {
                  status.textContent = `✓ Đã lưu ${json.file} vào iPhone! Trên iPhone hãy bấm "Cài bằng TrollStore".`;
                  input.value = '';
                } else {
                  status.textContent = '✗ Lỗi tải file .ipa.';
                }
              } catch (e) {
                status.textContent = '✗ Mất kết nối khi tải .ipa.';
              }
            }

            // MARK: Quản lý File iOS (Quét nhiều thư mục Tệp iOS, Đường dẫn, Lọc, .Trash, File lỗi, Xóa nhiều, Chuyển vào Bộ sưu tập iOS)
            let iosAllFiles = [];
            let iosCurrentFilter = 'all';
            let iosSelectedIds = new Set();

            function escapeHTML(str) {
              return String(str || '')
                .replace(/&/g, '&amp;')
                .replace(/</g, '&lt;')
                .replace(/>/g, '&gt;')
                .replace(/"/g, '&quot;')
                .replace(/'/g, '&#39;');
            }

            async function scanIOSFiles() {
              const st = document.getElementById('iosFileStatus');
              const folderSel = document.getElementById('iosFolderSelect');
              const chosenFolderId = folderSel ? folderSel.value : 'all';
              st.textContent = 'Đang quét các thư mục Tệp trên iOS...';
              try {
                const res = await fetch('/ios-files?folderId=' + encodeURIComponent(chosenFolderId));
                const data = await res.json();
                iosAllFiles = data.files || [];
                const folderName = data.folder || 'Thư mục Tệp iOS';

                // Cập nhật dropdown chọn thư mục
                if (folderSel && Array.isArray(data.folders)) {
                  const prev = folderSel.value || 'all';
                  folderSel.innerHTML = '<option value="all">📂 Tất cả thư mục Tệp iOS đã gắn</option>';
                  for (const fd of data.folders) {
                    const opt = document.createElement('option');
                    opt.value = fd.id;
                    opt.textContent = (fd.isCustom ? '📁 ' : '📦 ') + fd.name;
                    folderSel.appendChild(opt);
                  }
                  if ([...folderSel.options].some(o => o.value === prev)) {
                    folderSel.value = prev;
                  }
                }

                const hint = document.getElementById('iosFolderHint');
                if (hint) hint.style.display = data.hasCustomFolders ? 'none' : 'block';

                iosSelectedIds.clear();
                updateIOSFilterCounts();
                renderIOSFiles();
                st.textContent = `Nguồn: [${folderName}] — Đã quét ${iosAllFiles.length} tệp.`;
              } catch (e) {
                st.textContent = '✗ Lỗi khi quét thư mục Tệp trên iOS.';
              }
            }

            function updateIOSFilterCounts() {
              const counts = { all: iosAllFiles.length, picture: 0, video: 0, doc: 0, text: 0, ipa: 0, other: 0, trash: 0, broken: 0 };
              for (const f of iosAllFiles) {
                if (f.isBroken) counts.broken++;
                if (f.inTrash || f.category === 'trash') {
                  counts.trash++;
                } else if (counts[f.category] !== undefined) {
                  counts[f.category]++;
                } else {
                  counts.other++;
                }
              }
              const labels = {
                all: `All File (${counts.all})`,
                picture: `Picture (${counts.picture})`,
                video: `Video (${counts.video})`,
                doc: `Doc File (${counts.doc})`,
                text: `Text File (${counts.text})`,
                ipa: `IPA File (${counts.ipa})`,
                other: `Khác (${counts.other})`,
                trash: `🗑 Đã xóa (.Trash) (${counts.trash})`,
                broken: `⚠️ Lỗi / Không tồn tại (${counts.broken})`
              };
              for (const key of Object.keys(labels)) {
                const btn = document.getElementById('flt_' + key);
                if (btn) {
                  btn.textContent = labels[key];
                  btn.style.background = (iosCurrentFilter === key) ? '#3b82f6' : '#334155';
                }
              }
            }

            function setIOSFilter(cat) {
              iosCurrentFilter = cat;
              updateIOSFilterCounts();
              renderIOSFiles();
            }

            function getFilteredIOSFiles() {
              const q = (document.getElementById('iosSearchInput')?.value || '').trim().toLowerCase();
              return iosAllFiles.filter(f => {
                if (iosCurrentFilter === 'trash' && !(f.inTrash || f.category === 'trash')) return false;
                else if (iosCurrentFilter === 'broken' && !f.isBroken) return false;
                else if (iosCurrentFilter !== 'all' && iosCurrentFilter !== 'trash' && iosCurrentFilter !== 'broken') {
                  if (f.inTrash || f.category !== iosCurrentFilter) return false;
                }
                if (q) {
                  const hay = `${f.name} ${f.path} ${f.fullPath} ${f.folderName}`.toLowerCase();
                  if (!hay.includes(q)) return false;
                }
                return true;
              });
            }

            function getIOSFileById(id) {
              return iosAllFiles.find(f => f.id === id);
            }

            function updateIOSActionButtons() {
              const delBtn = document.getElementById('btnIOSDelete');
              const photoBtn = document.getElementById('btnIOSToPhotos');
              const totalSel = iosSelectedIds.size;
              let mediaCount = 0;
              for (const f of iosAllFiles) {
                if (iosSelectedIds.has(f.id) && (f.category === 'picture' || f.category === 'video') && !f.isBroken) {
                  mediaCount++;
                }
              }
              delBtn.textContent = `Xóa đã chọn (${totalSel})`;
              delBtn.disabled = totalSel === 0;
              photoBtn.textContent = `Chuyển vào Bộ sưu tập (${mediaCount})`;
              photoBtn.disabled = mediaCount === 0;
            }

            function toggleIOSSelect(id, checked) {
              if (checked) iosSelectedIds.add(id);
              else iosSelectedIds.delete(id);
              updateIOSActionButtons();
              const card = document.querySelector(`[data-ios-id="${CSS.escape(id)}"]`);
              if (card) card.classList.toggle('selected', checked);
            }

            function selectAllIOSFiles() {
              const list = getFilteredIOSFiles();
              list.forEach(f => iosSelectedIds.add(f.id));
              renderIOSFiles();
            }

            function deselectAllIOSFiles() {
              iosSelectedIds.clear();
              renderIOSFiles();
            }

            function copyIOSFilePath(fullPath) {
              if (navigator.clipboard && navigator.clipboard.writeText) {
                navigator.clipboard.writeText(fullPath).then(() => {
                  const st = document.getElementById('iosFileStatus');
                  st.textContent = `📋 Đã sao chép đường dẫn: ${fullPath}`;
                });
              } else {
                prompt('Đường dẫn tệp trên iOS:', fullPath);
              }
            }

            function renderIOSFiles() {
              const grid = document.getElementById('iosFilesGrid');
              const empty = document.getElementById('iosFilesEmpty');
              const list = getFilteredIOSFiles();
              grid.innerHTML = '';
              updateIOSActionButtons();

              if (!list.length) {
                empty.style.display = 'block';
                return;
              }
              empty.style.display = 'none';

              for (const f of list) {
                const isSel = iosSelectedIds.has(f.id);
                const isMedia = (f.category === 'picture' || f.category === 'video') && !f.isBroken;
                const card = document.createElement('div');
                card.className = 'item-card' + (isSel ? ' selected' : '');
                card.dataset.iosId = f.id;

                const encFolder = encodeURIComponent(f.folderId);
                const encPath = encodeURIComponent(f.path);
                const badges = [];
                if (f.inTrash) badges.push('<span class="video-badge" style="top:8px;bottom:auto;right:8px;background:#ef4444;">TRASH</span>');
                if (f.isBroken) badges.push('<span class="video-badge" style="bottom:8px;left:8px;right:auto;background:#f59e0b;color:#000;">LỖI/RỖNG</span>');

                const thumbHTML = isMedia
                  ? `<img loading="lazy" src="/ios-file-thumb?folderId=${encFolder}&path=${encPath}" alt="" />` +
                    (f.category === 'video' ? `<span class="video-badge">VIDEO</span>` : '') + badges.join('')
                  : `<div style="width:100%;height:100%;display:flex;flex-direction:column;align-items:center;justify-content:center;background:#1e293b;color:${f.isBroken ? '#f59e0b' : (f.inTrash ? '#f87171' : '#38bdf8')};">
                       <div style="font-size:24px;font-weight:800;letter-spacing:1px;">.${escapeHTML(f.ext)}</div>
                       <div style="font-size:11px;color:#94a3b8;margin-top:4px;">${escapeHTML(f.inTrash ? 'THÙNG RÁC' : (f.isBroken ? 'KHÔNG TỒN TẠI' : f.category.toUpperCase()))}</div>
                     </div>` + badges.join('');

                const thumbDiv = document.createElement('div');
                thumbDiv.className = 'thumb-wrap';
                thumbDiv.innerHTML = thumbHTML;
                thumbDiv.onclick = () => previewIOSFile(f);

                const cb = document.createElement('input');
                cb.type = 'checkbox';
                cb.className = 'check-box';
                cb.checked = isSel;
                cb.onclick = (ev) => {
                  ev.stopPropagation();
                  toggleIOSSelect(f.id, cb.checked);
                };
                thumbDiv.prepend(cb);

                const metaDiv = document.createElement('div');
                metaDiv.className = 'item-meta';
                metaDiv.innerHTML = `
                  <div class="item-name" title="${escapeHTML(f.fullPath)}">${escapeHTML(f.name)}</div>
                  <div class="item-sub">${formatSize(f.size)} • .${escapeHTML(f.ext)}</div>
                  <div class="item-sub" style="font-size:10px;color:#64748b;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;" title="${escapeHTML(f.fullPath)}">📁 ${escapeHTML(f.folderName)}/${escapeHTML(f.path)}</div>
                `;

                const btns = document.createElement('div');
                btns.className = 'item-btns';

                const btnPath = document.createElement('button');
                btnPath.className = 'secondary';
                btnPath.textContent = 'Đường dẫn';
                btnPath.title = f.fullPath;
                btnPath.onclick = () => copyIOSFilePath(f.fullPath);
                btns.appendChild(btnPath);

                if (isMedia) {
                  const btnPhoto = document.createElement('button');
                  btnPhoto.className = 'success';
                  btnPhoto.textContent = '→ Ảnh';
                  btnPhoto.onclick = () => saveSingleIOSFileToPhotos(f);
                  btns.appendChild(btnPhoto);
                } else if (!f.isBroken) {
                  const btnDl = document.createElement('button');
                  btnDl.className = 'secondary';
                  btnDl.textContent = 'Tải';
                  btnDl.onclick = () => { window.location = `/ios-file?folderId=${encFolder}&path=${encPath}&download=1`; };
                  btns.appendChild(btnDl);
                }

                const btnDel = document.createElement('button');
                btnDel.className = 'danger';
                btnDel.textContent = 'Xóa';
                btnDel.onclick = () => deleteSingleIOSFile(f);
                btns.appendChild(btnDel);

                metaDiv.appendChild(btns);
                card.appendChild(thumbDiv);
                card.appendChild(metaDiv);
                grid.appendChild(card);
              }
            }

            function previewIOSFile(f) {
              if (f.isBroken) {
                copyIOSFilePath(f.fullPath);
                return;
              }
              const encF = encodeURIComponent(f.folderId);
              const encP = encodeURIComponent(f.path);
              if (f.category === 'picture') {
                const modal = document.getElementById('previewModal');
                document.getElementById('modalBody').innerHTML = `<img class="modal-content" src="/ios-file?folderId=${encF}&path=${encP}" />`;
                modal.classList.add('open');
              } else if (f.category === 'video') {
                const modal = document.getElementById('previewModal');
                document.getElementById('modalBody').innerHTML = `<video class="modal-content" controls autoplay src="/ios-file?folderId=${encF}&path=${encP}"></video>`;
                modal.classList.add('open');
              } else {
                window.open(`/ios-file?folderId=${encF}&path=${encP}&download=1`, '_blank');
              }
            }

            async function deleteSelectedIOSFiles() {
              const items = [];
              for (const id of iosSelectedIds) {
                const f = getIOSFileById(id);
                if (f) items.push({ folderId: f.folderId, path: f.path });
              }
              if (!items.length) return;
              if (!confirm(`Xóa vĩnh viễn ${items.length} tệp đã chọn khỏi thư mục Tệp trên iOS?`)) return;
              const res = await fetch('/ios-files-delete', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ items })
              });
              const data = await res.json();
              await scanIOSFiles();
              document.getElementById('iosFileStatus').textContent = `🗑 Đã xóa vĩnh viễn ${data.deleted || 0} tệp` + (data.failed ? ` (không thể xóa ${data.failed} tệp).` : '.');
            }

            async function deleteSingleIOSFile(f) {
              if (!confirm(`Xóa vĩnh viễn tệp:\n${f.fullPath}?`)) return;
              const res = await fetch('/ios-files-delete', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ items: [{ folderId: f.folderId, path: f.path }] })
              });
              const data = await res.json();
              await scanIOSFiles();
              document.getElementById('iosFileStatus').textContent = data.deleted ? `🗑 Đã xóa: ${f.name}` : `✗ Không thể xóa ${f.name} (kiểm tra quyền ghi của thư mục).`;
            }

            async function clearIOSTrash() {
              if (!confirm('Dọn sạch vĩnh viễn toàn bộ tệp trong Thùng rác (.Trash) của các thư mục Tệp iOS đã gắn?')) return;
              const folderId = document.getElementById('iosFolderSelect')?.value || 'all';
              const st = document.getElementById('iosFileStatus');
              st.textContent = 'Đang dọn Thùng rác (.Trash)...';
              const res = await fetch('/ios-files-clear-trash', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ folderId })
              });
              const data = await res.json();
              await scanIOSFiles();
              st.textContent = data.message || `Đã dọn ${data.deleted || 0} tệp trong Thùng rác.`;
            }

            async function clearIOSRecents() {
              if (!confirm('Xóa chỉ mục Gần đây (Recents), dọn tệp rác cũ còn sót và xóa toàn bộ tệp lỗi/không tồn tại trong các thư mục đã gắn?')) return;
              const st = document.getElementById('iosFileStatus');
              st.textContent = 'Đang dọn chỉ mục Gần đây và các tệp lỗi/không tồn tại...';
              const res = await fetch('/ios-files-clear-recents', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({})
              });
              const data = await res.json();
              await scanIOSFiles();
              st.textContent = data.message || 'Đã làm sạch chỉ mục Gần đây.';
            }

            async function saveSelectedIOSFilesToPhotos() {
              const items = iosAllFiles
                .filter(f => iosSelectedIds.has(f.id) && (f.category === 'picture' || f.category === 'video') && !f.isBroken)
                .map(f => ({ folderId: f.folderId, path: f.path }));
              if (!items.length) return;
              const st = document.getElementById('iosFileStatus');
              st.textContent = `Đang chuyển ${items.length} ảnh/video vào Bộ sưu tập iOS...`;
              const res = await fetch('/ios-files-to-photos', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ items })
              });
              const data = await res.json();
              st.textContent = data.ok ? `✓ ${data.message}` : `✗ ${data.message || 'Lỗi chuyển vào Bộ sưu tập.'}`;
            }

            async function saveSingleIOSFileToPhotos(f) {
              const st = document.getElementById('iosFileStatus');
              st.textContent = 'Đang chuyển vào Bộ sưu tập iOS...';
              const res = await fetch('/ios-files-to-photos', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ items: [{ folderId: f.folderId, path: f.path }] })
              });
              const data = await res.json();
              st.textContent = data.ok ? `✓ ${data.message}` : `✗ ${data.message || 'Lỗi chuyển vào Bộ sưu tập.'}`;
            }

            loadAlbums();
          </script>
        </body>
        </html>
        """
    }
}
