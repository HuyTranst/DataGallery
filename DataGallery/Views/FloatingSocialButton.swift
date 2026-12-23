import SwiftUI
import UIKit

/// Biểu tượng nổi TikTok / Facebook / Instagram siêu mượt (60fps) kèm hiệu ứng động hiện đại
/// - Thứ tự ưu tiên: TikTok -> Facebook -> Instagram (ẩn hoàn toàn nếu cả 3 trống)
/// - Dùng hệ tọa độ cố định `FLOATING_SOCIAL_SPACE` để kéo di chuyển cực mượt không bị giật
struct FloatingSocialButton: View {
    @EnvironmentObject private var dataManager: DataManager
    @Environment(\.openURL) private var openURL

    let albumName: String?

    @AppStorage("floatingSocialPosX") private var savedPosX: Double = -1
    @AppStorage("floatingSocialPosY") private var savedPosY: Double = -1

    @State private var info = AlbumProfileInfo()
    @State private var dragStartPos: CGPoint? = nil
    @State private var livePos: CGPoint? = nil
    @State private var isDragging: Bool = false

    // Hiệu ứng động cho icon nổi
    @State private var pulseAnimate: Bool = false
    @State private var ringRotation: Double = 0

    private let spaceName = "FLOATING_SOCIAL_SPACE"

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

        var glowColor: Color {
            switch self {
            case .tiktok: return Color(red: 0.0, green: 0.95, blue: 0.92)
            case .facebook: return Color(red: 0.12, green: 0.56, blue: 1.0)
            case .instagram: return Color(red: 0.98, green: 0.22, blue: 0.58)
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
                let defaultPos = CGPoint(x: geo.size.width - 42, y: geo.size.height * 0.72)
                let storedPos: CGPoint = {
                    if savedPosX > 24 && savedPosX < geo.size.width - 24 &&
                        savedPosY > 68 && savedPosY < geo.size.height - 68 {
                        return CGPoint(x: savedPosX, y: savedPosY)
                    }
                    return defaultPos
                }()
                let currentPos = livePos ?? storedPos

                ZStack {
                    // Vòng sáng lan tỏa động (Pulse Halo)
                    Circle()
                        .stroke(social.glowColor.opacity(pulseAnimate ? 0.0 : 0.65), lineWidth: 2.5)
                        .frame(width: 54, height: 54)
                        .scaleEffect(pulseAnimate ? 1.48 : 0.96)

                    // Vòng viền ánh sáng xoay nhẹ hiện đại
                    Circle()
                        .stroke(
                            AngularGradient(
                                colors: [social.glowColor, .white, .pink, social.glowColor],
                                center: .center
                            ),
                            lineWidth: 2.5
                        )
                        .frame(width: 54, height: 54)
                        .rotationEffect(.degrees(ringRotation))

                    // Icon chính (TikTok / Facebook / Instagram)
                    Image(social.assetName)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 48, height: 48)
                        .clipShape(Circle())
                        .shadow(color: social.glowColor.opacity(0.55), radius: 8, x: 0, y: 2)
                }
                .scaleEffect(isDragging ? 1.15 : (pulseAnimate ? 1.04 : 0.98))
                .contentShape(Circle().inset(by: -10))
                .position(currentPos)
                .onTapGesture {
                    guard !isDragging else { return }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    openURL(social.url)
                }
                .gesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .named(spaceName))
                        .onChanged { val in
                            if dragStartPos == nil {
                                dragStartPos = livePos ?? storedPos
                                isDragging = true
                                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                            }
                            let start = dragStartPos ?? storedPos
                            let nx = min(max(32, start.x + val.translation.width), geo.size.width - 32)
                            let ny = min(max(74, start.y + val.translation.height), geo.size.height - 74)
                            livePos = CGPoint(x: nx, y: ny)
                        }
                        .onEnded { val in
                            let start = dragStartPos ?? storedPos
                            let nx = min(max(32, start.x + val.translation.width), geo.size.width - 32)
                            let ny = min(max(74, start.y + val.translation.height), geo.size.height - 74)
                            savedPosX = nx
                            savedPosY = ny
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                                livePos = CGPoint(x: nx, y: ny)
                                isDragging = false
                            }
                            dragStartPos = nil
                        }
                )
                .onAppear {
                    startAnimations()
                }
            }
        }
        .coordinateSpace(name: spaceName)
        .onAppear {
            loadAlbumInfo()
        }
        .onChange(of: albumName) { _ in
            loadAlbumInfo()
        }
    }

    private func startAnimations() {
        withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: false)) {
            pulseAnimate = true
        }
        withAnimation(.linear(duration: 4.5).repeatForever(autoreverses: false)) {
            ringRotation = 360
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
