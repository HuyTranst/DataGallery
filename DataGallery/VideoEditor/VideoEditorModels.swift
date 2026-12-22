import Foundation
import CoreGraphics
import SwiftUI

// MARK: - Tỷ lệ khung hình & Cài đặt xuất MP4

enum VideoAspectRatio: String, Codable, CaseIterable, Identifiable {
    case portrait9x16 = "9:16"
    case landscape16x9 = "16:9"
    case square1x1 = "1:1"

    var id: String { rawValue }

    var ratioValue: CGFloat {
        switch self {
        case .portrait9x16: return 9.0 / 16.0
        case .landscape16x9: return 16.0 / 9.0
        case .square1x1: return 1.0
        }
    }

    func pixelSize(resolution: ExportResolution) -> CGSize {
        let shortSide: CGFloat = (resolution == .p1080) ? 1080 : 720
        let longSide: CGFloat = (resolution == .p1080) ? 1920 : 1280
        switch self {
        case .portrait9x16: return CGSize(width: shortSide, height: longSide)
        case .landscape16x9: return CGSize(width: longSide, height: shortSide)
        case .square1x1: return CGSize(width: shortSide, height: shortSide)
        }
    }
}

enum ExportResolution: String, Codable, CaseIterable, Identifiable {
    case p720 = "720p"
    case p1080 = "1080p"
    var id: String { rawValue }
}

enum ExportQuality: String, Codable, CaseIterable, Identifiable {
    case economy = "Tiết kiệm"
    case standard = "Tiêu chuẩn"
    case high = "Cao"
    var id: String { rawValue }

    func videoBitrate(for resolution: ExportResolution) -> Int {
        switch (resolution, self) {
        case (.p720, .economy): return 2_500_000
        case (.p720, .standard): return 4_500_000
        case (.p720, .high): return 7_000_000
        case (.p1080, .economy): return 5_000_000
        case (.p1080, .standard): return 8_500_000
        case (.p1080, .high): return 14_000_000
        }
    }
}

struct ExportSettings: Equatable {
    var resolution: ExportResolution = .p1080
    var fps: Int = 30 // 24, 25, 30, 60
    var quality: ExportQuality = .standard
    var aspectRatio: VideoAspectRatio = .portrait9x16
    var targetAlbumName: String = "" // rỗng = thư mục gốc data
    var outputFileName: String = ""
}

// MARK: - Chuyển cảnh (Transitions)

enum TransitionCategory: String, CaseIterable, Identifiable {
    case basic = "Cơ bản"
    case dreamy = "Mờ ảo"
    case cinematic = "Điện ảnh"
    case advanced = "Nâng cao"
    var id: String { rawValue }
}

enum TransitionType: String, Codable, CaseIterable, Identifiable {
    // Cơ bản
    case fade = "fade"
    case crossfade = "crossfade"
    case dissolve = "dissolve"
    case blackFade = "black_fade"
    case whiteFade = "white_fade"
    // Mờ ảo
    case blur = "blur"
    case dreamy = "dreamy"
    case softBlur = "soft_blur"
    case glow = "glow"
    case lightLeak = "light_leak"
    case bokeh = "bokeh"
    // Điện ảnh
    case zoomIn = "zoom_in"
    case zoomOut = "zoom_out"
    case slideLeft = "slide_left"
    case slideRight = "slide_right"
    case slideUp = "slide_up"
    case slideDown = "slide_down"
    case wipe = "wipe"
    case spin = "spin"
    case flash = "flash"
    case push = "push"
    case pull = "pull"
    // Nâng cao
    case smoothZoom = "smooth_zoom"
    case motionBlur = "motion_blur"
    case radialBlur = "radial_blur"
    case distortion = "distortion"
    case filmBurn = "film_burn"

    var id: String { rawValue }

    var category: TransitionCategory {
        switch self {
        case .fade, .crossfade, .dissolve, .blackFade, .whiteFade: return .basic
        case .blur, .dreamy, .softBlur, .glow, .lightLeak, .bokeh: return .dreamy
        case .zoomIn, .zoomOut, .slideLeft, .slideRight, .slideUp, .slideDown, .wipe, .spin, .flash, .push, .pull: return .cinematic
        case .smoothZoom, .motionBlur, .radialBlur, .distortion, .filmBurn: return .advanced
        }
    }

