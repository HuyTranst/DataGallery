import Foundation
import Network
import UIKit
import ImageIO
import AVFoundation
import Photos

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
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("data", isDirectory: true)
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
            handleScanIOSFiles(connection: connection)
        } else if method == "GET" && path == "/ios-file-thumb" {
            let relPath = urlComponents?.queryItems?.first(where: { $0.name == "path" })?.value ?? ""
            handleServeIOSFileThumb(relativePath: relPath, connection: connection)
        } else if method == "GET" && path == "/ios-file" {
            let relPath = urlComponents?.queryItems?.first(where: { $0.name == "path" })?.value ?? ""
            let isDownload = urlComponents?.queryItems?.first(where: { $0.name == "download" })?.value == "1"
            handleServeIOSFile(relativePath: relPath, asAttachment: isDownload, connection: connection)
        } else if method == "POST" && path == "/ios-files-delete" {
            readFullSmallBody(connection: connection, accumulated: initialBody, expectedLength: contentLength) { bodyData in
                self.handleDeleteIOSFiles(bodyData: bodyData, connection: connection)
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

    // MARK: - Quản lý File trong thư mục Tệp (Files) của iOS (hỗ trợ chọn thư mục iOS Files bất kỳ qua Security-Scoped Bookmark)

    private static let iosFilesFolderBookmarkKey = "wifiIOSFilesFolderBookmarkData"

    /// Tên thư mục iOS Files đang được gắn cho mục Quản lý File trên Web
    static var selectedIOSFilesFolderDisplayName: String {
        if let url = resolveBookmarkedIOSFolderURL() {
            return url.lastPathComponent
        }
        return "Mặc định (Thư mục Tệp App & data/ipa)"
    }

    static var hasCustomIOSFilesFolder: Bool {
        UserDefaults.standard.data(forKey: iosFilesFolderBookmarkKey) != nil
    }

    /// Lưu quyền truy cập bền vững (Security-Scoped Bookmark) cho thư mục người dùng chọn từ ứng dụng Tệp (Files) iOS
    @discardableResult
    static func saveCustomIOSFilesFolder(url: URL) -> Bool {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        if let bookmark = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(bookmark, forKey: iosFilesFolderBookmarkKey)
            return true
        }
        return false
    }

    static func clearCustomIOSFilesFolder() {
        UserDefaults.standard.removeObject(forKey: iosFilesFolderBookmarkKey)
    }

    private static func resolveBookmarkedIOSFolderURL() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: iosFilesFolderBookmarkKey) else { return nil }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale) else {
            return nil
        }
        if isStale {
            _ = saveCustomIOSFilesFolder(url: url)
        }
        return url
    }

    private var documentsRootURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Thực thi tác vụ đọc/xóa an toàn trên thư mục iOS Files đang hoạt động (tự động start/stop Security-Scoped Resource)
    private func withActiveIOSFilesRoot<T>(_ body: (URL, Bool) -> T) -> T {
        if let customURL = Self.resolveBookmarkedIOSFolderURL() {
            let accessed = customURL.startAccessingSecurityScopedResource()
            defer {
                if accessed { customURL.stopAccessingSecurityScopedResource() }
            }
            return body(customURL.standardizedFileURL, true)
        }
        return body(documentsRootURL.standardizedFileURL, false)
    }

    private func resolveSafeDocumentsURL(relativePath: String, in root: URL) -> URL? {
        let cleaned = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleaned.isEmpty, !cleaned.contains("..") else { return nil }
        let baseStd = root.standardizedFileURL
        let candidate = baseStd.appendingPathComponent(cleaned).standardizedFileURL
        guard candidate.path.hasPrefix(baseStd.path) else { return nil }
        guard FileManager.default.fileExists(atPath: candidate.path) else { return nil }
        return candidate
    }

    private func classifyFileCategory(ext: String) -> String {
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

    private func handleScanIOSFiles(connection: NWConnection) {
        let dataRootPath = dataDirectoryURL.standardizedFileURL.path
        let ipaDirPath = dataDirectoryURL.appendingPathComponent("ipa", isDirectory: true).standardizedFileURL.path
        let fm = FileManager.default

        let (folderName, results): (String, [(rel: String, name: String, ext: String, category: String, size: Int64, date: Date)]) = withActiveIOSFilesRoot { root, isCustom in
            var collected: [(rel: String, name: String, ext: String, category: String, size: Int64, date: Date)] = []

            if let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) {
                for case let fileURL as URL in enumerator {
                    let stdPath = fileURL.standardizedFileURL.path
                    let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey])

                    // Nếu dùng thư mục mặc định của App: chỉ bỏ qua Album bí mật trong `data/` (giữ nguyên `data/ipa` và mọi tệp ngoài `data/`).
                    // Nếu người dùng đã chọn thư mục Tệp iOS riêng (VD: Tải về / Trên iPhone): quét TẤT CẢ mọi tệp bên trong!
                    if !isCustom {
                        if vals?.isDirectory == true {
                            if stdPath.hasPrefix(dataRootPath + "/") && stdPath != ipaDirPath && !stdPath.hasPrefix(ipaDirPath + "/") {
                                enumerator.skipDescendants()
                            }
                            continue
                        }
                        if stdPath.hasPrefix(dataRootPath + "/") && !stdPath.hasPrefix(ipaDirPath + "/") {
                            continue
                        }
                    } else if vals?.isDirectory == true {
                        continue
                    }

                    guard vals?.isRegularFile == true else { continue }
                    let name = fileURL.lastPathComponent
                    if name.hasPrefix(".") { continue }

                    let rel = stdPath.hasPrefix(root.path)
                        ? String(stdPath.dropFirst(root.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                        : name
                    let ext = fileURL.pathExtension.lowercased()
                    let category = classifyFileCategory(ext: ext)
                    let size = Int64(vals?.fileSize ?? 0)
                    let date = vals?.contentModificationDate ?? vals?.creationDate ?? Date.distantPast
                    collected.append((rel, name, ext, category, size, date))
                }
            }
            collected.sort { $0.date > $1.date }
            let label = isCustom ? root.lastPathComponent : "Thư mục Tệp App & data/ipa"
            return (label, collected)
        }

        let iso = ISO8601DateFormatter()
        let jsonList: [[String: Any]] = results.map { item in
            [
                "path": item.rel,
                "name": item.name,
                "ext": item.ext.isEmpty ? "FILE" : item.ext.uppercased(),
                "category": item.category,
                "size": item.size,
                "date": iso.string(from: item.date)
            ]
        }
        let body = (try? JSONSerialization.data(withJSONObject: ["folder": folderName, "files": jsonList])) ?? Data("{\"files\":[]}".utf8)
        sendResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: body)
    }

    private func handleServeIOSFileThumb(relativePath: String, connection: NWConnection) {
        let jpegData: Data? = withActiveIOSFilesRoot { root, _ in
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

    private func handleServeIOSFile(relativePath: String, asAttachment: Bool, connection: NWConnection) {
        let result: (data: Data, mime: String, filename: String)? = withActiveIOSFilesRoot { root, _ in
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
        }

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

    private func handleDeleteIOSFiles(bodyData: Data, connection: NWConnection) {
        let obj = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any]
        let paths = (obj?["paths"] as? [String]) ?? []
        let fm = FileManager.default

        let deleted: Int = withActiveIOSFilesRoot { root, _ in
            var count = 0
            for rel in paths {
                if let fileURL = resolveSafeDocumentsURL(relativePath: rel, in: root) {
                    if (try? fm.removeItem(at: fileURL)) != nil {
                        count += 1
                    }
                }
            }
            return count
        }

        Task { @MainActor in
            DataManager.shared.reloadData()
            self.receivedLog.insert("🗑 Đã xóa \(deleted) file trong Quản lý File iOS", at: 0)
        }
        let json = (try? JSONSerialization.data(withJSONObject: ["ok": true, "deleted": deleted])) ?? Data("{\"ok\":true}".utf8)
        sendResponse(connection: connection, status: "200 OK", contentType: "application/json; charset=utf-8", body: json)
    }

    private func handleSaveIOSFilesToPhotos(bodyData: Data, connection: NWConnection) {
        let obj = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any]
        let paths = (obj?["paths"] as? [String]) ?? []
        let fm = FileManager.default

        // Sao chép tạm sang temp directory trước khi đóng security-scoped access để PHPhotoLibrary đọc chắc chắn 100%
        let tempEntries: [(url: URL, isVideo: Bool)] = withActiveIOSFilesRoot { root, _ in
            var list: [(URL, Bool)] = []
            for rel in paths {
                guard let fileURL = resolveSafeDocumentsURL(relativePath: rel, in: root) else { continue }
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
                    list.append((tmpURL, isVid))
                }
            }
            return list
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
                  <h2 style="margin:0 0 4px;font-size:18px;">Quản lý File (Thư mục Tệp trên iOS)</h2>
                  <p class="sub" style="margin:0;">Quét toàn bộ tệp trong thư mục Files của ứng dụng, lọc theo định dạng, xóa hoặc chuyển ảnh/video vào Bộ sưu tập iOS.</p>
                </div>
                <div class="toolbar-actions">
                  <button onclick="scanIOSFiles()">🔍 Quét File iOS</button>
                </div>
              </div>

              <div class="row" id="iosFilterBar" style="margin-bottom:12px;">
                <button class="secondary" id="flt_all" onclick="setIOSFilter('all')">All File (0)</button>
                <button class="secondary" id="flt_picture" onclick="setIOSFilter('picture')">Picture (0)</button>
                <button class="secondary" id="flt_video" onclick="setIOSFilter('video')">Video (0)</button>
                <button class="secondary" id="flt_doc" onclick="setIOSFilter('doc')">Doc File (0)</button>
                <button class="secondary" id="flt_text" onclick="setIOSFilter('text')">Text File (0)</button>
                <button class="secondary" id="flt_ipa" onclick="setIOSFilter('ipa')">IPA File (0)</button>
                <button class="secondary" id="flt_other" onclick="setIOSFilter('other')">Khác (0)</button>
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

            // MARK: Quản lý File iOS (Quét, Lọc, Thumbnail, Xóa, Chuyển Ảnh/Video vào Bộ sưu tập iOS)
            let iosAllFiles = [];
            let iosCurrentFilter = 'all';
            let iosSelectedPaths = new Set();

            async function scanIOSFiles() {
              const st = document.getElementById('iosFileStatus');
              st.textContent = 'Đang quét thư mục Tệp trên iOS...';
              try {
                const res = await fetch('/ios-files');
                const data = await res.json();
                iosAllFiles = data.files || [];
                const folderName = data.folder || 'Thư mục Tệp iOS';
                iosSelectedPaths.clear();
                updateIOSFilterCounts();
                renderIOSFiles();
                st.textContent = `Thư mục: [${folderName}] — Đã quét ${iosAllFiles.length} tệp (mọi định dạng).`;
              } catch (e) {
                st.textContent = '✗ Lỗi khi quét thư mục Tệp trên iOS.';
              }
            }

            function updateIOSFilterCounts() {
              const counts = { all: iosAllFiles.length, picture: 0, video: 0, doc: 0, text: 0, ipa: 0, other: 0 };
              for (const f of iosAllFiles) {
                if (counts[f.category] !== undefined) counts[f.category]++;
                else counts.other++;
              }
              const labels = {
                all: `All File (${counts.all})`,
                picture: `Picture (${counts.picture})`,
                video: `Video (${counts.video})`,
                doc: `Doc File (${counts.doc})`,
                text: `Text File (${counts.text})`,
                ipa: `IPA File (${counts.ipa})`,
                other: `Khác (${counts.other})`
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
              if (iosCurrentFilter === 'all') return iosAllFiles;
              return iosAllFiles.filter(f => f.category === iosCurrentFilter);
            }

            function updateIOSActionButtons() {
              const delBtn = document.getElementById('btnIOSDelete');
              const photoBtn = document.getElementById('btnIOSToPhotos');
              const totalSel = iosSelectedPaths.size;
              let mediaCount = 0;
              for (const f of iosAllFiles) {
                if (iosSelectedPaths.has(f.path) && (f.category === 'picture' || f.category === 'video')) {
                  mediaCount++;
                }
              }
              delBtn.textContent = `Xóa đã chọn (${totalSel})`;
              delBtn.disabled = totalSel === 0;
              photoBtn.textContent = `Chuyển vào Bộ sưu tập (${mediaCount})`;
              photoBtn.disabled = mediaCount === 0;
            }

            function toggleIOSSelect(path, checked) {
              if (checked) iosSelectedPaths.add(path);
              else iosSelectedPaths.delete(path);
              updateIOSActionButtons();
              const card = document.querySelector(`[data-ios-path="${CSS.escape(path)}"]`);
              if (card) card.classList.toggle('selected', checked);
            }

            function selectAllIOSFiles() {
              const list = getFilteredIOSFiles();
              list.forEach(f => iosSelectedPaths.add(f.path));
              renderIOSFiles();
            }

            function deselectAllIOSFiles() {
              iosSelectedPaths.clear();
              renderIOSFiles();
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
                const isSel = iosSelectedPaths.has(f.path);
                const isMedia = (f.category === 'picture' || f.category === 'video');
                const card = document.createElement('div');
                card.className = 'item-card' + (isSel ? ' selected' : '');
                card.dataset.iosPath = f.path;

                const encPath = encodeURIComponent(f.path);
                const thumbHTML = isMedia
                  ? `<img loading="lazy" src="/ios-file-thumb?path=${encPath}" alt="" />` +
                    (f.category === 'video' ? `<span class="video-badge">VIDEO</span>` : '')
                  : `<div style="width:100%;height:100%;display:flex;flex-direction:column;align-items:center;justify-content:center;background:#1e293b;color:#38bdf8;">
                       <div style="font-size:26px;font-weight:800;letter-spacing:1px;">.${f.ext}</div>
                       <div style="font-size:11px;color:#94a3b8;margin-top:4px;">${f.category.toUpperCase()}</div>
                     </div>`;

                const photoBtnHTML = isMedia
                  ? `<button class="success" onclick="saveSingleIOSFileToPhotos('${f.path.replace(/'/g, "\\'")}')">→ Ảnh iOS</button>`
                  : '';

                card.innerHTML = `
                  <div class="thumb-wrap" onclick="previewIOSFile('${f.path.replace(/'/g, "\\'")}', '${f.category}')">
                    <input type="checkbox" class="check-box" ${isSel ? 'checked' : ''}
                      onclick="event.stopPropagation(); toggleIOSSelect('${f.path.replace(/'/g, "\\'")}', this.checked)" />
                    ${thumbHTML}
                  </div>
                  <div class="item-meta">
                    <div class="item-name" title="${f.path}">${f.name}</div>
                    <div class="item-sub">${formatSize(f.size)} • .${f.ext}</div>
                    <div class="item-btns">
                      <button class="secondary" onclick="window.location='/ios-file?path=${encPath}&download=1'">Tải</button>
                      ${photoBtnHTML}
                      <button class="danger" onclick="deleteSingleIOSFile('${f.path.replace(/'/g, "\\'")}')">Xóa</button>
                    </div>
                  </div>
                `;
                grid.appendChild(card);
              }
            }

            function previewIOSFile(path, category) {
              const enc = encodeURIComponent(path);
              if (category === 'picture') {
                const modal = document.getElementById('previewModal');
                document.getElementById('modalBody').innerHTML = `<img class="modal-content" src="/ios-file?path=${enc}" />`;
                modal.classList.add('open');
              } else if (category === 'video') {
                const modal = document.getElementById('previewModal');
                document.getElementById('modalBody').innerHTML = `<video class="modal-content" controls autoplay src="/ios-file?path=${enc}"></video>`;
                modal.classList.add('open');
              } else {
                window.open(`/ios-file?path=${enc}&download=1`, '_blank');
              }
            }

            async function deleteSelectedIOSFiles() {
              const paths = Array.from(iosSelectedPaths);
              if (!paths.length) return;
              if (!confirm(`Xóa vĩnh viễn ${paths.length} tệp đã chọn khỏi thư mục Files trên iOS?`)) return;
              await fetch('/ios-files-delete', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ paths })
              });
              await scanIOSFiles();
            }

            async function deleteSingleIOSFile(path) {
              if (!confirm('Xóa tệp này khỏi thư mục Files trên iOS?')) return;
              await fetch('/ios-files-delete', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ paths: [path] })
              });
              await scanIOSFiles();
            }

            async function saveSelectedIOSFilesToPhotos() {
              const paths = iosAllFiles
                .filter(f => iosSelectedPaths.has(f.path) && (f.category === 'picture' || f.category === 'video'))
                .map(f => f.path);
              if (!paths.length) return;
              const st = document.getElementById('iosFileStatus');
              st.textContent = `Đang chuyển ${paths.length} ảnh/video vào Bộ sưu tập iOS...`;
              const res = await fetch('/ios-files-to-photos', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ paths })
              });
              const data = await res.json();
              st.textContent = data.ok ? `✓ ${data.message}` : `✗ ${data.message || 'Lỗi chuyển vào Bộ sưu tập.'}`;
            }

            async function saveSingleIOSFileToPhotos(path) {
              const st = document.getElementById('iosFileStatus');
              st.textContent = 'Đang chuyển vào Bộ sưu tập iOS...';
              const res = await fetch('/ios-files-to-photos', {
                method: 'POST',
                headers: { 'Content-Type': 'application/json' },
                body: JSON.stringify({ paths: [path] })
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
