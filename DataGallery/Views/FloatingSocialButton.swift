import SwiftUI

/// Biểu tượng nổi TikTok / Facebook / Instagram có thể kéo thả di chuyển tự do trên màn hình Album & Xem ảnh
/// Thứ tự ưu tiên: TikTok -> Facebook -> Instagram (ẩn hoàn toàn nếu cả 3 trống)
struct FloatingSocialButton: View {
    @EnvironmentObject private var dataManager: DataManager
    @Environment(\.openURL) private var openURL

    let albumName: String?

    @AppStorage("floatingSocialPosX") private var savedPosX: Double = -1
    @AppStorage("floatingSocialPosY") private var savedPosY: Double = -1

    @State private var info = AlbumProfileInfo()
    @State private var dragOffset: CGSize = .zero

    private enum ActiveSocial {
        case tiktok(URL)
        case facebook(URL)
        case instagram(URL)

        var assetName: String {
            switch self {
            case .tiktok: return "SocialIconTikTok"
            case .facebook: return "SocialIconFacebook"
            case .instagram: return "SocialIconInstagram"
            }
        }

        var url: URL {
            switch self {
            case .tiktok(let u), .facebook(let u), .instagram(let u): return u
            }
        }
    }

    private var activeSocial: ActiveSocial? {
        if let u = buildURL(raw: info.tiktok, defaultPrefix: "https://www.tiktok.com/@") {
            return .tiktok(u)
        }
        if let u = buildURL(raw: info.facebook, defaultPrefix: "https://www.facebook.com/") {
            return .facebook(u)
        }
        if let u = buildURL(raw: info.instagram, defaultPrefix: "https://www.instagram.com/") {
            return .instagram(u)
        }
        return nil
    }

    var body: some View {
        GeometryReader { geo in
            if let social = activeSocial {
                let defaultX = geo.size.width - 42
                let defaultY = geo.size.height * 0.72
                let baseX = (savedPosX > 20 && savedPosX < geo.size.width - 20) ? savedPosX : defaultX
                let baseY = (savedPosY > 60 && savedPosY < geo.size.height - 60) ? savedPosY : defaultY

                let curX = min(max(32, baseX + dragOffset.width), geo.size.width - 32)
                let curY = min(max(74, baseY + dragOffset.height), geo.size.height - 74)

                Button {
                    openURL(social.url)
                } label: {
                    Image(social.assetName)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 50, height: 50)
                        .clipShape(Circle())
                        .overlay(
                            Circle().stroke(Color.white.opacity(0.85), lineWidth: 2)
                        )
                        .shadow(color: .black.opacity(0.45), radius: 6, x: 0, y: 3)
                }
                .buttonStyle(.plain)
                .position(x: curX, y: curY)
                .gesture(
                    DragGesture(minimumDistance: 5)
                        .onChanged { val in
                            dragOffset = val.translation
                        }
                        .onEnded { val in
                            let finalX = min(max(32, baseX + val.translation.width), geo.size.width - 32)
                            let finalY = min(max(74, baseY + val.translation.height), geo.size.height - 74)
                            savedPosX = finalX
                            savedPosY = finalY
                            dragOffset = .zero
                        }
                )
            }
        }
        .onAppear {
            loadAlbumInfo()
        }
        .onChange(of: albumName) { _ in
            loadAlbumInfo()
        }
    }

    private func loadAlbumInfo() {
        guard let name = albumName,
              let album = dataManager.albums.first(where: { $0.name == name }) else {
            info = AlbumProfileInfo()
            return
        }
        info = dataManager.loadAlbumInfo(for: album)
    }

    private func buildURL(raw: String, defaultPrefix: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            return URL(string: trimmed)
        }
        let cleanedHandle = trimmed.hasPrefix("@") ? String(trimmed.dropFirst()) : trimmed
        let encoded = cleanedHandle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? cleanedHandle
        return URL(string: defaultPrefix + encoded)
    }
}