    var displayName: String {
        switch self {
        case .fade: return "Fade"
        case .crossfade: return "Crossfade"
        case .dissolve: return "Dissolve"
        case .blackFade: return "Black Fade"
        case .whiteFade: return "White Fade"
        case .blur: return "Blur"
        case .dreamy: return "Dreamy"
        case .softBlur: return "Soft Blur"
        case .glow: return "Glow"
        case .lightLeak: return "Light Leak"
        case .bokeh: return "Bokeh"
        case .zoomIn: return "Zoom In"
        case .zoomOut: return "Zoom Out"
        case .slideLeft: return "Slide Trái"
        case .slideRight: return "Slide Phải"
        case .slideUp: return "Slide Lên"
        case .slideDown: return "Slide Xuống"
        case .wipe: return "Wipe"
        case .spin: return "Spin"
        case .flash: return "Flash"
        case .push: return "Push"
        case .pull: return "Pull"
        case .smoothZoom: return "Smooth Zoom"
        case .motionBlur: return "Motion Blur"
        case .radialBlur: return "Radial Blur"
        case .distortion: return "Distortion"
        case .filmBurn: return "Film Burn"
        }
    }

    var iconName: String {
        switch category {
        case .basic: return "square.2.layers.3d"
        case .dreamy: return "sparkles"
        case .cinematic: return "film"
        case .advanced: return "wand.and.stars"
        }
    }
}

struct ClipTransition: Codable, Equatable {
    var type: TransitionType = .crossfade
    var duration: Double = 0.8     // 0.2 ... 2.5 giây
    var intensity: Double = 1.0    // 0.1 ... 1.0
}

// MARK: - Hiệu ứng hình ảnh (Track 3)

enum EffectCategory: String, CaseIterable, Identifiable {
    case weather = "Thời tiết"
    case nature = "Thiên nhiên"
    case cinematic = "Điện ảnh"
    var id: String { rawValue }
}

enum VideoEffectType: String, Codable, CaseIterable, Identifiable {
    // Thời tiết
    case snow = "snow"
    case rain = "rain"
    case drizzle = "drizzle"
    case fog = "fog"
    case smoke = "smoke"
    case sunbeams = "sunbeams"
    case sunlight = "sunlight"
    case lightning = "lightning"
    // Thiên nhiên
    case fallingLeaves = "falling_leaves"
    case fallingPetals = "falling_petals"
    case flyingPetals = "flying_petals"
    case bubbles = "bubbles"
    case lightDust = "light_dust"
    case fireflies = "fireflies"
    case sparkles = "sparkles"
    // Điện ảnh
    case lensFlare = "lens_flare"
    case lightLeak = "light_leak"
    case bokeh = "bokeh"
    case filmGrain = "film_grain"
    case vintage = "vintage"
    case glow = "glow"
    case blur = "blur"
    case vignette = "vignette"

    var id: String { rawValue }

    var category: EffectCategory {
        switch self {
        case .snow, .rain, .drizzle, .fog, .smoke, .sunbeams, .sunlight, .lightning: return .weather
        case .fallingLeaves, .fallingPetals, .flyingPetals, .bubbles, .lightDust, .fireflies, .sparkles: return .nature
        case .lensFlare, .lightLeak, .bokeh, .filmGrain, .vintage, .glow, .blur, .vignette: return .cinematic
        }
    }

    var displayName: String {
        switch self {
        case .snow: return "Tuyết rơi"
        case .rain: return "Mưa rơi"
        case .drizzle: return "Mưa phùn"
        case .fog: return "Sương mù"
        case .smoke: return "Sương khói"
        case .sunbeams: return "Tia nắng"
        case .sunlight: return "Ánh sáng mặt trời"
        case .lightning: return "Sấm chớp"
        case .fallingLeaves: return "Lá cây rơi"
        case .fallingPetals: return "Cánh hoa rơi"
        case .flyingPetals: return "Cánh hoa bay"
        case .bubbles: return "Bong bóng"
        case .lightDust: return "Bụi sáng"
        case .fireflies: return "Đom đóm"
        case .sparkles: return "Sao lấp lánh"
        case .lensFlare: return "Ánh sáng lóe"
        case .lightLeak: return "Light Leak"
        case .bokeh: return "Bokeh"
        case .filmGrain: return "Film Grain"
        case .vintage: return "Vintage"
        case .glow: return "Glow"
        case .blur: return "Blur"
        case .vignette: return "Vignette"
        }
    }

