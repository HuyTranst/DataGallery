import Foundation

/// Loại phương tiện được hỗ trợ trong thư mục data của ứng dụng
enum MediaType: String, Hashable {
    case image
    case video
}

/// Đại diện cho một tệp ảnh hoặc video nằm trong thư mục `Documents/data`
struct MediaItem: Identifiable, Hashable {
    var id: URL { url }
    let url: URL
    let name: String
    let type: MediaType
    let createdAt: Date
    /// Tên album (thư mục con trong `data`). Bằng `nil` nếu nằm trực tiếp trong `data/`
    let albumName: String?

    func hash(into hasher: inout Hasher) {
        hasher.combine(url)
    }

    static func == (lhs: MediaItem, rhs: MediaItem) -> Bool {
        lhs.url == rhs.url
    }
}

/// Đại diện cho một Album (thư mục con trong `Documents/data`)
struct AlbumItem: Identifiable, Hashable {
    var id: URL { url }
    let name: String
    let url: URL
    var itemCount: Int
    var coverItem: MediaItem?

    func hash(into hasher: inout Hasher) {
        hasher.combine(url)
    }

    static func == (lhs: AlbumItem, rhs: AlbumItem) -> Bool {
        lhs.url == rhs.url
    }
}

/// Thông tin chi tiết gắn với một Album (lưu trong `.album_info.json` bên trong thư mục Album)
struct AlbumProfileInfo: Codable, Equatable {
    var tiktok: String = ""
    var facebook: String = ""
    var instagram: String = ""

    init(tiktok: String = "", facebook: String = "", instagram: String = "") {
        self.tiktok = tiktok
        self.facebook = facebook
        self.instagram = instagram
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tiktok = try c.decodeIfPresent(String.self, forKey: .tiktok) ?? ""
        facebook = try c.decodeIfPresent(String.self, forKey: .facebook) ?? ""
        instagram = try c.decodeIfPresent(String.self, forKey: .instagram) ?? ""
    }
}
