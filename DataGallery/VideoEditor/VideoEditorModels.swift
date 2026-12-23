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
        let shortSide: CGFloat
        let longSide: CGFloat
        switch resolution {
        case .p720:
            shortSide = 720; longSide = 1280
        case .p1080:
            shortSide = 1080; longSide = 1920
        case .p4K:
            shortSide = 2160; longSide = 3840
        }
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
    case p4K = "4K"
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
        case (.p4K, .economy): return 18_000_000
        case (.p4K, .standard): return 28_000_000
        case (.p4K, .high): return 42_000_000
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
    case seamlessFlow = "seamless_flow"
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
        case .seamlessFlow, .smoothZoom, .motionBlur, .radialBlur, .distortion, .filmBurn: return .advanced
        }
    }

    var displayName: String {
        switch self {
        case .seamlessFlow: return "Liền cảnh (Morph)"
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

// MARK: - Thư viện VFX Particle Engine (Track 3 - 5 Chủ đề, 33 Hiệu ứng chuẩn TikTok/CapCut)

enum EffectCategory: String, CaseIterable, Identifiable {
    case nature = "Thiên nhiên"
    case romantic = "Lãng mạn"
    case magic = "Phép thuật"
    case cinematic = "Điện ảnh"
    case weather = "Thời tiết"
    var id: String { rawValue }
}

enum VFXSpawnPosition: String, Codable, CaseIterable, Identifiable {
    case fullScreen = "Toàn màn hình"
    case top = "Từ trên xuống"
    case bottom = "Từ dưới lên"
    case center = "Tỏa từ giữa"
    case left = "Từ trái sang"
    case right = "Từ phải sang"
    var id: String { rawValue }
}

enum VideoEffectType: String, Codable, CaseIterable, Identifiable {
    // 1. Nature (10)
    case flyingSnow = "flying_snow"
    case realisticSnowfall = "realistic_snowfall"
    case snowstorm = "snowstorm"
    case rosePetals = "rose_petals"
    case sakuraPetals = "sakura_petals"
    case autumnLeaves = "autumn_leaves"
    case fallingFlowers = "falling_flowers"
    case flyingFeathers = "flying_feathers"
    case butterflies = "butterflies"
    case fireflies = "fireflies"

    // 2. Romantic (5)
    case floatingHearts = "floating_hearts"
    case heartShower = "heart_shower"
    case roseShower = "rose_shower"
    case pinkGlow = "pink_glow"
    case dreamyParticles = "dreamy_particles"

    // 3. Magic (6)
    case fairyDust = "fairy_dust"
    case goldenDust = "golden_dust"
    case magicSparkles = "magic_sparkles"
    case magicalAura = "magical_aura"
    case glowingStars = "glowing_stars"
    case lightTrails = "light_trails"

    // 4. Cinematic (7)
    case floatingDust = "floating_dust"
    case volumetricLight = "volumetric_light"
    case lensFlare = "lens_flare"
    case goldenBokeh = "golden_bokeh"
    case smoke = "smoke"
    case fog = "fog"
    case lightLeaks = "light_leaks"

    // 5. Weather (5)
    case rain = "rain"
    case heavyRain = "heavy_rain"
    case snow = "snow"
    case wind = "wind"
    case lightning = "lightning"

    var id: String { rawValue }

    init(from decoder: Decoder) throws {
        let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? "realistic_snowfall"
        if let direct = VideoEffectType(rawValue: raw) {
            self = direct
            return
        }
        // Tương thích ngược với các dự án đã lưu trước đây
        switch raw {
        case "falling_leaves": self = .autumnLeaves
        case "falling_petals": self = .rosePetals
        case "flying_petals": self = .sakuraPetals
        case "drizzle": self = .rain
        case "sunbeams", "sunlight": self = .volumetricLight
        case "bubbles", "dreamy": self = .dreamyParticles
        case "light_dust": self = .floatingDust
        case "sparkles": self = .magicSparkles
        case "light_leak": self = .lightLeaks
        case "bokeh": self = .goldenBokeh
        case "glow": self = .pinkGlow
        default: self = .realisticSnowfall
        }
    }

    var category: EffectCategory {
        switch self {
        case .flyingSnow, .realisticSnowfall, .snowstorm, .rosePetals, .sakuraPetals,
             .autumnLeaves, .fallingFlowers, .flyingFeathers, .butterflies, .fireflies:
            return .nature
        case .floatingHearts, .heartShower, .roseShower, .pinkGlow, .dreamyParticles:
            return .romantic
        case .fairyDust, .goldenDust, .magicSparkles, .magicalAura, .glowingStars, .lightTrails:
            return .magic
        case .floatingDust, .volumetricLight, .lensFlare, .goldenBokeh, .smoke, .fog, .lightLeaks:
            return .cinematic
        case .rain, .heavyRain, .snow, .wind, .lightning:
            return .weather
        }
    }

    var displayName: String {
        switch self {
        case .flyingSnow: return "Flying Snow"
        case .realisticSnowfall: return "Realistic Snowfall"
        case .snowstorm: return "Snowstorm"
        case .rosePetals: return "Rose Petals"
        case .sakuraPetals: return "Sakura Petals"
        case .autumnLeaves: return "Autumn Leaves"
        case .fallingFlowers: return "Falling Flowers"
        case .flyingFeathers: return "Flying Feathers"
        case .butterflies: return "Butterflies"
        case .fireflies: return "Fireflies"
        case .floatingHearts: return "Floating Hearts"
        case .heartShower: return "Heart Shower"
        case .roseShower: return "Rose Shower"
        case .pinkGlow: return "Pink Glow"
        case .dreamyParticles: return "Dreamy Particles"
        case .fairyDust: return "Fairy Dust"
        case .goldenDust: return "Golden Dust"
        case .magicSparkles: return "Magic Sparkles"
        case .magicalAura: return "Magical Aura"
        case .glowingStars: return "Glowing Stars"
        case .lightTrails: return "Light Trails"
        case .floatingDust: return "Floating Dust"
        case .volumetricLight: return "Volumetric Light"
        case .lensFlare: return "Lens Flare"
        case .goldenBokeh: return "Golden Bokeh"
        case .smoke: return "Smoke"
        case .fog: return "Fog"
        case .lightLeaks: return "Light Leaks"
        case .rain: return "Rain"
        case .heavyRain: return "Heavy Rain"
        case .snow: return "Snow"
        case .wind: return "Wind"
        case .lightning: return "Lightning"
        }
    }

    var vietnameseSubtitle: String {
        switch self {
        case .flyingSnow: return "Tuyết bay theo gió"
        case .realisticSnowfall: return "Tuyết rơi 3D chân thực"
        case .snowstorm: return "Bão tuyết mạnh"
        case .rosePetals: return "Cánh hoa hồng 3D"
        case .sakuraPetals: return "Cánh hoa anh đào"
        case .autumnLeaves: return "Lá thu rơi lượn"
        case .fallingFlowers: return "Hoa rơi đa sắc"
        case .flyingFeathers: return "Lông vũ bay nhẹ"
        case .butterflies: return "Bướm vỗ cánh 3D"
        case .fireflies: return "Đom đóm lập lòe"
        case .floatingHearts: return "Trái tim bay lơ lửng"
        case .heartShower: return "Mưa trái tim"
        case .roseShower: return "Mưa hoa hồng"
        case .pinkGlow: return "Ánh hồng mơ màng"
        case .dreamyParticles: return "Hạt mơ màng sâu"
        case .fairyDust: return "Bụi tiên lấp lánh"
        case .goldenDust: return "Bụi vàng kim"
        case .magicSparkles: return "Sao phép thuật"
        case .magicalAura: return "Hào quang phép thuật"
        case .glowingStars: return "Sao phát sáng"
        case .lightTrails: return "Vệt sáng chuyển động"
        case .floatingDust: return "Bụi điện ảnh"
        case .volumetricLight: return "Luồng sáng thể tích"
        case .lensFlare: return "Ánh sáng lóe ống kính"
        case .goldenBokeh: return "Bokeh vàng đa tầng"
        case .smoke: return "Khói điện ảnh"
        case .fog: return "Sương mù dày"
        case .lightLeaks: return "Vệt cháy sáng phim"
        case .rain: return "Mưa rơi tự nhiên"
        case .heavyRain: return "Mưa rào nặng hạt"
        case .snow: return "Tuyết rơi nhẹ"
        case .wind: return "Luồng gió cuốn"
        case .lightning: return "Sấm chớp phân nhánh"
        }
    }

    var iconName: String {
        switch self {
        case .flyingSnow, .realisticSnowfall, .snowstorm, .snow: return "snowflake"
        case .rosePetals, .sakuraPetals, .fallingFlowers, .roseShower: return "camera.macro"
        case .autumnLeaves: return "leaf.fill"
        case .flyingFeathers, .wind: return "wind"
        case .butterflies: return "ladybug.fill"
        case .fireflies, .fairyDust, .goldenDust, .magicSparkles: return "sparkles"
        case .floatingHearts, .heartShower: return "heart.fill"
        case .pinkGlow, .dreamyParticles, .magicalAura: return "sun.haze.fill"
        case .glowingStars: return "star.fill"
        case .lightTrails, .lightLeaks: return "flame.fill"
        case .floatingDust: return "sparkle"
        case .volumetricLight, .lensFlare: return "sun.max.fill"
        case .goldenBokeh: return "circle.hexagongrid.fill"
        case .smoke: return "smoke.fill"
        case .fog: return "cloud.fog.fill"
        case .rain: return "cloud.rain.fill"
        case .heavyRain: return "cloud.heavyrain.fill"
        case .lightning: return "bolt.fill"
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

// MARK: - Track 3: Hiệu ứng VFX Particle Engine (16 tham số vật lý & hiển thị chuyên sâu)

struct EffectTimelineClip: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var effectType: VideoEffectType
    var startTime: Double = 0.0
    var duration: Double = 4.0

    // 16 thông số điều chỉnh VFX chuyên nghiệp
    var intensity: Double = 0.85       // Particle Density (0.1 ... 2.0)
    var particleSize: Double = 1.0     // Particle Size (0.4 ... 2.5)
    var speed: Double = 1.0            // Speed (0.2 ... 3.0)
    var windDirection: Double = 0.15   // Wind (-1.0 trái ... +1.0 phải)
    var rotationSpeed: Double = 1.0    // Rotation (0.0 ... 3.0)
    var gravity: Double = 1.0          // Gravity (-1.0 bay lên ... +2.0 rơi nhanh)
    var opacity: Double = 0.92         // Opacity (0.1 ... 1.0)
    var blur: Double = 0.15            // Soft Depth Blur (0.0 ... 1.0)
    var glow: Double = 0.35            // Additive Glow / Bloom (0.0 ... 1.0)
    var motionBlur: Double = 0.25      // Motion Blur Trail (0.0 ... 1.0)
    var depth: Double = 0.80           // 3D Depth foreground/background (0.0 ... 1.0)
    var spawnPosition: VFXSpawnPosition = .fullScreen
    var randomness: Double = 0.70      // Turbulence & Randomness (0.0 ... 1.0)
    var isLooping: Bool = true         // Loop mượt liên tục
    var fadeIn: Double = 0.4           // Fade In (0.0 ... 3.0s)
    var fadeOut: Double = 0.4          // Fade Out (0.0 ... 3.0s)

    var endTime: Double { startTime + max(0.2, duration) }

    init(
        id: UUID = UUID(),
        effectType: VideoEffectType,
        startTime: Double = 0.0,
        duration: Double = 4.0,
        intensity: Double = 0.85,
        particleSize: Double = 1.0,
        speed: Double = 1.0,
        windDirection: Double = 0.15,
        rotationSpeed: Double = 1.0,
        gravity: Double = 1.0,
        opacity: Double = 0.92,
        blur: Double = 0.15,
        glow: Double = 0.35,
        motionBlur: Double = 0.25,
        depth: Double = 0.80,
        spawnPosition: VFXSpawnPosition = .fullScreen,
        randomness: Double = 0.70,
        isLooping: Bool = true,
        fadeIn: Double = 0.4,
        fadeOut: Double = 0.4
    ) {
        self.id = id
        self.effectType = effectType
        self.startTime = startTime
        self.duration = duration
        self.intensity = intensity
        self.particleSize = particleSize
        self.speed = speed
        self.windDirection = windDirection
        self.rotationSpeed = rotationSpeed
        self.gravity = gravity
        self.opacity = opacity
        self.blur = blur
        self.glow = glow
        self.motionBlur = motionBlur
        self.depth = depth
        self.spawnPosition = spawnPosition
        self.randomness = randomness
        self.isLooping = isLooping
        self.fadeIn = fadeIn
        self.fadeOut = fadeOut
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        effectType = try c.decodeIfPresent(VideoEffectType.self, forKey: .effectType) ?? .realisticSnowfall
        startTime = try c.decodeIfPresent(Double.self, forKey: .startTime) ?? 0.0
        duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? 4.0
        intensity = try c.decodeIfPresent(Double.self, forKey: .intensity) ?? 0.85
        particleSize = try c.decodeIfPresent(Double.self, forKey: .particleSize) ?? 1.0
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1.0
        windDirection = try c.decodeIfPresent(Double.self, forKey: .windDirection) ?? 0.15
        rotationSpeed = try c.decodeIfPresent(Double.self, forKey: .rotationSpeed) ?? 1.0
        gravity = try c.decodeIfPresent(Double.self, forKey: .gravity) ?? 1.0
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 0.92
        blur = try c.decodeIfPresent(Double.self, forKey: .blur) ?? 0.15
        glow = try c.decodeIfPresent(Double.self, forKey: .glow) ?? 0.35
        motionBlur = try c.decodeIfPresent(Double.self, forKey: .motionBlur) ?? 0.25
        depth = try c.decodeIfPresent(Double.self, forKey: .depth) ?? 0.80
        spawnPosition = try c.decodeIfPresent(VFXSpawnPosition.self, forKey: .spawnPosition) ?? .fullScreen
        randomness = try c.decodeIfPresent(Double.self, forKey: .randomness) ?? 0.70
        isLooping = try c.decodeIfPresent(Bool.self, forKey: .isLooping) ?? true
        fadeIn = try c.decodeIfPresent(Double.self, forKey: .fadeIn) ?? 0.4
        fadeOut = try c.decodeIfPresent(Double.self, forKey: .fadeOut) ?? 0.4
    }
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
    var defaultAlbumName: String? = nil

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