    var iconName: String {
        switch self {
        case .snow: return "snowflake"
        case .rain: return "cloud.rain.fill"
        case .drizzle: return "cloud.drizzle.fill"
        case .fog: return "cloud.fog.fill"
        case .smoke: return "smoke.fill"
        case .sunbeams: return "sun.max.fill"
        case .sunlight: return "rays"
        case .lightning: return "bolt.fill"
        case .fallingLeaves: return "leaf.fill"
        case .fallingPetals: return "camera.macro"
        case .flyingPetals: return "wind"
        case .bubbles: return "bubbles.and.sparkles.fill"
        case .lightDust: return "sparkle"
        case .fireflies: return "star.fill"
        case .sparkles: return "sparkles"
        case .lensFlare: return "sun.haze.fill"
        case .lightLeak: return "flame.fill"
        case .bokeh: return "circle.hexagongrid.fill"
        case .filmGrain: return "film"
        case .vintage: return "camera.filters"
        case .glow: return "light.max"
        case .blur: return "drop.halffull"
        case .vignette: return "circle.inset.filled"
        }
    }
}

// MARK: - Track 1: Video / Ảnh

enum TimelineMediaKind: String, Codable {
    case image
    case video
}

struct VideoTimelineClip: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    /// Đường dẫn tương đối so với `Documents/data/` (VD: "AlbumA/IMG_01.jpg")
    var relativePath: String
    var displayName: String
    var mediaKind: TimelineMediaKind

    /// Thời lượng gốc của file video (với ảnh dùng `imageDuration`)
    var sourceDuration: Double
    var trimStart: Double = 0.0
    var trimEnd: Double // với ảnh = imageDuration
    var speed: Double = 1.0 // 0.25 ... 8.0
    var isReversed: Bool = false
    var reversedTempFileName: String? = nil

    // Âm thanh riêng của clip
    var volume: Double = 1.0
    var isMuted: Bool = false

    // Biến đổi hình ảnh
    var rotationDegrees: Int = 0 // 0, 90, 180, 270
    var flipHorizontal: Bool = false
    var flipVertical: Bool = false
    var zoom: Double = 1.0 // 0.5 ... 3.0
    var offsetX: Double = 0.0 // -0.5 ... 0.5
    var offsetY: Double = 0.0 // -0.5 ... 0.5
    var cropTop: Double = 0.0
    var cropBottom: Double = 0.0
    var cropLeft: Double = 0.0
    var cropRight: Double = 0.0

    // Bộ lọc màu
    var brightness: Double = 0.0    // -0.5 ... 0.5
    var contrast: Double = 1.0      // 0.5 ... 1.8
    var saturation: Double = 1.0    // 0.0 ... 2.0
    var temperature: Double = 0.0   // -1.0 ... 1.0
    var sharpness: Double = 0.0     // 0.0 ... 2.0
    var opacity: Double = 1.0       // 0.0 ... 1.0

    /// Chuyển cảnh nối tiếp ngay sau đoạn này sang đoạn kế tiếp
    var transitionAfter: ClipTransition? = nil

    /// Thời lượng thực tế trên Timeline sau khi trim và chỉnh tốc độ
    var effectiveDuration: Double {
        let rawSpan = max(0.1, trimEnd - trimStart)
        if mediaKind == .image {
            return rawSpan
        }
        return max(0.1, rawSpan / max(0.25, speed))
    }
}

// MARK: - Track 2: Âm thanh

struct AudioTimelineClip: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    /// Đường dẫn tương đối so với `Documents/data/` (VD: "music/song.mp3")
    var relativePath: String
    var displayName: String
    var trackIndex: Int = 0 // Hỗ trợ nhiều track nhạc song song
    var startTime: Double = 0.0
    var sourceDuration: Double
    var trimStart: Double = 0.0
    var trimEnd: Double
    var volume: Double = 1.0
    var fadeIn: Double = 0.0
    var fadeOut: Double = 0.0
    var isLooping: Bool = false
    var loopTotalDuration: Double? = nil

    var effectiveDuration: Double {
        if isLooping, let loopDur = loopTotalDuration, loopDur > 0.1 {
            return loopDur
        }
        return max(0.1, trimEnd - trimStart)
    }

    var endTime: Double {
        startTime + effectiveDuration
    }
}

// MARK: - Track 3: Hiệu ứng phủ

struct EffectTimelineClip: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var effectType: VideoEffectType
    var startTime: Double = 0.0
    var duration: Double = 4.0
    var intensity: Double = 0.7  // 0.1 ... 1.0
    var speed: Double = 1.0      // 0.25 ... 2.5
    var opacity: Double = 0.85   // 0.1 ... 1.0

    var endTime: Double { startTime + max(0.2, duration) }
}

// MARK: - Track 4: Văn bản / Chữ

enum TextAnimationType: String, Codable, CaseIterable, Identifiable {
    case none = "Không"
    case fade = "Mờ dần (Fade)"
    case slideLeftToRight = "Chạy trái → phải"
    case slideBottomUp = "Chạy dưới → lên"
    case zoomIn = "Phóng to"
    case marquee = "Chữ chạy"
    case wave = "Chữ gợn sóng"

    var id: String { rawValue }
}

enum TextVisualStyle: String, Codable, CaseIterable, Identifiable {
    case normal = "Thường"
    case outlined = "Bo viền"
    case embossed = "Chữ nổi"
    case extruded3D = "Chữ 3D"
    case neon = "Neon"
    case badge = "Khung nhãn"

    var id: String { rawValue }
}

enum TextAlignOption: String, Codable, CaseIterable, Identifiable {
    case left = "Trái"
    case center = "Giữa"
    case right = "Phải"
    var id: String { rawValue }
}

struct TextTimelineClip: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var text: String = "Nhập chữ của bạn"
    var fontName: String = "System Bold"
    var fontSize: Double = 42.0
    var textColorHex: String = "#FFFFFF"
    var backgroundColorHex: String = "#00000000" // trong suốt mặc định
    var hasStroke: Bool = true
    var strokeColorHex: String = "#000000"
    var hasShadow: Bool = true
    var visualStyle: TextVisualStyle = .normal
    var alignment: TextAlignOption = .center
    var rotationDegrees: Double = 0.0
    var posX: Double = 0.5 // 0...1
    var posY: Double = 0.78 // 0...1
    var scale: Double = 1.0
    var startTime: Double = 0.0
    var duration: Double = 3.0
    var animationIn: TextAnimationType = .fade
    var animationOut: TextAnimationType = .fade

    var endTime: Double { startTime + max(0.2, duration) }

    init(
        id: UUID = UUID(),
        text: String = "Nhập chữ của bạn",
        fontName: String = "System Bold",
        fontSize: Double = 42.0,
        textColorHex: String = "#FFFFFF",
        backgroundColorHex: String = "#00000000",
        hasStroke: Bool = true,
        strokeColorHex: String = "#000000",
        hasShadow: Bool = true,
        visualStyle: TextVisualStyle = .normal,
        alignment: TextAlignOption = .center,
        rotationDegrees: Double = 0.0,
        posX: Double = 0.5,
        posY: Double = 0.78,
        scale: Double = 1.0,
        startTime: Double = 0.0,
        duration: Double = 3.0,
        animationIn: TextAnimationType = .fade,
        animationOut: TextAnimationType = .fade
    ) {
        self.id = id
        self.text = text
        self.fontName = fontName
        self.fontSize = fontSize
        self.textColorHex = textColorHex
        self.backgroundColorHex = backgroundColorHex
        self.hasStroke = hasStroke
        self.strokeColorHex = strokeColorHex
        self.hasShadow = hasShadow
        self.visualStyle = visualStyle
        self.alignment = alignment
        self.rotationDegrees = rotationDegrees
        self.posX = posX
        self.posY = posY
        self.scale = scale
        self.startTime = startTime
        self.duration = duration
        self.animationIn = animationIn
        self.animationOut = animationOut
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? "Nhập chữ của bạn"
        fontName = try c.decodeIfPresent(String.self, forKey: .fontName) ?? "System Bold"
        fontSize = try c.decodeIfPresent(Double.self, forKey: .fontSize) ?? 42.0
        textColorHex = try c.decodeIfPresent(String.self, forKey: .textColorHex) ?? "#FFFFFF"
        backgroundColorHex = try c.decodeIfPresent(String.self, forKey: .backgroundColorHex) ?? "#00000000"
        hasStroke = try c.decodeIfPresent(Bool.self, forKey: .hasStroke) ?? true
        strokeColorHex = try c.decodeIfPresent(String.self, forKey: .strokeColorHex) ?? "#000000"
        hasShadow = try c.decodeIfPresent(Bool.self, forKey: .hasShadow) ?? true
        visualStyle = try c.decodeIfPresent(TextVisualStyle.self, forKey: .visualStyle) ?? .normal
        alignment = try c.decodeIfPresent(TextAlignOption.self, forKey: .alignment) ?? .center
        rotationDegrees = try c.decodeIfPresent(Double.self, forKey: .rotationDegrees) ?? 0.0
        posX = try c.decodeIfPresent(Double.self, forKey: .posX) ?? 0.5
        posY = try c.decodeIfPresent(Double.self, forKey: .posY) ?? 0.78
        scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? 1.0
        startTime = try c.decodeIfPresent(Double.self, forKey: .startTime) ?? 0.0
        duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? 3.0
        animationIn = try c.decodeIfPresent(TextAnimationType.self, forKey: .animationIn) ?? .fade
        animationOut = try c.decodeIfPresent(TextAnimationType.self, forKey: .animationOut) ?? .fade
    }
}

// MARK: - Dự án Biên tập Video

struct VideoProject: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String = "Dự án mới"
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var aspectRatio: VideoAspectRatio = .portrait9x16
    var muteAllOriginalAudio: Bool = false

    var videoClips: [VideoTimelineClip] = []
    var audioClips: [AudioTimelineClip] = []
    var effectClips: [EffectTimelineClip] = []
    var textClips: [TextTimelineClip] = []

    /// Tổng thời lượng timeline (tính cả độ chồng lấn của chuyển cảnh)
    var totalDuration: Double {
        let videoTotal = computedVideoClipRanges().last?.end ?? 0.0
        let audioMax = audioClips.map(\.endTime).max() ?? 0.0
        let effectMax = effectClips.map(\.endTime).max() ?? 0.0
        let textMax = textClips.map(\.endTime).max() ?? 0.0
        return max(videoTotal, max(audioMax, max(effectMax, textMax)))
    }

    struct ClipTimePlacement {
        let index: Int
        let clip: VideoTimelineClip
        let start: Double
        let end: Double
    }

    /// Tính vị trí bắt đầu & kết thúc chính xác của từng clip trên Track 1 (có tính chồng lấn chuyển cảnh)
    func computedVideoClipRanges() -> [ClipTimePlacement] {
        var placements: [ClipTimePlacement] = []
        var cursor: Double = 0.0

        for (idx, clip) in videoClips.enumerated() {
            let dur = clip.effectiveDuration
            let start = cursor
            let end = start + dur
            placements.append(ClipTimePlacement(index: idx, clip: clip, start: start, end: end))

            var overlap: Double = 0.0
            if idx < videoClips.count - 1, let trans = clip.transitionAfter {
                let nextDur = videoClips[idx + 1].effectiveDuration
                overlap = min(trans.duration, min(dur, nextDur) * 0.45)
            }
            cursor = max(start + 0.1, end - overlap)
        }
        return placements
    }
}

// MARK: - Tiện ích chuyển đổi màu Hex

extension Color {
    init(hexString: String) {
        let cleaned = hexString.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b, a: UInt64
        switch cleaned.count {
        case 6:
            (r, g, b, a) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF, 255)
        case 8:
            (r, g, b, a) = ((int >> 24) & 0xFF, (int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b, a) = (255, 255, 255, 255)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: Double(a) / 255.0
        )
    }
}

extension UIColor {
    convenience init(hexString: String) {
        let cleaned = hexString.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b, a: UInt64
        switch cleaned.count {
        case 6:
            (r, g, b, a) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF, 255)
        case 8:
            (r, g, b, a) = ((int >> 24) & 0xFF, (int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b, a) = (255, 255, 255, 255)
        }
        self.init(
            red: CGFloat(r) / 255.0,
            green: CGFloat(g) / 255.0,
            blue: CGFloat(b) / 255.0,
            alpha: CGFloat(a) / 255.0
        )
    }
}
