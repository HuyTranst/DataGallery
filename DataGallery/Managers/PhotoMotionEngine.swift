import Foundation
import UIKit
import CoreImage
import CoreMotion
import Vision
import Metal
import MetalKit
import AVFoundation
import Photos
import ImageIO
import simd

// MARK: - Models

enum MotionRegionKind: String, Codable {
    case circle
    case freehand
}

enum MotionDriveMode: String, CaseIterable, Identifiable, Codable {
    case off = "Tắt"
    case auto = "Tự động"
    case sensor = "Rung ĐT"
    case hybrid = "Kết hợp"
    var id: String { rawValue }
}

enum MotionAutoPattern: String, CaseIterable, Identifiable, Codable {
    case jogging = "Chạy bộ"
    case bounce = "Lên xuống"
    case sway = "Lắc ngang"
    case orbit = "Xoay tròn"
    var id: String { rawValue }
}

enum WindDirection: String, CaseIterable, Identifiable, Codable {
    case right = "Thổi phải"
    case left = "Thổi trái"
    var id: String { rawValue }
    var sign: Float { self == .right ? 1.0 : -1.0 }
}

/// Một vùng chuyển động đàn hồi (vòng tròn/elip có xoay hoặc vùng vẽ tay tự do)
struct MotionRegion: Identifiable, Codable {
    let id: UUID
    var kind: MotionRegionKind
    var center: CGPoint
    var radiusX: CGFloat
    var radiusY: CGFloat
    var rotation: Float = 0
    var freehandPoints: [CGPoint] = []
    var polarRadii: [Float] = Array(repeating: 0.12, count: 360)

    enum CodingKeys: String, CodingKey {
        case id, kind, center, radiusX, radiusY, rotation, freehandPoints, polarRadii
    }

    init(
        id: UUID = UUID(),
        kind: MotionRegionKind = .circle,
        center: CGPoint,
        radiusX: CGFloat = 0.13,
        radiusY: CGFloat = 0.13,
        rotation: Float = 0,
        freehandPoints: [CGPoint] = []
    ) {
        self.id = id
        self.kind = kind
        self.center = center
        self.radiusX = radiusX
        self.radiusY = radiusY
        self.rotation = rotation
        self.freehandPoints = freehandPoints
        if kind == .freehand && freehandPoints.count >= 3 {
            recomputePolarLookup()
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decode(MotionRegionKind.self, forKey: .kind)
        center = try c.decode(CGPoint.self, forKey: .center)
        radiusX = try c.decode(CGFloat.self, forKey: .radiusX)
        radiusY = try c.decode(CGFloat.self, forKey: .radiusY)
        rotation = try c.decodeIfPresent(Float.self, forKey: .rotation) ?? 0
        freehandPoints = try c.decodeIfPresent([CGPoint].self, forKey: .freehandPoints) ?? []
        polarRadii = try c.decodeIfPresent([Float].self, forKey: .polarRadii) ?? Array(repeating: 0.12, count: 360)
    }

    mutating func recomputePolarLookup() {
        guard freehandPoints.count >= 3 else { return }
        var sumX: CGFloat = 0
        var sumY: CGFloat = 0
        for p in freehandPoints {
            sumX += p.x
            sumY += p.y
        }
        let cx = sumX / CGFloat(freehandPoints.count)
        let cy = sumY / CGFloat(freehandPoints.count)
        self.center = CGPoint(x: cx, y: cy)

        var maxRx: CGFloat = 0.02
        var maxRy: CGFloat = 0.02
        for p in freehandPoints {
            maxRx = max(maxRx, abs(p.x - cx))
            maxRy = max(maxRy, abs(p.y - cy))
        }
        self.radiusX = maxRx
        self.radiusY = maxRy

        var table = [Float](repeating: 0, count: 360)
        let n = freehandPoints.count
        for deg in 0..<360 {
            let rad = Float(deg) * (.pi / 180.0)
            let dirX = cos(rad)
            let dirY = sin(rad)
            var bestT: Float = 0.02

            for i in 0..<n {
                let p1 = freehandPoints[i]
                let p2 = freehandPoints[(i + 1) % n]
                let x1 = Float(p1.x - cx)
                let y1 = Float(p1.y - cy)
                let sx = Float(p2.x - p1.x)
                let sy = Float(p2.y - p1.y)

                let denom = dirX * sy - dirY * sx
                if abs(denom) < 1e-6 { continue }
                let t = (x1 * sy - y1 * sx) / denom
                let u = (x1 * dirY - y1 * dirX) / denom
                if t > 0.01 && u >= -0.02 && u <= 1.02 {
                    if t > bestT { bestT = t }
                }
            }
            table[deg] = bestT
        }

        var smoothed = table
        for deg in 0..<360 {
            var acc: Float = 0
            for k in -4...4 {
                let idx = (deg + k + 360) % 360
                acc += table[idx]
            }
            smoothed[deg] = acc / 9.0
        }
        self.polarRadii = smoothed
    }

    func boundaryRadius(dx: Float, dy: Float) -> Float {
        if kind == .circle {
            let cRot = cos(-rotation)
            let sRot = sin(-rotation)
            let rxLocal = dx * cRot - dy * sRot
            let ryLocal = dx * sRot + dy * cRot
            let ang = atan2(ryLocal, rxLocal)
            let rx = max(0.02, Float(radiusX))
            let ry = max(0.02, Float(radiusY))
            let c = cos(ang) / rx
            let s = sin(ang) / ry
            return 1.0 / max(1e-5, sqrt(c * c + s * s))
        } else {
            var deg = Int((atan2(dy, dx) * 180.0 / .pi).rounded()) % 360
            if deg < 0 { deg += 360 }
            return max(0.02, polarRadii[deg])
        }
    }

    /// Kiểm tra chạm chính xác cho cả vòng tròn lẫn đa giác vẽ tay (Ray-Casting)
    func containsNormalizedPoint(_ pt: CGPoint) -> Bool {
        if kind == .freehand && freehandPoints.count >= 3 {
            var inside = false
            var j = freehandPoints.count - 1
            for i in 0..<freehandPoints.count {
                let pi = freehandPoints[i]
                let pj = freehandPoints[j]
                if ((pi.y > pt.y) != (pj.y > pt.y)) &&
                    (pt.x < (pj.x - pi.x) * (pt.y - pi.y) / max(1e-6, pj.y - pi.y) + pi.x) {
                    inside.toggle()
                }
                j = i
            }
            if inside { return true }
        }
        let dx = Float(pt.x - center.x)
        let dy = Float(pt.y - center.y)
        let bound = boundaryRadius(dx: dx, dy: dy)
        return hypot(dx, dy) <= bound * 1.15
    }
}

/// Trạng thái vật lý tức thời (tách khỏi @Published để KHÔNG làm rebuild SwiftUI 60 lần/giây)
private struct RegionPhysicsState {
    var dispX: Float = 0
    var dispY: Float = 0
    var velX: Float = 0
    var velY: Float = 0
    var impulseX: Float = 0
    var impulseY: Float = 0
}

/// Dữ liệu điểm mốc khuôn mặt từ Apple Vision (chuẩn hóa [0, 1], gốc trên-trái)
struct FaceMotionFeature: Identifiable, Codable {
    var id = UUID()
    var faceBox: CGRect

    var leftEyeCenter: CGPoint
    var leftEyeWidth: CGFloat
    var leftEyeHeight: CGFloat
    var leftEyeAngle: Float

    var rightEyeCenter: CGPoint
    var rightEyeWidth: CGFloat
    var rightEyeHeight: CGFloat
    var rightEyeAngle: Float

    var mouthCenter: CGPoint
    var mouthWidth: CGFloat
    var mouthHeight: CGFloat
    var mouthAngle: Float
}

struct HairCluster: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var anchor: CGPoint
    var rotation: Float = 0
    var strandCount: Int = 80
    var gatherRoot: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, anchor, rotation, strandCount, gatherRoot
    }

    init(id: UUID = UUID(), anchor: CGPoint, rotation: Float = 0, strandCount: Int = 80, gatherRoot: Bool = false) {
        self.id = id
        self.anchor = anchor
        self.rotation = rotation
        self.strandCount = strandCount
        self.gatherRoot = gatherRoot
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        anchor = try c.decode(CGPoint.self, forKey: .anchor)
        rotation = try c.decodeIfPresent(Float.self, forKey: .rotation) ?? 0
        strandCount = try c.decodeIfPresent(Int.self, forKey: .strandCount) ?? 80
        gatherRoot = try c.decodeIfPresent(Bool.self, forKey: .gatherRoot) ?? false
    }
}

struct ConfettiCannon: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var anchor: CGPoint
    var angle: Float = -Float.pi * 0.5 // hướng bắn (radian, -pi/2 = bắn thẳng lên)

    enum CodingKeys: String, CodingKey {
        case id, anchor, angle
    }

    init(id: UUID = UUID(), anchor: CGPoint, angle: Float = -Float.pi * 0.5) {
        self.id = id
        self.anchor = anchor
        self.angle = angle
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        anchor = try c.decode(CGPoint.self, forKey: .anchor)
        angle = try c.decodeIfPresent(Float.self, forKey: .angle) ?? (-Float.pi * 0.5)
    }
}

struct MotionSettings: Codable {
    var driveMode: MotionDriveMode = .hybrid
    var autoPattern: MotionAutoPattern = .jogging
    var intensity: Float = 1.2       // mặc định 1.2
    var speed: Float = 1.0           // 0.25 ... 3.0
    var elasticity: Float = 0.45     // mặc định 45%
    var softness: Float = 0.60       // mặc định 60%

    // Chớp mắt
    var enableBlink: Bool = false
    var blinkInterval: Float = 2.5   // giây
    var blinkStrength: Float = 1.4   // 0.4 ... 1.6 (Rộng)

    // Mỉm cười lặp nhẹ theo chu kỳ
    var enableSmile: Bool = false
    var smileIntensity: Float = 0.45 // 0.1 ... 1.0
    var smileInterval: Float = 4.2   // giây

    // Nhịp thở nhẹ vùng cổ xuống ngực (có thể di chuyển, phóng to/thu nhỏ 4 chiều, xóa & vẽ tay)
    var enableBreathing: Bool = false
    var breathingIntensity: Float = 1.1 // 0.1 ... 1.5
    var breathingSpeed: Float = 1.1      // 0.5 ... 2.0
    var breathingCenter: CGPoint? = nil
    var breathingSize: CGSize = CGSize(width: 0.34, height: 0.24)
    var breathingDeleted: Bool = false
    var breathingFreehandPoints: [CGPoint] = []
    var breathingPolarRadii: [Float] = []

    // Xoay đầu nhẹ qua trái/phải theo chu kỳ (chỉ dịch chuyển đầu & tóc theo mask, không kéo nền)
    var enableHeadTurn: Bool = false
    var headTurnDirection: Int = 0   // 0: Trái & Phải, 1: Qua Trái, 2: Qua Phải
    var headTurnAngle: Float = 0.45  // 0.15 ... 1.0
    var headTurnSpeed: Float = 0.9   // 0.3 ... 2.0
    var headMaskPNGData: Data? = nil

    // Nhép miệng theo file giọng nói TTS
    var enableLipSync: Bool = false
    var lipSyncIntensity: Float = 1.0 // 0.4 ... 1.6
    var voiceFilename: String? = nil

    // VFX sợi tóc con màu đen bay nhẹ (nhiều cụm tóc có thể kéo & xoay, tối đa 7 cụm)
    var enableWind: Bool = false
    var windStrandCount: Int = 120   // tổng số sợi mặc định
    var windIntensity: Float = 0.65  // 0.1 ... 3.0
    var windSpeed: Float = 1.0       // 0.3 ... 2.5
    var windDirection: WindDirection = .right
    var hairClusters: [HairCluster] = [
        HairCluster(anchor: CGPoint(x: 0.32, y: 0.28), rotation: 0, strandCount: 80),
        HairCluster(anchor: CGPoint(x: 0.68, y: 0.28), rotation: 0, strandCount: 80)
    ]

    // 7 Kỹ xảo VFX phần cứng Metal (thông số mặc định theo yêu cầu)
    var vfxFog: Bool = false
    var vfxFogIntensity: Float = 0.95
    var vfxFogHeight: Float = 0.30   // 0.20 (20% dưới) ... 1.0 (Full màn hình)
    var vfxLeaves: Bool = false
    var vfxLeavesIntensity: Float = 0.30
    var vfxLeavesCount: Int = 15     // mặc định 15 lá
    var vfxSunClouds: Bool = false
    var vfxSunCloudsIntensity: Float = 0.30
    var vfxFlash: Bool = false
    var vfxFlashIntensity: Float = 0.30
    var vfxSnow: Bool = false
    var vfxSnowIntensity: Float = 0.20
    var vfxRain: Bool = false
    var vfxRainIntensity: Float = 0.20
    var vfxFireworks: Bool = false
    var vfxFireworksIntensity: Float = 0.85
    var confettiCannons: [ConfettiCannon] = [
        ConfettiCannon(anchor: CGPoint(x: 0.14, y: 0.92), angle: -1.22),
        ConfettiCannon(anchor: CGPoint(x: 0.86, y: 0.92), angle: -1.92)
    ]

    var exportDuration: Double = 6.0 // giây

    enum CodingKeys: String, CodingKey {
        case driveMode, autoPattern, intensity, speed, elasticity, softness
        case enableBlink, blinkInterval, blinkStrength
        case enableSmile, smileIntensity, smileInterval
        case enableBreathing, breathingIntensity, breathingSpeed, breathingCenter, breathingSize
        case breathingDeleted, breathingFreehandPoints, breathingPolarRadii
        case enableHeadTurn, headTurnDirection, headTurnAngle, headTurnSpeed, headMaskPNGData
        case enableLipSync, lipSyncIntensity, voiceFilename
        case enableWind, windStrandCount, windIntensity, windSpeed, windDirection
        case leftHairAnchor, rightHairAnchor, leftHairRotation, rightHairRotation
        case hairClusters
        case vfxFog, vfxFogIntensity, vfxFogHeight
        case vfxLeaves, vfxLeavesIntensity, vfxLeavesCount
        case vfxSunClouds, vfxSunCloudsIntensity
        case vfxFlash, vfxFlashIntensity
        case vfxSnow, vfxSnowIntensity
        case vfxRain, vfxRainIntensity
        case vfxFireworks, vfxFireworksIntensity, confettiCannons
        case vfxIntensity
        case exportDuration
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        driveMode = try c.decodeIfPresent(MotionDriveMode.self, forKey: .driveMode) ?? .hybrid
        autoPattern = try c.decodeIfPresent(MotionAutoPattern.self, forKey: .autoPattern) ?? .jogging
        intensity = try c.decodeIfPresent(Float.self, forKey: .intensity) ?? 1.2
        speed = try c.decodeIfPresent(Float.self, forKey: .speed) ?? 1.0
        elasticity = try c.decodeIfPresent(Float.self, forKey: .elasticity) ?? 0.45
        softness = try c.decodeIfPresent(Float.self, forKey: .softness) ?? 0.60
        enableBlink = try c.decodeIfPresent(Bool.self, forKey: .enableBlink) ?? false
        blinkInterval = try c.decodeIfPresent(Float.self, forKey: .blinkInterval) ?? 2.5
        blinkStrength = try c.decodeIfPresent(Float.self, forKey: .blinkStrength) ?? 1.4
        enableSmile = try c.decodeIfPresent(Bool.self, forKey: .enableSmile) ?? false
        smileIntensity = try c.decodeIfPresent(Float.self, forKey: .smileIntensity) ?? 0.45
        smileInterval = try c.decodeIfPresent(Float.self, forKey: .smileInterval) ?? 4.2
        enableBreathing = try c.decodeIfPresent(Bool.self, forKey: .enableBreathing) ?? false
        breathingIntensity = try c.decodeIfPresent(Float.self, forKey: .breathingIntensity) ?? 1.1
        breathingSpeed = try c.decodeIfPresent(Float.self, forKey: .breathingSpeed) ?? 1.1
        breathingCenter = try c.decodeIfPresent(CGPoint.self, forKey: .breathingCenter)
        breathingSize = try c.decodeIfPresent(CGSize.self, forKey: .breathingSize) ?? CGSize(width: 0.34, height: 0.24)
        breathingDeleted = try c.decodeIfPresent(Bool.self, forKey: .breathingDeleted) ?? false
        breathingFreehandPoints = try c.decodeIfPresent([CGPoint].self, forKey: .breathingFreehandPoints) ?? []
        breathingPolarRadii = try c.decodeIfPresent([Float].self, forKey: .breathingPolarRadii) ?? []
        enableHeadTurn = try c.decodeIfPresent(Bool.self, forKey: .enableHeadTurn) ?? false
        headTurnDirection = try c.decodeIfPresent(Int.self, forKey: .headTurnDirection) ?? 0
        headTurnAngle = try c.decodeIfPresent(Float.self, forKey: .headTurnAngle) ?? 0.45
        headTurnSpeed = try c.decodeIfPresent(Float.self, forKey: .headTurnSpeed) ?? 0.9
        headMaskPNGData = try c.decodeIfPresent(Data.self, forKey: .headMaskPNGData)
        enableLipSync = try c.decodeIfPresent(Bool.self, forKey: .enableLipSync) ?? false
        lipSyncIntensity = try c.decodeIfPresent(Float.self, forKey: .lipSyncIntensity) ?? 1.0
        voiceFilename = try c.decodeIfPresent(String.self, forKey: .voiceFilename)
        enableWind = try c.decodeIfPresent(Bool.self, forKey: .enableWind) ?? false
        windStrandCount = try c.decodeIfPresent(Int.self, forKey: .windStrandCount) ?? 120
        windIntensity = try c.decodeIfPresent(Float.self, forKey: .windIntensity) ?? 0.65
        windSpeed = try c.decodeIfPresent(Float.self, forKey: .windSpeed) ?? 1.0
        windDirection = try c.decodeIfPresent(WindDirection.self, forKey: .windDirection) ?? .right

        if let clusters = try c.decodeIfPresent([HairCluster].self, forKey: .hairClusters), !clusters.isEmpty {
            hairClusters = clusters
        } else {
            let la = try c.decodeIfPresent(CGPoint.self, forKey: .leftHairAnchor) ?? CGPoint(x: 0.32, y: 0.28)
            let ra = try c.decodeIfPresent(CGPoint.self, forKey: .rightHairAnchor) ?? CGPoint(x: 0.68, y: 0.28)
            let lr = try c.decodeIfPresent(Float.self, forKey: .leftHairRotation) ?? 0
            let rr = try c.decodeIfPresent(Float.self, forKey: .rightHairRotation) ?? 0
            hairClusters = [
                HairCluster(anchor: la, rotation: lr, strandCount: 80),
                HairCluster(anchor: ra, rotation: rr, strandCount: 80)
            ]
        }

        let legacyInt = try c.decodeIfPresent(Float.self, forKey: .vfxIntensity) ?? 0.30
        vfxFog = try c.decodeIfPresent(Bool.self, forKey: .vfxFog) ?? false
        vfxFogIntensity = try c.decodeIfPresent(Float.self, forKey: .vfxFogIntensity) ?? 0.95
        vfxFogHeight = try c.decodeIfPresent(Float.self, forKey: .vfxFogHeight) ?? 0.30
        vfxLeaves = try c.decodeIfPresent(Bool.self, forKey: .vfxLeaves) ?? false
        vfxLeavesIntensity = try c.decodeIfPresent(Float.self, forKey: .vfxLeavesIntensity) ?? 0.30
        vfxLeavesCount = try c.decodeIfPresent(Int.self, forKey: .vfxLeavesCount) ?? 15
        vfxSunClouds = try c.decodeIfPresent(Bool.self, forKey: .vfxSunClouds) ?? false
        vfxSunCloudsIntensity = try c.decodeIfPresent(Float.self, forKey: .vfxSunCloudsIntensity) ?? 0.30
        vfxFlash = try c.decodeIfPresent(Bool.self, forKey: .vfxFlash) ?? false
        vfxFlashIntensity = try c.decodeIfPresent(Float.self, forKey: .vfxFlashIntensity) ?? 0.30
        vfxSnow = try c.decodeIfPresent(Bool.self, forKey: .vfxSnow) ?? false
        vfxSnowIntensity = try c.decodeIfPresent(Float.self, forKey: .vfxSnowIntensity) ?? 0.20
        vfxRain = try c.decodeIfPresent(Bool.self, forKey: .vfxRain) ?? false
        vfxRainIntensity = try c.decodeIfPresent(Float.self, forKey: .vfxRainIntensity) ?? 0.20
        vfxFireworks = try c.decodeIfPresent(Bool.self, forKey: .vfxFireworks) ?? false
        vfxFireworksIntensity = try c.decodeIfPresent(Float.self, forKey: .vfxFireworksIntensity) ?? 0.85
        if let loadedCannons = try c.decodeIfPresent([ConfettiCannon].self, forKey: .confettiCannons), !loadedCannons.isEmpty {
            confettiCannons = loadedCannons
        }
        _ = legacyInt
        exportDuration = try c.decodeIfPresent(Double.self, forKey: .exportDuration) ?? 6.0
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(driveMode, forKey: .driveMode)
        try c.encode(autoPattern, forKey: .autoPattern)
        try c.encode(intensity, forKey: .intensity)
        try c.encode(speed, forKey: .speed)
        try c.encode(elasticity, forKey: .elasticity)
        try c.encode(softness, forKey: .softness)
        try c.encode(enableBlink, forKey: .enableBlink)
        try c.encode(blinkInterval, forKey: .blinkInterval)
        try c.encode(blinkStrength, forKey: .blinkStrength)
        try c.encode(enableSmile, forKey: .enableSmile)
        try c.encode(smileIntensity, forKey: .smileIntensity)
        try c.encode(smileInterval, forKey: .smileInterval)
        try c.encode(enableBreathing, forKey: .enableBreathing)
        try c.encode(breathingIntensity, forKey: .breathingIntensity)
        try c.encode(breathingSpeed, forKey: .breathingSpeed)
        try c.encodeIfPresent(breathingCenter, forKey: .breathingCenter)
        try c.encode(breathingSize, forKey: .breathingSize)
        try c.encode(breathingDeleted, forKey: .breathingDeleted)
        try c.encode(breathingFreehandPoints, forKey: .breathingFreehandPoints)
        try c.encode(breathingPolarRadii, forKey: .breathingPolarRadii)
        try c.encode(enableHeadTurn, forKey: .enableHeadTurn)
        try c.encode(headTurnDirection, forKey: .headTurnDirection)
        try c.encode(headTurnAngle, forKey: .headTurnAngle)
        try c.encode(headTurnSpeed, forKey: .headTurnSpeed)
        try c.encodeIfPresent(headMaskPNGData, forKey: .headMaskPNGData)
        try c.encode(enableLipSync, forKey: .enableLipSync)
        try c.encode(lipSyncIntensity, forKey: .lipSyncIntensity)
        try c.encodeIfPresent(voiceFilename, forKey: .voiceFilename)
        try c.encode(enableWind, forKey: .enableWind)
        try c.encode(windStrandCount, forKey: .windStrandCount)
        try c.encode(windIntensity, forKey: .windIntensity)
        try c.encode(windSpeed, forKey: .windSpeed)
        try c.encode(windDirection, forKey: .windDirection)
        try c.encode(hairClusters, forKey: .hairClusters)
        try c.encode(vfxFog, forKey: .vfxFog)
        try c.encode(vfxFogIntensity, forKey: .vfxFogIntensity)
        try c.encode(vfxFogHeight, forKey: .vfxFogHeight)
        try c.encode(vfxLeaves, forKey: .vfxLeaves)
        try c.encode(vfxLeavesIntensity, forKey: .vfxLeavesIntensity)
        try c.encode(vfxLeavesCount, forKey: .vfxLeavesCount)
        try c.encode(vfxSunClouds, forKey: .vfxSunClouds)
        try c.encode(vfxSunCloudsIntensity, forKey: .vfxSunCloudsIntensity)
        try c.encode(vfxFlash, forKey: .vfxFlash)
        try c.encode(vfxFlashIntensity, forKey: .vfxFlashIntensity)
        try c.encode(vfxSnow, forKey: .vfxSnow)
        try c.encode(vfxSnowIntensity, forKey: .vfxSnowIntensity)
        try c.encode(vfxRain, forKey: .vfxRain)
        try c.encode(vfxRainIntensity, forKey: .vfxRainIntensity)
        try c.encode(vfxFireworks, forKey: .vfxFireworks)
        try c.encode(vfxFireworksIntensity, forKey: .vfxFireworksIntensity)
        try c.encode(confettiCannons, forKey: .confettiCannons)
        try c.encode(exportDuration, forKey: .exportDuration)
    }
}

// MARK: - Lưu trữ cấu hình Motion cho từng ảnh (ẩn trong .vault_data/.motion_presets)

struct MotionPresetData: Codable {
    var version: Int = 2
    var regions: [MotionRegion]
    var settings: MotionSettings
    var faces: [FaceMotionFeature]
    var updatedAt: Date = Date()
}

enum MotionPresetStore {
    private static var presetsDirectoryURL: URL {
        DataManager.secureDataDirectoryURL.appendingPathComponent(".motion_presets", isDirectory: true)
    }

    private static var presetCacheLock = NSLock()
    private static var cachedExistingKeys: Set<String>?

    private static func safeKey(for imageURL: URL) -> String {
        let baseStd = DataManager.secureDataDirectoryURL.standardizedFileURL.path
        let imgStd = imageURL.standardizedFileURL.path
        let keySource: String
        if imgStd.hasPrefix(baseStd + "/") {
            keySource = String(imgStd.dropFirst(baseStd.count + 1))
        } else {
            keySource = imageURL.lastPathComponent
        }
        return Data(keySource.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func presetURL(for imageURL: URL) -> URL {
        presetsDirectoryURL.appendingPathComponent("\(safeKey(for: imageURL)).motion.json")
    }

    private static func ensureCacheLoaded() -> Set<String> {
        if let existing = cachedExistingKeys {
            return existing
        }
        let dir = presetsDirectoryURL
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        var keys = Set<String>()
        for f in files where f.hasSuffix(".motion.json") {
            keys.insert(String(f.dropLast(".motion.json".count)))
        }
        cachedExistingKeys = keys
        return keys
    }

    static func hasPreset(for imageURL: URL) -> Bool {
        let key = safeKey(for: imageURL)
        presetCacheLock.lock()
        defer { presetCacheLock.unlock() }
        return ensureCacheLoaded().contains(key)
    }

    static func load(for imageURL: URL) -> MotionPresetData? {
        let url = presetURL(for: imageURL)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(MotionPresetData.self, from: data)
    }

    @discardableResult
    static func save(_ preset: MotionPresetData, for imageURL: URL) -> Bool {
        let fm = FileManager.default
        let dir = presetsDirectoryURL
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let url = presetURL(for: imageURL)
        guard let data = try? JSONEncoder().encode(preset) else { return false }
        do {
            try data.write(to: url, options: .atomic)
            let key = safeKey(for: imageURL)
            presetCacheLock.lock()
            var keys = ensureCacheLoaded()
            keys.insert(key)
            cachedExistingKeys = keys
            presetCacheLock.unlock()
            return true
        } catch {
            return false
        }
    }

    static func deletePreset(for imageURL: URL) {
        try? FileManager.default.removeItem(at: presetURL(for: imageURL))
        let key = safeKey(for: imageURL)
        presetCacheLock.lock()
        var keys = ensureCacheLoaded()
        keys.remove(key)
        cachedExistingKeys = keys
        presetCacheLock.unlock()
    }
}

// MARK: - Metal Uniforms

struct MotionRegionGPU {
    var center: SIMD2<Float>
    var radius: SIMD2<Float>
    var disp: SIMD2<Float>
    var rotation: Float
    var softness: Float
    var isFreehand: Float
    var regionIndex: Int32
}

struct FaceMotionGPU {
    var leftEyeCenter: SIMD2<Float>
    var leftEyeSize: SIMD2<Float>
    var rightEyeCenter: SIMD2<Float>
    var rightEyeSize: SIMD2<Float>
    var mouthCenter: SIMD2<Float>
    var mouthSize: SIMD2<Float>
    var chestCenter: SIMD2<Float>
    var chestSize: SIMD2<Float>
    var leftEyeAngle: Float
    var rightEyeAngle: Float
    var mouthAngle: Float
    var blinkAmount: Float
    var smileAmount: Float
    var breathAmount: Float
    var headTurnAmount: Float = 0
    var mouthOpenAmount: Float = 0
}

struct HairStrandGPU {
    var root: SIMD2<Float>
    var length: Float
    var baseAngle: Float
    var phase: Float
    var thickness: Float
    var curl: Float
    var spread: Float
    var opacity: Float
    var padding: Float = 0
}

struct ConfettiCannonGPU {
    var origin: SIMD2<Float>
    var angle: Float
    var delay: Float
}

struct MotionFrameUniforms {
    var imageSize: SIMD2<Float>
    var regionCount: Int32
    var faceCount: Int32
    var windTime: Float
    var windAmount: Float
    var windDir: Float
    var vfxTime: Float
    var hairColor: SIMD4<Float>
    var vfxFlags: SIMD4<Float>  // x: fogInt, y: sunInt, z: flashInt, w: snowInt
    var vfxExtra: SIMD4<Float>  // x: rainInt, y: leavesInt, z: fogHeight (0.2..1.0), w: 0
}

// MARK: - Metal Shader Source (Pass 1: Warp + Blink/Smile/Breath, Pass 2: Instanced 200 Hair Strands)

private let motionMetalShaderSource = """
#include <metal_stdlib>
using namespace metal;

struct MotionRegionGPU {
    float2 center;
    float2 radius;
    float2 disp;
    float rotation;
    float softness;
    float isFreehand;
    int regionIndex;
};

struct FaceMotionGPU {
    float2 leftEyeCenter;
    float2 leftEyeSize;
    float2 rightEyeCenter;
    float2 rightEyeSize;
    float2 mouthCenter;
    float2 mouthSize;
    float2 chestCenter;
    float2 chestSize;
    float leftEyeAngle;
    float rightEyeAngle;
    float mouthAngle;
    float blinkAmount;
    float smileAmount;
    float breathAmount;
    float headTurnAmount;
    float mouthOpenAmount;
};

struct HairStrandGPU {
    float2 root;
    float length;
    float baseAngle;
    float phase;
    float thickness;
    float curl;
    float spread;
    float opacity;
    float padding;
};

struct ConfettiCannonGPU {
    float2 origin;
    float angle;
    float delay;
};

struct MotionFrameUniforms {
    float2 imageSize;
    int regionCount;
    int faceCount;
    float windTime;
    float windAmount;
    float windDir;
    float vfxTime;
    float4 hairColor;
    float4 vfxFlags; // x: fogInt, y: sunInt, z: flashInt, w: snowInt
    float4 vfxExtra; // x: rainInt, y: leavesInt
};

struct VertexOut {
    float4 position [[position]];
    float2 texCoord;
};

struct HairVertexOut {
    float4 position [[position]];
    float2 strandUV; // x: dọc chiều dài [0..1], y: ngang [-1..1]
    float opacity;
};

struct LeafVertexOut {
    float4 position [[position]];
    float2 leafUV;   // [-1..1]
    float3 tint;
    float opacity;
};

struct SmokeVertexOut {
    float4 position [[position]];
    float2 puffUV;   // [-1..1]
    float seed;
    float opacity;
};

vertex VertexOut motionVertexShader(uint vid [[vertex_id]]) {
    float2 positions[4] = {
        float2(-1.0, -1.0),
        float2( 1.0, -1.0),
        float2(-1.0,  1.0),
        float2( 1.0,  1.0)
    };
    float2 texCoords[4] = {
        float2(0.0, 1.0),
        float2(1.0, 1.0),
        float2(0.0, 0.0),
        float2(1.0, 0.0)
    };
    VertexOut out;
    out.position = float4(positions[vid], 0.0, 1.0);
    out.texCoord = texCoords[vid];
    return out;
}

inline float2 rotate2D(float2 v, float angle) {
    float c = cos(angle);
    float s = sin(angle);
    return float2(v.x * c - v.y * s, v.x * s + v.y * c);
}

inline float samplePolarRadius(constant float *polarTable, int regionIdx, float2 d) {
    float ang = atan2(d.y, d.x);
    float degF = ang * 57.2957795;
    if (degF < 0.0) degF += 360.0;
    int i0 = int(floor(degF)) % 360;
    int i1 = (i0 + 1) % 360;
    float frac = degF - floor(degF);
    int base = regionIdx * 360;
    return mix(polarTable[base + i0], polarTable[base + i1], frac);
}

inline float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

inline float noise2D(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    float a = hash21(i);
    float b = hash21(i + float2(1.0, 0.0));
    float c = hash21(i + float2(0.0, 1.0));
    float d = hash21(i + float2(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

inline float fbmNoise(float2 p) {
    float v = 0.0;
    float amp = 0.5;
    for (int i = 0; i < 4; i++) {
        v += amp * noise2D(p);
        p = p * 2.03 + float2(17.1, 31.7);
        amp *= 0.5;
    }
    return v;
}

fragment float4 motionFragmentShader(
    VertexOut in [[stage_in]],
    texture2d<float> sourceTexture [[texture(0)]],
    texture2d<float> headMaskTexture [[texture(1)]],
    constant MotionFrameUniforms &uniforms [[buffer(0)]],
    constant MotionRegionGPU *regions [[buffer(1)]],
    constant float *polarTable [[buffer(2)]],
    constant FaceMotionGPU *faces [[buffer(3)]]
) {
    constexpr sampler texSampler(mag_filter::linear, min_filter::linear, address::clamp_to_edge);

    float2 uv = in.texCoord;
    float2 totalOffset = float2(0.0);
    float aspect = uniforms.imageSize.x / max(1.0, uniforms.imageSize.y);

    // 1. Vùng đàn hồi (hỗ trợ xoay vòng tròn chính xác)
    for (int i = 0; i < uniforms.regionCount; i++) {
        MotionRegionGPU r = regions[i];
        float2 d = uv - r.center;
        float rNorm = 1.0;

        if (r.isFreehand > 0.5) {
            float dist = length(d);
            float bound = max(0.02, samplePolarRadius(polarTable, r.regionIndex, d));
            rNorm = clamp(dist / bound, 0.0, 1.0);
        } else {
            float2 dAspect = float2(d.x * aspect, d.y);
            float2 dRot = rotate2D(dAspect, -r.rotation);
            float2 rAspect = max(float2(0.02), float2(r.radius.x * aspect, r.radius.y));
            rNorm = clamp(length(dRot / rAspect), 0.0, 1.0);
        }

        if (rNorm < 1.0) {
            float s = r.softness * 1.5 + 0.5;
            float p = s * s + 0.75;
            float w = 1.0 - pow(rNorm, p);
            totalOffset += w * r.disp;
        }
    }

    float2 sampleUV = uv - totalOffset;

    // 2. Nhịp thở nhẹ tự nhiên từ vùng cổ xuống ngực (hỗ trợ cả hình elip 4 chiều & vùng vẽ tay tự do)
    for (int f = 0; f < uniforms.faceCount; f++) {
        FaceMotionGPU face = faces[f];
        if (face.breathAmount > 0.002) {
            float2 dc = sampleUV - face.chestCenter;
            float dist2 = 1.0;
            float normX = 0.0;
            if (face.chestSize.x < 0.0) {
                // Vùng thở vẽ tay tự do (lưu ở slot 16 của polarTable)
                float dist = length(dc);
                float bound = max(0.02, samplePolarRadius(polarTable, 16, dc));
                float rNorm = clamp(dist / bound, 0.0, 1.0);
                dist2 = rNorm * rNorm;
                normX = dc.x / bound;
            } else {
                float2 halfAxis = max(float2(0.04), face.chestSize * 0.5);
                float2 cNorm = dc / halfAxis;
                dist2 = dot(cNorm, cNorm);
                normX = cNorm.x;
            }
            if (dist2 < 1.0) {
                float w = pow(1.0 - dist2, 1.8);
                // Hít vào: nâng nhẹ lên trên & nở nhẹ vùng ngực
                float liftY = -0.011 * face.breathAmount * w;
                float expandX = normX * 0.005 * face.breathAmount * w;
                sampleUV -= float2(expandX, liftY);
            }
        }
    }

    // 2b. Tách lớp Đầu & Tóc theo headMaskTexture để nghiêng đầu KHÔNG kéo nền
    bool hasHeadTurn = false;
    float2 headRotUV = sampleUV;
    float headAlpha = 0.0;
    float2 headPivot = float2(0.5, 0.35);
    float headTurnVal = 0.0;
    if (uniforms.faceCount > 0 && abs(faces[0].headTurnAmount) > 0.0005) {
        FaceMotionGPU f0 = faces[0];
        hasHeadTurn = true;
        headTurnVal = f0.headTurnAmount;
        float eyeSpan = max(0.06, length(f0.leftEyeCenter - f0.rightEyeCenter));
        headPivot = float2(
            (f0.leftEyeCenter.x + f0.rightEyeCenter.x) * 0.5,
            min(0.95, f0.mouthCenter.y + eyeSpan * 0.72)
        );
        // Xoay quanh khớp cổ & hơi nghiêng nhẹ
        float2 d = sampleUV - headPivot;
        d.x *= aspect;
        float2 rotated = rotate2D(d, -headTurnVal);
        rotated.x -= headTurnVal * 0.042;
        rotated.x /= aspect;
        headRotUV = headPivot + rotated;

        float mRot = headMaskTexture.sample(texSampler, clamp(headRotUV, float2(0.001), float2(0.999))).r;
        headAlpha = smoothstep(0.14, 0.76, mRot);
    }

    // 3. Chớp mắt (loại bỏ hoàn toàn đốm đen chân mày) & Mỉm cười lặp nhẹ & Nhép miệng TTS
    // Áp dụng lên headRotUV (nếu đang nghiêng đầu) và sampleUV (nếu không nghiêng đầu)
    float2 faceWorkUV = hasHeadTurn ? headRotUV : sampleUV;
    for (int f = 0; f < uniforms.faceCount; f++) {
        FaceMotionGPU face = faces[f];

        if (face.blinkAmount > 0.005) {
            for (int e = 0; e < 2; e++) {
                float2 eCenter = (e == 0) ? face.leftEyeCenter : face.rightEyeCenter;
                float2 eSize = (e == 0) ? face.leftEyeSize : face.rightEyeSize;
                float eAngle = (e == 0) ? face.leftEyeAngle : face.rightEyeAngle;

                float rx = max(0.013, eSize.x * aspect * 0.80);
                float ry = max(0.009, eSize.y * 1.25);

                // Dịch tâm vùng kéo hơi xuống dưới để tuyệt đối không kéo chân mày
                float2 d = faceWorkUV - eCenter;
                d.x *= aspect;
                float2 local = rotate2D(d, -eAngle);
                local.y -= ry * 0.08;

                float nx = local.x / rx;
                float ny = local.y / ry;
                float dist2 = nx * nx + ny * ny;

                if (dist2 < 1.0) {
                    // Tắt cực nhanh ở phía trên (ny < -0.2) để bảo vệ chân mày 100%
                    float browGuard = smoothstep(-0.78, -0.18, ny);
                    float falloff = pow(1.0 - dist2, 1.35) * browGuard;
                    float blink = face.blinkAmount;
                    float pull = (ny < 0.08)
                        ? ((0.16 - ny) * ry * 1.05 * blink)
                        : (-ny * ry * 0.28 * blink);
                    float2 localShift = float2(0.0, pull * falloff);
                    float2 worldShift = rotate2D(localShift, eAngle);
                    worldShift.x /= aspect;
                    faceWorkUV -= worldShift;
                }
            }
        }

        if (face.smileAmount > 0.005) {
            float2 d = faceWorkUV - face.mouthCenter;
            d.x *= aspect;
            float2 local = rotate2D(d, -face.mouthAngle);

            float mx = max(0.025, face.mouthSize.x * aspect * 1.25);
            float my = max(0.020, face.mouthSize.y * 3.0);

            float nx = local.x / mx;
            float ny = local.y / my;
            float dist2 = nx * nx + ny * ny;

            if (dist2 < 1.0) {
                float radial = pow(1.0 - dist2, 1.6);
                float cornerFactor = smoothstep(0.22, 0.88, abs(nx));
                float liftY = -my * 0.24 * face.smileAmount * cornerFactor * radial;
                float widenX = sign(nx) * mx * 0.06 * face.smileAmount * cornerFactor * radial;

                float2 localShift = float2(widenX, liftY);
                float2 worldShift = rotate2D(localShift, face.mouthAngle);
                worldShift.x /= aspect;
                faceWorkUV -= worldShift;
            }
        }

        if (face.mouthOpenAmount > 0.005) {
            float2 d = faceWorkUV - face.mouthCenter;
            d.x *= aspect;
            float2 local = rotate2D(d, -face.mouthAngle);

            float mx = max(0.022, face.mouthSize.x * aspect * 1.10);
            float my = max(0.016, face.mouthSize.y * 2.55);

            float nx = local.x / mx;
            float ny = local.y / my;
            float dist2 = nx * nx + ny * ny;

            if (dist2 < 1.0) {
                float radial = pow(1.0 - dist2, 1.45);
                float openAmt = face.mouthOpenAmount;
                // Môi dưới & cằm hạ xuống rõ hơn, môi trên nhích nhẹ
                float jawPull = (ny >= 0.0)
                    ? (-my * 0.52 * openAmt * radial)
                    : (my * 0.14 * openAmt * radial);
                float2 localShift = float2(0.0, jawPull);
                float2 worldShift = rotate2D(localShift, face.mouthAngle);
                worldShift.x /= aspect;
                faceWorkUV -= worldShift;
            }
        }
    }

    float4 baseCol;
    if (hasHeadTurn) {
        // Lớp nền giữ nguyên không bị kéo méo; nếu lộ phần viền cũ do đầu nghiêng đi -> lấy màu nền sạch kế bên
        float mOrig = headMaskTexture.sample(texSampler, clamp(sampleUV, float2(0.001), float2(0.999))).r;
        float2 bgUV = sampleUV;
        if (mOrig > 0.25 && headAlpha < 0.90) {
            float2 outDir = sampleUV - headPivot;
            float len = max(0.001, length(outDir));
            outDir /= len;
            for (int step = 1; step <= 4; step++) {
                float2 cand = clamp(sampleUV + outDir * (0.012 * float(step)), float2(0.001), float2(0.999));
                float cm = headMaskTexture.sample(texSampler, cand).r;
                if (cm < 0.20) {
                    bgUV = cand;
                    break;
                }
                bgUV = cand;
            }
        }
        float4 bgCol = sourceTexture.sample(texSampler, clamp(bgUV, float2(0.001), float2(0.999)));
        float4 headCol = sourceTexture.sample(texSampler, clamp(faceWorkUV, float2(0.001), float2(0.999)));
        baseCol = mix(bgCol, headCol, headAlpha);
    } else {
        baseCol = sourceTexture.sample(texSampler, clamp(faceWorkUV, float2(0.001), float2(0.999)));
    }
    float3 rgb = baseCol.rgb;
    float vt = uniforms.vfxTime;

    // 4. VFX: Nắng chiếu xuống khi mây bay qua & hết nắng lặp lại
    if (uniforms.vfxFlags.y > 0.001) {
        float sunInt = uniforms.vfxFlags.y;
        float cloudCycle = sin(vt * 0.9 - uv.x * 1.4) * 0.5 + 0.5;
        float sunOpen = smoothstep(0.25, 0.80, cloudCycle);
        float2 sunOrigin = float2(0.18, -0.08);
        float2 toSun = uv - sunOrigin;
        float rayAng = atan2(toSun.y, toSun.x);
        float rays = pow(0.5 + 0.5 * sin(rayAng * 14.0 + vt * 0.5), 2.5) * 0.65
                   + pow(0.5 + 0.5 * cos(rayAng * 23.0 - vt * 0.3), 3.0) * 0.35;
        float distFade = (1.0 - smoothstep(0.15, 1.15, length(toSun))) * (1.0 - smoothstep(0.55, 1.0, uv.y));
        float3 sunGlow = float3(1.0, 0.90, 0.68) * (rays * distFade * sunOpen * 0.42 * sunInt);
        float cloudShade = mix(0.86, 1.06, sunOpen);
        rgb = clamp(rgb * cloudShade + sunGlow, 0.0, 1.0);
    }

    // 5. VFX: Luồng khói cuộn mảnh nền (không phủ mờ đều, giữ ảnh gốc sắc nét ở khoảng trống)
    if (uniforms.vfxFlags.x > 0.001) {
        float fogInt = uniforms.vfxFlags.x;
        float fogH = clamp(uniforms.vfxExtra.z, 0.18, 1.0);
        float2 stUV = float2(uv.x * aspect, uv.y);

        float2 q = float2(
            fbmNoise(stUV * 1.8 + float2(-vt * 0.42, vt * 0.10)),
            fbmNoise(stUV * 1.8 + float2(-vt * 0.34, -vt * 0.12) + float2(5.2, 1.3))
        );
        float plume = fbmNoise(stUV * 2.4 + q * 1.7 + float2(-vt * 0.55, vt * 0.06));
        float wisps = smoothstep(0.48, 0.86, plume);

        float heightMask = 1.0;
        if (fogH < 0.96) {
            float topBoundary = 1.0 - fogH;
            heightMask = smoothstep(topBoundary - 0.08, min(0.99, topBoundary + 0.14), uv.y);
        }

        float wispAlpha = clamp(wisps * heightMask * 0.55 * fogInt, 0.0, 0.72);
        rgb = mix(rgb, float3(0.92, 0.95, 0.99), wispAlpha);
    }

    // 6. VFX: Mưa rơi điện ảnh có chiều sâu (tham khảo clip 3: tia mưa sắc nét + lớp mờ tiền cảnh + sương mưa)
    if (uniforms.vfxExtra.x > 0.001) {
        float rainInt = uniforms.vfxExtra.x;
        float rainSum = 0.0;
        // 3 tầng chiều sâu: tiền cảnh mờ to nhanh -> trung cảnh sắc nét ánh bạc -> hậu cảnh mưa bụi
        for (int layer = 0; layer < 3; layer++) {
            float scaleX = (layer == 0) ? 14.0 : ((layer == 1) ? 34.0 : 58.0);
            float scaleY = (layer == 0) ? 2.6 : ((layer == 1) ? 5.2 : 9.0);
            float spd = (layer == 0) ? 5.6 : ((layer == 1) ? 4.2 : 2.9);
            float widthPow = (layer == 0) ? 9.0 : ((layer == 1) ? 26.0 : 34.0);
            float thresh = (layer == 0) ? 0.86 : ((layer == 1) ? 0.74 : 0.70);

            float2 rUV = float2(uv.x * aspect + uv.y * 0.07, uv.y);
            rUV.x *= scaleX;
            rUV.y *= scaleY;
            rUV.y -= vt * spd;
            float2 cell = floor(rUV);
            float2 f = fract(rUV);
            float rnd = hash21(cell + float(layer) * 23.0);
            if (rnd > thresh) {
                float xOff = fract(rnd * 13.7) * 0.65 + 0.175;
                float lenTop = 0.10 + fract(rnd * 7.3) * 0.20;
                float lenBot = 0.70 + fract(rnd * 11.1) * 0.25;
                float streak = exp(-pow((f.x - xOff) * widthPow, 2.0))
                             * smoothstep(0.0, lenTop, f.y)
                             * (1.0 - smoothstep(lenBot, 1.0, f.y));
                float weight = (layer == 0) ? 0.35 : ((layer == 1) ? 0.68 : 0.30);
                rainSum += streak * weight;
            }
        }
        // Tạo nhẹ không khí mưa trầm dịu + tia mưa ánh bạc
        rgb = mix(rgb, rgb * float3(0.92, 0.95, 1.0), clamp(0.18 * rainInt, 0.0, 0.30));
        rgb = clamp(rgb + float3(0.84, 0.91, 1.0) * (rainSum * rainInt * 0.72), 0.0, 1.0);
    }

    // 7. VFX: Tuyết rơi dày thực tế có bokeh tiền cảnh (tham khảo clip 1)
    if (uniforms.vfxFlags.w > 0.001) {
        float snowInt = uniforms.vfxFlags.w;
        float snowSum = 0.0;
        // Tầng 0: Bông tuyết bokeh to mờ sát ống kính; Tầng 1-3: Tuyết dày bay xiên theo gió
        for (int layer = 0; layer < 4; layer++) {
            float scale = (layer == 0) ? 4.2 : ((layer == 1) ? 11.0 : ((layer == 2) ? 20.0 : 34.0));
            float spd = (layer == 0) ? 1.15 : ((layer == 1) ? 0.85 : ((layer == 2) ? 0.62 : 0.42));
            float wind = (layer == 0) ? 0.35 : 0.22;

            float2 sUV = float2(uv.x * aspect, uv.y) * scale;
            sUV.y -= vt * spd;
            sUV.x -= vt * wind * scale * 0.12;
            sUV.x += sin(vt * (0.8 + float(layer) * 0.35) + floor(sUV.y) * 0.7) * 0.42;

            float2 cell = floor(sUV);
            float2 f = fract(sUV) - 0.5;
            float rnd = hash21(cell + float(layer) * 41.0);
            float thresh = (layer == 0) ? 0.88 : ((layer == 1) ? 0.74 : 0.64);
            if (rnd > thresh) {
                float2 jitter = float2(fract(rnd * 17.3) - 0.5, fract(rnd * 31.1) - 0.5) * 0.46;
                float d = length(f - jitter);
                float radius = (layer == 0) ? 0.26 : ((layer == 1) ? 0.15 : ((layer == 2) ? 0.12 : 0.09));
                float softEdge = (layer == 0) ? 0.02 : radius * 0.25;
                float flake = 1.0 - smoothstep(softEdge, radius, d);
                float alpha = (layer == 0) ? 0.40 : ((layer == 1) ? 0.82 : ((layer == 2) ? 0.68 : 0.48));
                snowSum += flake * alpha;
            }
        }
        // Sương lạnh nhẹ mùa đông + tuyết trắng dày
        rgb = mix(rgb, float3(0.92, 0.95, 0.99), clamp(0.14 * snowInt, 0.0, 0.24));
        rgb = clamp(rgb + float3(0.96, 0.98, 1.0) * (snowSum * snowInt * 0.78), 0.0, 1.0);
    }

    // 8. VFX: Phóng viên chụp hình nhá đèn flash liên tục từ nhiều góc
    if (uniforms.vfxFlags.z > 0.001) {
        float flashInt = uniforms.vfxFlags.z;
        float flashGlow = 0.0;
        for (int k = 0; k < 3; k++) {
            float period = (k == 0) ? 1.75 : ((k == 1) ? 2.35 : 3.10);
            float phase = fmod(vt + float(k) * 0.62, period);
            float pulse = exp(-phase * 18.0) * step(phase, 0.24);
            if (pulse > 0.01) {
                float2 fPos = (k == 0) ? float2(0.14, 0.62) : ((k == 1) ? float2(0.86, 0.52) : float2(0.26, 0.84));
                float2 df = float2((uv.x - fPos.x) * aspect, uv.y - fPos.y);
                float d = length(df);
                float core = exp(-d * 5.2);
                float star = exp(-abs(df.x) * 32.0) * exp(-abs(df.y) * 4.5)
                           + exp(-abs(df.y) * 32.0) * exp(-abs(df.x) * 4.5);
                flashGlow += pulse * (0.24 + core * 0.95 + star * 0.45);
            }
        }
        rgb = clamp(rgb + float3(0.92, 0.96, 1.0) * (flashGlow * flashInt), 0.0, 1.0);
    }

    return float4(rgb, baseCol.a);
}

// Pass 2: Render hàng trăm sợi tóc con VFX bằng Metal Instanced Triangle Strip (60 FPS siêu mượt)
vertex HairVertexOut hairStrandVertexShader(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    constant MotionFrameUniforms &uniforms [[buffer(0)]],
    constant HairStrandGPU *strands [[buffer(1)]]
) {
    HairStrandGPU st = strands[iid];
    int segIdx = int(vid / 2);      // 0 .. 11 (12 điểm dọc sợi tóc)
    float side = (vid % 2 == 0) ? -1.0 : 1.0;
    float s = float(segIdx) / 11.0; // [0 .. 1]

    float aspect = uniforms.imageSize.x / max(1.0, uniforms.imageSize.y);
    float t = uniforms.windTime;
    float dir = uniforms.windDir;

    // Tính vị trí điểm dọc theo sợi tóc uốn lượn tự nhiên (phần dưới tản rời nhau nhờ phase & spread riêng)
    float2 pos = float2(st.root.x * aspect, st.root.y);
    float2 tangent = float2(cos(st.baseAngle), sin(st.baseAngle));
    const int STEPS = 11;
    float stepLen = st.length / float(STEPS);

    for (int k = 1; k <= segIdx; k++) {
        float sk = float(k) / float(STEPS);
        float sway = sin(t * 2.2 + st.phase - sk * 3.1) * 0.25 * uniforms.windAmount * sk * sk;
        float flutter = cos(t * 4.4 + st.phase * 1.9 - sk * 5.2) * 0.11 * uniforms.windAmount * sk * sk;
        float windBend = dir * (0.34 * uniforms.windAmount) * (sk * sk);
        // Phần ngọn tách rời nhau tự nhiên không dính chùm
        float tipSeparate = st.spread * pow(sk, 1.5);
        float ang = st.baseAngle + st.curl * sk + tipSeparate + sway + flutter + windBend;
        tangent = float2(cos(ang), sin(ang));
        pos += tangent * stepLen;
    }

    float2 normal = float2(-tangent.y, tangent.x);
    float halfW = st.thickness * (1.0 - 0.72 * s);
    float2 offsetPos = pos + normal * (side * halfW);

    // Chuyển về UV [0..1] -> Metal NDC [-1..1]
    float2 uvPos = float2(offsetPos.x / aspect, offsetPos.y);
    float2 ndc = float2(uvPos.x * 2.0 - 1.0, 1.0 - uvPos.y * 2.0);

    HairVertexOut out;
    out.position = float4(ndc, 0.0, 1.0);
    out.strandUV = float2(s, side);
    out.opacity = st.opacity;
    return out;
}

fragment float4 hairStrandFragmentShader(
    HairVertexOut in [[stage_in]],
    constant MotionFrameUniforms &uniforms [[buffer(0)]]
) {
    float s = in.strandUV.x;
    float across = abs(in.strandUV.y);

    // Chống răng cưa ngang sợi tóc + mờ êm ở gốc và ngọn
    float crossAlpha = 1.0 - smoothstep(0.15, 1.0, across);
    float fadeRoot = smoothstep(0.0, 0.14, s);
    float fadeTip = 1.0 - smoothstep(0.58, 1.0, s);
    float alpha = crossAlpha * fadeRoot * fadeTip * in.opacity;

    return float4(uniforms.hairColor.rgb, alpha);
}

// Pass 3: VFX Lá vàng thu rơi dưới nắng (tham khảo clip 2: lá vàng rực ánh nắng + lượn xoắn + lật 3D lấp lánh)
vertex LeafVertexOut fallingLeafVertexShader(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    constant MotionFrameUniforms &uniforms [[buffer(0)]]
) {
    float2 quad[4] = {
        float2(-1.0, -1.0),
        float2( 1.0, -1.0),
        float2(-1.0,  1.0),
        float2( 1.0,  1.0)
    };
    float fi = float(iid);
    float r1 = fract(sin(fi * 12.9898 + 1.23) * 43758.5453);
    float r2 = fract(sin(fi * 78.233 + 4.56) * 23421.6312);
    float r3 = fract(sin(fi * 45.164 + 7.89) * 19283.4712);

    float t = uniforms.vfxTime;
    float speed = 0.11 + r1 * 0.14;
    float progress = fract(r2 + t * speed);
    float y = -0.10 + progress * 1.20;

    // Gió thổi ngẫu nhiên đổi chiều & cường độ theo thời gian (lá bay xiên theo cơn gió)
    float gustDir = sin(t * 0.42 + 0.7) * 0.65 + sin(t * 0.97 + 2.3) * 0.35;
    float windDrift = (gustDir * 0.38 + (r1 - 0.45) * 0.18) * progress;
    float sway = sin(t * (1.7 + r3 * 1.4) + fi * 1.7) * (0.045 + r1 * 0.06)
               + cos(t * 0.9 + fi * 0.9) * 0.025;
    float x = fract(r3 + windDrift) + sway;

    // Lá nghiêng theo hướng gió + xoay lật 3D bắt nắng
    float spin = t * (1.6 + r2 * 2.4) + fi * 2.1 + gustDir * 0.65;
    float flipCos = cos(t * (2.1 + r1 * 1.9) + fi);
    float flip3D = 0.32 + 0.68 * abs(flipCos);
    float sunGlint = 0.85 + 0.45 * pow(abs(flipCos), 3.0);
    float size = 0.015 + r2 * 0.018;

    float2 local = quad[vid];
    local.x *= flip3D;
    float cs = cos(spin), sn = sin(spin);
    float2 rotLocal = float2(local.x * cs - local.y * sn, local.x * sn + local.y * cs);

    float aspect = uniforms.imageSize.x / max(1.0, uniforms.imageSize.y);
    float2 uvPos = float2(x + (rotLocal.x * size) / aspect, y + rotLocal.y * size);
    float2 ndc = float2(uvPos.x * 2.0 - 1.0, 1.0 - uvPos.y * 2.0);

    // Tông màu lá thu bắt nắng (vàng chanh nắng, vàng cam, hổ phách, đỏ thu)
    float3 leafColors[4] = {
        float3(0.98, 0.82, 0.18),
        float3(0.94, 0.62, 0.14),
        float3(0.86, 0.34, 0.14),
        float3(0.80, 0.72, 0.20)
    };

    LeafVertexOut out;
    out.position = float4(ndc, 0.0, 1.0);
    out.leafUV = quad[vid];
    out.tint = clamp(leafColors[iid % 4] * sunGlint, 0.0, 1.0);
    out.opacity = (0.78 + 0.22 * r1) * min(1.0, uniforms.vfxExtra.y);
    return out;
}

fragment float4 fallingLeafFragmentShader(LeafVertexOut in [[stage_in]]) {
    float2 p = in.leafUV;
    // Cuống lá phía dưới
    if (p.y < -0.58 && p.y > -0.95 && abs(p.x - 0.04 * p.y) < 0.055) {
        return float4(in.tint * 0.65, in.opacity);
    }
    // Hình dáng thân lá thuôn nhọn 2 đầu hơi cong tự nhiên
    float yShift = (p.y - 0.08) / 0.72;
    if (abs(yShift) > 1.0) discard_fragment();
    float halfWidth = 0.58 * pow(max(0.0, 1.0 - yShift * yShift), 0.68);
    float curveX = p.x - 0.08 * sin(yShift * 2.4);
    float distEdge = abs(curveX) / max(0.01, halfWidth);
    if (distEdge > 1.0) discard_fragment();

    // Đường gân lá ở giữa & đổ bóng 2 nửa lá cho cảm giác lá thật
    float midrib = exp(-abs(curveX) * 26.0);
    float halfShade = (curveX > 0.0) ? 1.06 : 0.88;
    float edgeAA = 1.0 - smoothstep(0.82, 1.0, distEdge);
    float3 col = clamp(in.tint * halfShade * (1.0 - 0.20 * midrib), 0.0, 1.0);
    return float4(col, in.opacity * edgeAA);
}

// Pass 4: Volumetric Smoke Plumes (Những cuộn khói 3D thổi bay cuồn cuộn thực tế)
vertex SmokeVertexOut smokePlumeVertexShader(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    constant MotionFrameUniforms &uniforms [[buffer(0)]]
) {
    float2 quad[4] = {
        float2(-1.0, -1.0),
        float2( 1.0, -1.0),
        float2(-1.0,  1.0),
        float2( 1.0,  1.0)
    };
    float fi = float(iid);
    float r1 = fract(sin(fi * 17.31 + 0.91) * 43758.5453);
    float r2 = fract(sin(fi * 43.17 + 2.17) * 23421.6312);
    float r3 = fract(sin(fi * 71.83 + 5.41) * 19283.4712);

    float t = uniforms.vfxTime;
    float fogH = clamp(uniforms.vfxExtra.z, 0.18, 1.0);
    float fogInt = uniforms.vfxFlags.x;

    // Chu kỳ thổi bay ngang qua màn hình (từ trái/phải thổi vào & cuộn nở to dần)
    float speed = 0.16 + r1 * 0.14;
    float progress = fract(r2 + t * speed);
    float fromLeft = (iid % 2 == 0) ? 1.0 : -1.0;

    float x = (fromLeft > 0.0)
        ? (-0.25 + progress * 1.50)
        : (1.25 - progress * 1.50);

    // Chiều cao Y nằm gọn trong vùng khói (20-30% dưới hoặc toàn màn hình)
    float minY = 1.0 - fogH * 0.88;
    float baseY = mix(minY, 0.98, r3);
    float rise = -progress * 0.16 * fogH + sin(t * 1.3 + fi) * 0.03;
    float y = baseY + rise;

    // Cuộn khói nở to và xoay tròn khi thổi bay
    float size = (0.16 + r2 * 0.14) * (0.65 + 0.85 * progress) * (0.75 + 0.35 * fogH);
    float spin = r1 * 6.283 + t * fromLeft * (0.35 + r3 * 0.35);

    float2 local = quad[vid];
    float cs = cos(spin), sn = sin(spin);
    float2 rotLocal = float2(local.x * cs - local.y * sn, local.x * sn + local.y * cs);

    float aspect = uniforms.imageSize.x / max(1.0, uniforms.imageSize.y);
    float2 uvPos = float2(x + (rotLocal.x * size) / aspect, y + rotLocal.y * size);
    float2 ndc = float2(uvPos.x * 2.0 - 1.0, 1.0 - uvPos.y * 2.0);

    // Fade vào/ra mượt theo vòng đời luồng khói
    float lifeFade = sin(progress * 3.14159265);
    SmokeVertexOut out;
    out.position = float4(ndc, 0.0, 1.0);
    out.puffUV = quad[vid];
    out.seed = r1 * 13.7 + r3 * 7.1;
    out.opacity = clamp(lifeFade * (0.48 + 0.32 * r2) * fogInt, 0.0, 0.88);
    return out;
}

fragment float4 smokePlumeFragmentShader(
    SmokeVertexOut in [[stage_in]],
    constant MotionFrameUniforms &uniforms [[buffer(0)]]
) {
    float2 p = in.puffUV;
    float r = length(p);
    if (r > 1.0) discard_fragment();

    // Biến dạng viền cuộn tròn bằng FBM để tạo hình đám khói cuồn cuộn thực tế
    float2 nUV = p * 2.2 + float2(in.seed, uniforms.vfxTime * 0.28);
    float n1 = fbmNoise(nUV);
    float n2 = fbmNoise(nUV * 2.1 - float2(uniforms.vfxTime * 0.22, -in.seed));
    float smokeDensity = n1 * 0.65 + n2 * 0.35;

    // Mặt nạ hình khối khói xốp cuộn, cắt sạch ở rìa để không tạo vệt mờ phẳng
    float edgeMask = 1.0 - smoothstep(0.25, 0.96, r + (0.45 - smokeDensity) * 0.42);
    float alpha = clamp(edgeMask * smoothstep(0.18, 0.78, smokeDensity) * in.opacity, 0.0, 0.92);
    if (alpha < 0.005) discard_fragment();

    // Đổ bóng 3D bên trong cuộn khói (trên sáng rực, dưới xám xanh có chiều sâu)
    float lightShade = smoothstep(0.20, 0.82, smokeDensity - p.y * 0.22);
    float3 shadowCol = float3(0.68, 0.74, 0.84);
    float3 brightCol = float3(0.97, 0.98, 1.0);
    float3 col = mix(shadowCol, brightCol, lightShade);
    return float4(col, alpha);
}

// Pass 5: VFX Ống pháo hoa giấy bắn lên cao rồi rơi tơi tả (tới 360 mảnh đa sắc & kích thước)
struct ConfettiVertexOut {
    float4 position [[position]];
    float2 quadUV;
    float3 color;
    float sheen;
    float opacity;
};

vertex ConfettiVertexOut confettiVertexShader(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    constant MotionFrameUniforms &uniforms [[buffer(0)]],
    constant ConfettiCannonGPU *cannons [[buffer(1)]],
    constant int &cannonCount [[buffer(2)]]
) {
    float2 quad[4] = {
        float2(-1.0, -1.0),
        float2( 1.0, -1.0),
        float2(-1.0,  1.0),
        float2( 1.0,  1.0)
    };
    float fi = float(iid);
    float r1 = fract(sin(fi * 12.9898 + 3.17) * 43758.5453);
    float r2 = fract(sin(fi * 78.233 + 8.41) * 23421.6312);
    float r3 = fract(sin(fi * 45.164 + 2.79) * 19283.4712);
    float r4 = fract(sin(fi * 93.719 + 5.13) * 31415.9265);
    float r5 = fract(sin(fi * 37.619 + 9.47) * 52183.7123);
    float r6 = fract(sin(fi * 61.347 + 4.81) * 29481.3371);

    int cCount = max(1, cannonCount);
    int cIdx = int(iid % uint(cCount));
    ConfettiCannonGPU cn = cannons[cIdx];

    float cycleDur = 5.4;
    float vt = uniforms.vfxTime;
    float tNorm = fract(vt / cycleDur + cn.delay + r5 * 0.018);
    float tSec = tNorm * cycleDur;

    // Bắn mạnh lên cao phía trên trước khi tản ra và rơi tơi tả xuống
    float spreadAng = (r1 - 0.5) * 0.62;
    float shootAng = cn.angle + spreadAng;
    float speed = 1.75 + r2 * 1.65;

    float drag = 2.05;
    float moveTime = 1.0 - exp(-drag * tSec);
    float vx = cos(shootAng) * speed;
    float vy = sin(shootAng) * speed;

    // Rơi tự do có sức cản không khí: đạt đỉnh cao trước rồi mới từ từ lượn xuống
    float fallTime = max(0.0, tSec - 0.42);
    float fallDist = (0.19 + r3 * 0.14) * fallTime * min(1.0, fallTime * 0.85);
    float flutterX = sin(tSec * (2.6 + r4 * 3.4) + r1 * 6.28) * (0.04 + 0.045 * r2) * smoothstep(0.22, 1.1, tSec);
    float flutterY = cos(tSec * (2.2 + r5 * 2.6) + r2 * 6.28) * 0.018 * smoothstep(0.22, 1.1, tSec);

    float2 pos = cn.origin + float2(vx * moveTime / drag + flutterX, vy * moveTime / drag + fallDist + flutterY);

    // Xoay 3D ngẫu nhiên theo từng mảnh
    float yaw = tSec * (2.8 + r1 * 5.8) + r3 * 6.28;
    float pitch = tSec * (3.4 + r2 * 6.8) + r4 * 6.28;
    float flipScale = cos(pitch);

    // Đa dạng kích thước & hình dáng (ruy băng dài, chữ nhật, ô vuông nhỏ, mảnh lớn)
    float sizeScale = 0.55 + r5 * 1.25;
    float shapeChoice = r4;
    float wRatio = (shapeChoice < 0.35) ? 0.42 : ((shapeChoice < 0.72) ? 0.85 : 1.05);
    float hRatio = (shapeChoice < 0.35) ? 2.10 : ((shapeChoice < 0.72) ? 1.35 : 0.95);
    float halfW = (0.006 + r2 * 0.007) * sizeScale * wRatio;
    float halfH = (0.007 + r3 * 0.008) * sizeScale * hRatio;

    float aspect = uniforms.imageSize.x / max(1.0, uniforms.imageSize.y);
    float2 q = quad[vid];
    float2 local = float2(q.x * halfW, q.y * halfH * max(0.16, abs(flipScale)));
    float c = cos(yaw), s = sin(yaw);
    float2 rot = float2(local.x * c - local.y * s, local.x * s + local.y * c);
    rot.x /= aspect;

    float2 uvPos = pos + rot;
    float2 ndc = float2(uvPos.x * 2.0 - 1.0, 1.0 - uvPos.y * 2.0);

    // Bảng 12 màu rực rỡ, không mảnh nào giống mảnh nào
    int ci = int(floor(r6 * 12.0)) % 12;
    float3 col = (ci == 0) ? float3(1.00, 0.84, 0.16)   // Vàng kim
               : ((ci == 1) ? float3(1.00, 0.22, 0.58)  // Hồng sen
               : ((ci == 2) ? float3(0.18, 0.88, 1.00)  // Xanh ngọc
               : ((ci == 3) ? float3(1.00, 0.20, 0.22)  // Đỏ lễ hội
               : ((ci == 4) ? float3(0.28, 0.95, 0.48)  // Xanh lá
               : ((ci == 5) ? float3(0.76, 0.32, 1.00)  // Tím
               : ((ci == 6) ? float3(1.00, 0.54, 0.12)  // Cam rực
               : ((ci == 7) ? float3(0.25, 0.58, 1.00)  // Xanh dương
               : ((ci == 8) ? float3(0.98, 0.98, 1.00)  // Bạc trắng
               : ((ci == 9) ? float3(1.00, 0.96, 0.32)  // Vàng chanh
               : ((ci == 10) ? float3(1.00, 0.42, 0.42) // San hô
               : float3(1.00, 0.30, 0.92)))))))))));  // Magenta

    float fadeIn = smoothstep(0.005, 0.05, tNorm);
    float fadeOut = 1.0 - smoothstep(0.80, 0.98, tNorm);
    float edgeFade = 1.0 - smoothstep(1.03, 1.15, pos.y);

    ConfettiVertexOut out;
    out.position = float4(ndc, 0.0, 1.0);
    out.quadUV = q;
    out.color = col;
    out.sheen = abs(flipScale);
    out.opacity = clamp(fadeIn * fadeOut * edgeFade * min(1.2, uniforms.vfxExtra.w), 0.0, 1.0);
    return out;
}

fragment float4 confettiFragmentShader(ConfettiVertexOut in [[stage_in]]) {
    float2 p = abs(in.quadUV);
    float edge = 1.0 - smoothstep(0.84, 1.0, max(p.x, p.y));
    float alpha = edge * in.opacity * 0.94;
    if (alpha < 0.01) discard_fragment();

    // Ánh kim tuyến lấp lánh khi mảnh giấy lật nghiêng trong không khí
    float3 sparkle = in.color * (0.78 + 0.48 * in.sheen) + float3(0.22) * pow(in.sheen, 4.0);
    return float4(clamp(sparkle, 0.0, 1.0), alpha);
}
"""

// MARK: - Shared Metal Shader Library & Pipelines (biên dịch 1 lần duy nhất)

private final class MotionMetalShared {
    static let shared = MotionMetalShared()

    let device: MTLDevice?
    let commandQueue: MTLCommandQueue?
    let pipelineState: MTLRenderPipelineState?
    let hairPipelineState: MTLRenderPipelineState?
    let leafPipelineState: MTLRenderPipelineState?
    let smokePipelineState: MTLRenderPipelineState?
    let confettiPipelineState: MTLRenderPipelineState?

    private init() {
        let dev = MTLCreateSystemDefaultDevice()
        self.device = dev
        self.commandQueue = dev?.makeCommandQueue()

        guard let dev,
              let library = try? dev.makeLibrary(source: motionMetalShaderSource, options: nil),
              let vFunc = library.makeFunction(name: "motionVertexShader"),
              let fFunc = library.makeFunction(name: "motionFragmentShader") else {
            self.pipelineState = nil
            self.hairPipelineState = nil
            self.leafPipelineState = nil
            self.smokePipelineState = nil
            self.confettiPipelineState = nil
            return
        }

        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vFunc
        desc.fragmentFunction = fFunc
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        self.pipelineState = try? dev.makeRenderPipelineState(descriptor: desc)

        func makeAlphaPipeline(vertexName: String, fragmentName: String) -> MTLRenderPipelineState? {
            guard let vf = library.makeFunction(name: vertexName),
                  let ff = library.makeFunction(name: fragmentName) else { return nil }
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = vf
            d.fragmentFunction = ff
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            d.colorAttachments[0].isBlendingEnabled = true
            d.colorAttachments[0].rgbBlendOperation = .add
            d.colorAttachments[0].alphaBlendOperation = .add
            d.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
            d.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            d.colorAttachments[0].sourceAlphaBlendFactor = .one
            d.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try? dev.makeRenderPipelineState(descriptor: d)
        }

        self.hairPipelineState = makeAlphaPipeline(vertexName: "hairStrandVertexShader", fragmentName: "hairStrandFragmentShader")
        self.leafPipelineState = makeAlphaPipeline(vertexName: "fallingLeafVertexShader", fragmentName: "fallingLeafFragmentShader")
        self.smokePipelineState = makeAlphaPipeline(vertexName: "smokePlumeVertexShader", fragmentName: "smokePlumeFragmentShader")
        self.confettiPipelineState = makeAlphaPipeline(vertexName: "confettiVertexShader", fragmentName: "confettiFragmentShader")
    }
}

// MARK: - CoreMotion + Physics + Metal Renderer Engine

@MainActor
final class PhotoMotionEngine: ObservableObject {
    @Published var regions: [MotionRegion] = []
    @Published var selectedRegionID: UUID?
    @Published var selectedHairClusterID: UUID?
    @Published var selectedConfettiCannonID: UUID?
    @Published var faces: [FaceMotionFeature] = []
    @Published var settings = MotionSettings() {
        didSet {
            if oldValue.hairClusters != settings.hairClusters || oldValue.windStrandCount != settings.windStrandCount {
                rebuildHairStrands()
            }
            if oldValue.voiceFilename != settings.voiceFilename || oldValue.enableLipSync != settings.enableLipSync {
                reloadVoiceEnvelopeIfNeeded()
            }
        }
    }
    @Published var isPlaying: Bool = true
    @Published var isDetectingFaces: Bool = false
    @Published var hasSavedPreset: Bool = false
    @Published var headMaskOverlayImage: UIImage?
    @Published private(set) var voiceEnvelope: [Float] = []
    @Published private(set) var voiceDuration: Double = 0
    /// Thời gian phát thực tế từ trình phát giọng nói (để đồng bộ nhép miệng chính xác)
    var currentVoicePlaybackTime: Double? = nil
    private var loadedVoiceKey: String? = nil

    let sourceImage: UIImage
    let sourceURL: URL?
    let imageSize: CGSize

    private var physicsMap: [UUID: RegionPhysicsState] = [:]
    private var hairStrands: [HairStrandGPU] = []
    /// Tóc màu đen tự nhiên theo yêu cầu
    private var blackHairColor = SIMD4<Float>(0.045, 0.040, 0.040, 1.0)

    private let motionManager = CMMotionManager()
    private var lastAccel = CMAcceleration(x: 0, y: 0, z: 0)
    private var hasLastAccel = false
    private var simTime: Double = 0
    private var windPhase: Double = 0

    let device: MTLDevice?
    private let commandQueue: MTLCommandQueue?
    private var pipelineState: MTLRenderPipelineState?
    private var hairPipelineState: MTLRenderPipelineState?
    private var leafPipelineState: MTLRenderPipelineState?
    private var smokePipelineState: MTLRenderPipelineState?
    private var confettiPipelineState: MTLRenderPipelineState?
    private var sourceTexture: MTLTexture?
    private var headMaskTexture: MTLTexture?
    private var headMaskWidth: Int = 0
    private var headMaskHeight: Int = 0
    private var headMaskBytes: [UInt8] = []
    private var polarBuffer: MTLBuffer?
    private var strandBuffer: MTLBuffer?

    init(image: UIImage, sourceURL: URL? = nil) {
        let normalized = Self.downsampleAndNormalize(image, maxDimension: 1500)
        self.sourceImage = normalized
        self.sourceURL = sourceURL
        self.imageSize = normalized.size

        let shared = MotionMetalShared.shared
        self.device = shared.device
        self.commandQueue = shared.commandQueue
        setupMetal()

        if let sourceURL, let saved = MotionPresetStore.load(for: sourceURL) {
            self.regions = saved.regions
            self.settings = saved.settings
            self.faces = saved.faces
            self.selectedRegionID = saved.regions.first?.id
            var map: [UUID: RegionPhysicsState] = [:]
            for r in saved.regions {
                map[r.id] = RegionPhysicsState()
            }
            self.physicsMap = map
            self.hasSavedPreset = true
        } else {
            addTwoDefaultCircles()
        }
        rebuildHairStrands()
        reloadVoiceEnvelopeIfNeeded()
        loadOrBuildHeadMask()
    }

    /// Tải ảnh đã giảm kích thước hợp lý (tối đa 1500px) bằng ImageIO trên background thread để tiết kiệm RAM
    nonisolated static func loadOptimizedImage(from url: URL, maxDimension: CGFloat = 1500) -> UIImage {
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        if let src = CGImageSourceCreateWithURL(url as CFURL, opts as CFDictionary) {
            let thumbOpts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(maxDimension)
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary) {
                return UIImage(cgImage: cg)
            }
        }
        return UIImage(contentsOfFile: url.path) ?? UIImage()
    }

    deinit {
        motionManager.stopDeviceMotionUpdates()
    }

    private func setupMetal() {
        let shared = MotionMetalShared.shared
        self.pipelineState = shared.pipelineState
        self.hairPipelineState = shared.hairPipelineState
        self.leafPipelineState = shared.leafPipelineState
        self.smokePipelineState = shared.smokePipelineState
        self.confettiPipelineState = shared.confettiPipelineState

        guard let device else { return }
        polarBuffer = device.makeBuffer(length: MemoryLayout<Float>.stride * 17 * 360, options: .storageModeShared)
        strandBuffer = device.makeBuffer(length: MemoryLayout<HairStrandGPU>.stride * 1400, options: .storageModeShared)
        sourceTexture = Self.makeBGRA8Texture(device: device, image: sourceImage)
        ensureFallbackHeadMaskTexture()
    }

    private func ensureFallbackHeadMaskTexture() {
        guard let device, headMaskTexture == nil else { return }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: 2, height: 2, mipmapped: false)
        desc.usage = [.shaderRead]
        guard let tex = device.makeTexture(descriptor: desc) else { return }
        var zeros: [UInt8] = [0, 0, 0, 0]
        tex.replace(region: MTLRegionMake2D(0, 0, 2, 2), mipmapLevel: 0, withBytes: &zeros, bytesPerRow: 2)
        headMaskTexture = tex
    }

    func loadOrBuildHeadMask() {
        if let pngData = settings.headMaskPNGData,
           let ui = UIImage(data: pngData),
           let cg = ui.cgImage {
            let w = cg.width
            let h = cg.height
            if w > 0, h > 0,
               let ctx = CGContext(
                   data: nil,
                   width: w,
                   height: h,
                   bitsPerComponent: 8,
                   bytesPerRow: w,
                   space: CGColorSpaceCreateDeviceGray(),
                   bitmapInfo: CGImageAlphaInfo.none.rawValue
               ) {
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
                if let ptr = ctx.data {
                    let bpr = ctx.bytesPerRow
                    let src = ptr.assumingMemoryBound(to: UInt8.self)
                    var bytes = [UInt8](repeating: 0, count: w * h)
                    for row in 0..<h {
                        memcpy(&bytes[row * w], src.advanced(by: row * bpr), w)
                    }
                    headMaskWidth = w
                    headMaskHeight = h
                    headMaskBytes = bytes
                    uploadHeadMaskTexture()
                    refreshHeadMaskOverlayImage()
                    return
                }
            }
        }
        generateAutoHeadMask(force: false)
    }

    func generateAutoHeadMask(force: Bool = true) {
        if !force && !headMaskBytes.isEmpty && settings.headMaskPNGData != nil {
            return
        }
        guard let cgImage = sourceImage.cgImage else { return }
        let faceBox = faces.first?.faceBox ?? CGRect(x: 0.30, y: 0.16, width: 0.40, height: 0.34)
        let aspect = max(0.3, imageSize.height / max(1, imageSize.width))
        let targetW = 280
        let targetH = max(64, Int((CGFloat(targetW) * aspect).rounded()))

        Task.detached(priority: .userInitiated) {
            let bytes = Self.computeAutoHeadHairMask(cgImage: cgImage, width: targetW, height: targetH, faceBox: faceBox)
            await MainActor.run {
                self.headMaskWidth = targetW
                self.headMaskHeight = targetH
                self.headMaskBytes = bytes
                self.uploadHeadMaskTexture()
                self.commitHeadMaskToSettings()
            }
        }
    }

    nonisolated private static func computeAutoHeadHairMask(
        cgImage: CGImage,
        width: Int,
        height: Int,
        faceBox: CGRect
    ) -> [UInt8] {
        var personBytes = [UInt8](repeating: 255, count: width * height)
        var hasVisionPerson = false

        let req = VNGeneratePersonSegmentationRequest()
        req.qualityLevel = .accurate
        req.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
        if (try? handler.perform([req])) != nil,
           let pb = req.results?.first?.pixelBuffer {
            let ci = CIImage(cvPixelBuffer: pb)
            let sx = CGFloat(width) / max(1, ci.extent.width)
            let sy = CGFloat(height) / max(1, ci.extent.height)
            let scaled = ci.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            let ciCtx = CIContext(options: [.useSoftwareRenderer: false])
            if let maskCG = ciCtx.createCGImage(scaled, from: CGRect(x: 0, y: 0, width: width, height: height)),
               let gCtx = CGContext(
                   data: nil,
                   width: width,
                   height: height,
                   bitsPerComponent: 8,
                   bytesPerRow: width,
                   space: CGColorSpaceCreateDeviceGray(),
                   bitmapInfo: CGImageAlphaInfo.none.rawValue
               ) {
                gCtx.draw(maskCG, in: CGRect(x: 0, y: 0, width: width, height: height))
                if let ptr = gCtx.data {
                    let bpr = gCtx.bytesPerRow
                    let src = ptr.assumingMemoryBound(to: UInt8.self)
                    for row in 0..<height {
                        memcpy(&personBytes[row * width], src.advanced(by: row * bpr), width)
                    }
                    hasVisionPerson = true
                }
            }
        }

        // Giới hạn vùng Đầu + Tóc (bao phủ rộng phía trên & 2 bên tóc, mờ dần ở cổ/vai)
        let cx = Float(faceBox.midX)
        let cy = Float(faceBox.midY - faceBox.height * 0.14)
        let rx = Float(max(0.24, faceBox.width * 1.45))
        let topReach = max(Float(0.26), cy + Float(faceBox.height) * 0.25)
        let neckY = Float(min(0.92, faceBox.maxY + faceBox.height * 0.22))

        var out = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            let ny = (Float(y) + 0.5) / Float(height)
            // Cho phép cắt mềm tại cổ/vai để đầu nối liền với cổ
            let neckFade: Float
            if ny <= neckY - 0.08 {
                neckFade = 1.0
            } else if ny >= neckY + 0.06 {
                neckFade = 0.0
            } else {
                let t = (ny - (neckY - 0.08)) / 0.14
                neckFade = 1.0 - (t * t * (3.0 - 2.0 * t))
            }
            for x in 0..<width {
                let nx = (Float(x) + 0.5) / Float(width)
                let dx = (nx - cx) / rx
                let dy = (ny - cy) / topReach
                let d2 = dx * dx + dy * dy
                let regionWeight: Float
                if d2 >= 1.25 {
                    regionWeight = 0.0
                } else if d2 <= 0.70 {
                    regionWeight = 1.0
                } else {
                    let t = (d2 - 0.70) / 0.55
                    regionWeight = 1.0 - (t * t * (3.0 - 2.0 * t))
                }
                let pVal = hasVisionPerson ? (Float(personBytes[y * width + x]) / 255.0) : 1.0
                let finalVal = min(1.0, max(0.0, pVal * regionWeight * neckFade))
                out[y * width + x] = UInt8((finalVal * 255.0).rounded())
            }
        }
        return out
    }

    private func uploadHeadMaskTexture() {
        guard let device, headMaskWidth > 0, headMaskHeight > 0, headMaskBytes.count == headMaskWidth * headMaskHeight else { return }
        if headMaskTexture == nil || headMaskTexture?.width != headMaskWidth || headMaskTexture?.height != headMaskHeight {
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .r8Unorm,
                width: headMaskWidth,
                height: headMaskHeight,
                mipmapped: false
            )
            desc.usage = [.shaderRead]
            headMaskTexture = device.makeTexture(descriptor: desc)
        }
        guard let tex = headMaskTexture else { return }
        headMaskBytes.withUnsafeBytes { ptr in
            if let base = ptr.baseAddress {
                tex.replace(
                    region: MTLRegionMake2D(0, 0, headMaskWidth, headMaskHeight),
                    mipmapLevel: 0,
                    withBytes: base,
                    bytesPerRow: headMaskWidth
                )
            }
        }
    }

    func paintHeadMask(at normalizedPoint: CGPoint, radiusNorm: CGFloat, add: Bool, commit: Bool) {
        if headMaskBytes.isEmpty || headMaskWidth == 0 || headMaskHeight == 0 {
            let aspect = max(0.3, imageSize.height / max(1, imageSize.width))
            headMaskWidth = 280
            headMaskHeight = max(64, Int((CGFloat(headMaskWidth) * aspect).rounded()))
            headMaskBytes = [UInt8](repeating: 0, count: headMaskWidth * headMaskHeight)
        }
        let w = headMaskWidth
        let h = headMaskHeight
        let cx = Float(normalizedPoint.x) * Float(w)
        let cy = Float(normalizedPoint.y) * Float(h)
        let radPx = max(4.0, Float(radiusNorm) * Float(w))
        let minX = max(0, Int(floor(cx - radPx)))
        let maxX = min(w - 1, Int(ceil(cx + radPx)))
        let minY = max(0, Int(floor(cy - radPx)))
        let maxY = min(h - 1, Int(ceil(cy + radPx)))

        for y in minY...maxY {
            for x in minX...maxX {
                let d = hypot(Float(x) + 0.5 - cx, Float(y) + 0.5 - cy) / radPx
                if d < 1.0 {
                    let strength = 1.0 - d * d
                    let idx = y * w + x
                    let cur = Float(headMaskBytes[idx])
                    let target: Float = add ? 255.0 : 0.0
                    let blended = cur + (target - cur) * min(1.0, strength * 0.85)
                    headMaskBytes[idx] = UInt8(min(255.0, max(0.0, blended)).rounded())
                }
            }
        }
        uploadHeadMaskTexture()
        refreshHeadMaskOverlayImage()
        if commit {
            commitHeadMaskToSettings()
        }
    }

    func commitHeadMaskToSettings() {
        guard headMaskWidth > 0, headMaskHeight > 0, headMaskBytes.count == headMaskWidth * headMaskHeight else { return }
        if let ctx = CGContext(
            data: nil,
            width: headMaskWidth,
            height: headMaskHeight,
            bitsPerComponent: 8,
            bytesPerRow: headMaskWidth,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ), let dst = ctx.data {
            let bpr = ctx.bytesPerRow
            let outPtr = dst.assumingMemoryBound(to: UInt8.self)
            for row in 0..<headMaskHeight {
                headMaskBytes.withUnsafeBytes { ptr in
                    if let base = ptr.baseAddress {
                        memcpy(outPtr.advanced(by: row * bpr), base.advanced(by: row * headMaskWidth), headMaskWidth)
                    }
                }
            }
            if let cg = ctx.makeImage() {
                settings.headMaskPNGData = UIImage(cgImage: cg).pngData()
            }
        }
        refreshHeadMaskOverlayImage()
    }

    private func refreshHeadMaskOverlayImage() {
        guard headMaskWidth > 0, headMaskHeight > 0, headMaskBytes.count == headMaskWidth * headMaskHeight else {
            headMaskOverlayImage = nil
            return
        }
        let w = headMaskWidth
        let h = headMaskHeight
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let dst = ctx.data else { return }
        let bpr = ctx.bytesPerRow
        let out = dst.assumingMemoryBound(to: UInt8.self)
        for y in 0..<h {
            for x in 0..<w {
                let m = headMaskBytes[y * w + x]
                let idx = y * bpr + x * 4
                if m > 12 {
                    let a = UInt8(min(255, Int(m) * 140 / 255))
                    // Phủ màu xanh ngọc bán trong suốt (premultiplied RGBA)
                    out[idx] = 0
                    out[idx + 1] = a
                    out[idx + 2] = a
                    out[idx + 3] = a
                } else {
                    out[idx] = 0
                    out[idx + 1] = 0
                    out[idx + 2] = 0
                    out[idx + 3] = 0
                }
            }
        }
        if let cg = ctx.makeImage() {
            headMaskOverlayImage = UIImage(cgImage: cg)
        }
    }

    private static func makeBGRA8Texture(device: MTLDevice, image: UIImage) -> MTLTexture? {
        autoreleasepool {
            let w = max(1, Int(image.size.width.rounded()))
            let h = max(1, Int(image.size.height.rounded()))
            let bpr = w * 4
            var raw = [UInt8](repeating: 0, count: bpr * h)
            let cs = CGColorSpaceCreateDeviceRGB()
            let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            guard let ctx = CGContext(
                data: &raw,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: bpr,
                space: cs,
                bitmapInfo: bitmapInfo
            ) else { return nil }

            UIGraphicsPushContext(ctx)
            ctx.translateBy(x: 0, y: CGFloat(h))
            ctx.scaleBy(x: 1, y: -1)
            image.draw(in: CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h)))
            UIGraphicsPopContext()

            let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
            td.usage = [.shaderRead]
            guard let tex = device.makeTexture(descriptor: td) else { return nil }
            tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: raw, bytesPerRow: bpr)
            return tex
        }
    }

    @discardableResult
    func savePreset() -> Bool {
        guard let sourceURL else { return false }
        let preset = MotionPresetData(
            regions: regions,
            settings: settings,
            faces: faces,
            updatedAt: Date()
        )
        let ok = MotionPresetStore.save(preset, for: sourceURL)
        if ok { hasSavedPreset = true }
        return ok
    }

    func deleteSavedPreset() {
        guard let sourceURL else { return }
        MotionPresetStore.deletePreset(for: sourceURL)
        hasSavedPreset = false
    }

    private var circleAspectRatio: CGFloat {
        guard imageSize.height > 0 else { return 1.0 }
        return imageSize.width / imageSize.height
    }

    // MARK: - Region Management

    func resolvedChestCenter() -> CGPoint {
        if let custom = settings.breathingCenter {
            return custom
        }
        if let f = faces.first {
            return CGPoint(
                x: f.faceBox.midX,
                y: min(0.92, f.faceBox.maxY + f.faceBox.height * 0.70)
            )
        }
        return CGPoint(x: 0.50, y: 0.64)
    }

    func resolvedChestSize() -> CGSize {
        if settings.breathingCenter != nil || settings.breathingSize != CGSize(width: 0.34, height: 0.24) {
            return settings.breathingSize
        }
        if let f = faces.first {
            return CGSize(
                width: max(0.18, f.faceBox.width * 1.25),
                height: max(0.14, f.faceBox.height * 0.85)
            )
        }
        return CGSize(width: 0.36, height: 0.24)
    }

    func setFreehandBreathingRegion(points: [CGPoint]) {
        guard points.count >= 5 else { return }
        let tmp = MotionRegion(kind: .freehand, center: .zero, freehandPoints: points)
        settings.breathingCenter = tmp.center
        settings.breathingFreehandPoints = points
        settings.breathingPolarRadii = tmp.polarRadii
        settings.breathingDeleted = false
        settings.enableBreathing = true
    }

    func deleteBreathingRegion() {
        settings.breathingDeleted = true
        settings.breathingFreehandPoints = []
        settings.breathingPolarRadii = []
    }

    func restoreDefaultBreathingRegion() {
        settings.breathingDeleted = false
        settings.breathingCenter = nil
        settings.breathingSize = CGSize(width: 0.34, height: 0.24)
        settings.breathingFreehandPoints = []
        settings.breathingPolarRadii = []
        settings.enableBreathing = true
    }

    func containsBreathingPoint(_ pt: CGPoint) -> Bool {
        guard settings.enableBreathing, !settings.breathingDeleted else { return false }
        if settings.breathingFreehandPoints.count >= 3 {
            let tmp = MotionRegion(kind: .freehand, center: resolvedChestCenter(), freehandPoints: settings.breathingFreehandPoints)
            return tmp.containsNormalizedPoint(pt)
        }
        let c = resolvedChestCenter()
        let s = resolvedChestSize()
        let nx = (pt.x - c.x) / max(0.04, s.width * 0.5)
        let ny = (pt.y - c.y) / max(0.04, s.height * 0.5)
        return (nx * nx + ny * ny) <= 1.15
    }

    func addTwoDefaultCircles() {
        let rx: CGFloat = 0.13
        let ry = min(0.42, rx * circleAspectRatio)
        let r1 = MotionRegion(kind: .circle, center: CGPoint(x: 0.36, y: 0.50), radiusX: rx, radiusY: ry)
        let r2 = MotionRegion(kind: .circle, center: CGPoint(x: 0.64, y: 0.50), radiusX: rx, radiusY: ry)
        regions = [r1, r2]
        physicsMap = [r1.id: RegionPhysicsState(), r2.id: RegionPhysicsState()]
        selectedRegionID = r1.id
    }

    func addCircleRegion() {
        guard regions.count < 16 else { return }
        let offset = CGFloat(regions.count % 4) * 0.04
        let rx: CGFloat = 0.13
        let ry = min(0.42, rx * circleAspectRatio)
        let region = MotionRegion(
            kind: .circle,
            center: CGPoint(x: min(0.8, 0.45 + offset), y: min(0.8, 0.45 + offset)),
            radiusX: rx,
            radiusY: ry
        )
        physicsMap[region.id] = RegionPhysicsState()
        regions.append(region)
        selectedRegionID = region.id
    }

    func addFreehandRegion(points: [CGPoint]) {
        guard regions.count < 16, points.count >= 5 else { return }
        let region = MotionRegion(
            kind: .freehand,
            center: .zero,
            freehandPoints: points
        )
        physicsMap[region.id] = RegionPhysicsState()
        regions.append(region)
        selectedRegionID = region.id
    }

    func deleteSelectedRegion() {
        guard let id = selectedRegionID else { return }
        selectedRegionID = nil
        physicsMap.removeValue(forKey: id)
        regions.removeAll { $0.id == id }
        selectedRegionID = regions.first?.id
    }

    func resetDisplacements() {
        for id in physicsMap.keys {
            physicsMap[id] = RegionPhysicsState()
        }
    }

    func poke(at normalizedPoint: CGPoint, velocity: CGPoint) {
        let scale: Float = 0.0006 * settings.intensity
        for region in regions {
            let dx = Float(normalizedPoint.x - region.center.x)
            let dy = Float(normalizedPoint.y - region.center.y)
            let bound = region.boundaryRadius(dx: dx, dy: dy)
            let dist = hypot(dx, dy)
            if dist <= bound * 1.35 {
                let falloff = max(0.15, 1.0 - (dist / (bound * 1.35)))
                var st = physicsMap[region.id] ?? RegionPhysicsState()
                st.impulseX += Float(velocity.x) * scale * falloff
                st.impulseY += Float(velocity.y) * scale * falloff
                physicsMap[region.id] = st
            }
        }
    }

    // MARK: - CoreMotion Sensor

    func startSensors() {
        guard motionManager.isDeviceMotionAvailable else { return }
        motionManager.deviceMotionUpdateInterval = 1.0 / 60.0
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let acc = motion.userAcceleration
            if self.hasLastAccel {
                let dAx = Float(acc.x - self.lastAccel.x)
                let dAy = Float(-(acc.y - self.lastAccel.y))
                if self.isPlaying && (self.settings.driveMode == .sensor || self.settings.driveMode == .hybrid) {
                    let f = self.settings.elasticity
                    let accMul = 0.1 + 3.0 * f * f
                    let forceScale: Float = 0.52 * self.settings.intensity
                    for region in self.regions {
                        var st = self.physicsMap[region.id] ?? RegionPhysicsState()
                        st.velX += dAx * forceScale * accMul
                        st.velY += dAy * forceScale * accMul
                        self.physicsMap[region.id] = st
                    }
                }
            }
            self.lastAccel = acc
            self.hasLastAccel = true
        }
    }

    func stopSensors() {
        motionManager.stopDeviceMotionUpdates()
        hasLastAccel = false
    }

    // MARK: - Face Landmarks Detection

    func ensureEditableFaceFeature() {
        if faces.isEmpty {
            let fallback = FaceMotionFeature(
                faceBox: CGRect(x: 0.30, y: 0.18, width: 0.40, height: 0.34),
                leftEyeCenter: CGPoint(x: 0.42, y: 0.31),
                leftEyeWidth: 0.06,
                leftEyeHeight: 0.025,
                leftEyeAngle: 0,
                rightEyeCenter: CGPoint(x: 0.58, y: 0.31),
                rightEyeWidth: 0.06,
                rightEyeHeight: 0.025,
                rightEyeAngle: 0,
                mouthCenter: CGPoint(x: 0.50, y: 0.44),
                mouthWidth: 0.10,
                mouthHeight: 0.035,
                mouthAngle: 0
            )
            faces = [fallback]
            rebuildHairStrands()
        }
    }

    func detectFaces() {
        guard let cgImage = sourceImage.cgImage else { return }
        isDetectingFaces = true
        Task.detached(priority: .userInitiated) {
            let request = VNDetectFaceLandmarksRequest()
            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
            try? handler.perform([request])

            let observations = request.results ?? []
            var detected: [FaceMotionFeature] = []

            for obs in observations.prefix(4) {
                guard let lm = obs.landmarks else { continue }
                let box = obs.boundingBox
                let topLeftBox = CGRect(
                    x: box.origin.x,
                    y: 1.0 - (box.origin.y + box.height),
                    width: box.width,
                    height: box.height
                )

                func convertPoints(_ region: VNFaceLandmarkRegion2D?) -> [CGPoint] {
                    guard let region else { return [] }
                    return region.normalizedPoints.map { pt in
                        let nx = box.origin.x + pt.x * box.width
                        let nyBottom = box.origin.y + pt.y * box.height
                        return CGPoint(x: nx, y: 1.0 - nyBottom)
                    }
                }

                func eyeMetrics(_ pts: [CGPoint]) -> (CGPoint, CGFloat, CGFloat, Float) {
                    guard pts.count >= 4 else { return (.zero, 0.04, 0.02, 0) }
                    var minX: CGFloat = 1, maxX: CGFloat = 0, minY: CGFloat = 1, maxY: CGFloat = 0
                    var sx: CGFloat = 0, sy: CGFloat = 0
                    for p in pts {
                        minX = min(minX, p.x); maxX = max(maxX, p.x)
                        minY = min(minY, p.y); maxY = max(maxY, p.y)
                        sx += p.x; sy += p.y
                    }
                    let c = CGPoint(x: sx / CGFloat(pts.count), y: sy / CGFloat(pts.count))
                    let leftP = pts.min(by: { $0.x < $1.x }) ?? c
                    let rightP = pts.max(by: { $0.x < $1.x }) ?? c
                    let angle = Float(atan2(rightP.y - leftP.y, max(1e-4, rightP.x - leftP.x)))
                    return (c, max(0.025, maxX - minX), max(0.012, maxY - minY), angle)
                }

                let leftEye = eyeMetrics(convertPoints(lm.leftEye))
                let rightEye = eyeMetrics(convertPoints(lm.rightEye))
                let mouth = eyeMetrics(convertPoints(lm.outerLips))

                detected.append(
                    FaceMotionFeature(
                        faceBox: topLeftBox,
                        leftEyeCenter: leftEye.0, leftEyeWidth: leftEye.1, leftEyeHeight: leftEye.2, leftEyeAngle: leftEye.3,
                        rightEyeCenter: rightEye.0, rightEyeWidth: rightEye.1, rightEyeHeight: rightEye.2, rightEyeAngle: rightEye.3,
                        mouthCenter: mouth.0, mouthWidth: mouth.1, mouthHeight: mouth.2, mouthAngle: mouth.3
                    )
                )
            }

            let finalFaces = detected
            await MainActor.run {
                self.faces = finalFaces
                self.isDetectingFaces = false
                if let first = finalFaces.first, !self.hasSavedPreset {
                    if self.settings.hairClusters.count >= 2 {
                        self.settings.hairClusters[0].anchor = CGPoint(
                            x: max(0.05, first.faceBox.minX - first.faceBox.width * 0.05),
                            y: max(0.05, first.faceBox.midY - first.faceBox.height * 0.10)
                        )
                        self.settings.hairClusters[1].anchor = CGPoint(
                            x: min(0.95, first.faceBox.maxX + first.faceBox.width * 0.05),
                            y: max(0.05, first.faceBox.midY - first.faceBox.height * 0.10)
                        )
                    }
                }
                self.rebuildHairStrands()
                if self.settings.headMaskPNGData == nil {
                    self.generateAutoHeadMask(force: true)
                }
            }
        }
    }

    private func pseudoRand(_ seed: Int) -> Float {
        let x = sin(Float(seed) * 12.9898 + 78.233) * 43758.5453
        return x - floor(x)
    }

    func addHairCluster() {
        guard settings.hairClusters.count < 7 else { return }
        let idx = settings.hairClusters.count
        let offset = CGFloat(idx % 4) * 0.06
        let cluster = HairCluster(
            anchor: CGPoint(x: min(0.85, 0.38 + offset), y: min(0.75, 0.25 + offset)),
            rotation: 0,
            strandCount: 40
        )
        settings.hairClusters.append(cluster)
        selectedHairClusterID = cluster.id
    }

    func nudgeSelectedHairCluster(dx: CGFloat, dy: CGFloat) {
        guard let id = selectedHairClusterID,
              let idx = settings.hairClusters.firstIndex(where: { $0.id == id }) else { return }
        let cur = settings.hairClusters[idx].anchor
        settings.hairClusters[idx].anchor = CGPoint(
            x: min(0.96, max(0.04, cur.x + dx)),
            y: min(0.96, max(0.04, cur.y + dy))
        )
    }

    func deleteSelectedHairCluster() {
        guard settings.hairClusters.count > 1, let id = selectedHairClusterID else { return }
        selectedHairClusterID = nil
        settings.hairClusters.removeAll { $0.id == id }
        selectedHairClusterID = settings.hairClusters.first?.id
    }

    func addConfettiCannon() {
        guard settings.confettiCannons.count < 6 else { return }
        let idx = settings.confettiCannons.count
        let presetAnchors: [CGPoint] = [
            CGPoint(x: 0.14, y: 0.92),
            CGPoint(x: 0.86, y: 0.92),
            CGPoint(x: 0.50, y: 0.94),
            CGPoint(x: 0.28, y: 0.90),
            CGPoint(x: 0.72, y: 0.90),
            CGPoint(x: 0.50, y: 0.84)
        ]
        let presetAngles: [Float] = [-1.22, -1.92, -1.57, -1.35, -1.79, -1.57]
        let cannon = ConfettiCannon(
            anchor: presetAnchors[idx % presetAnchors.count],
            angle: presetAngles[idx % presetAngles.count]
        )
        settings.confettiCannons.append(cannon)
        selectedConfettiCannonID = cannon.id
    }

    func deleteSelectedConfettiCannon() {
        guard settings.confettiCannons.count > 1 else { return }
        let targetID = selectedConfettiCannonID ?? settings.confettiCannons.last?.id
        guard let id = targetID else { return }
        selectedConfettiCannonID = nil
        settings.confettiCannons.removeAll { $0.id == id }
        selectedConfettiCannonID = settings.confettiCannons.first?.id
    }

    /// Tạo sợi tóc con màu đen theo từng cụm (mỗi cụm tối đa 200 sợi, có tùy chọn gom gọn phần trên đầu)
    func rebuildHairStrands() {
        var strands: [HairStrandGPU] = []
        let faceH = Float(faces.first?.faceBox.height ?? 0.30)
        let scaleLen = max(0.55, min(1.45, faceH / 0.30))
        let clusters = settings.hairClusters
        guard !clusters.isEmpty else {
            hairStrands = []
            return
        }

        for (cIdx, cluster) in clusters.enumerated() {
            let count = min(200, max(5, cluster.strandCount))
            for sIdx in 0..<count {
                let seed = sIdx * 11 + cIdx * 97 + 17
                let r1 = pseudoRand(seed * 3 + 1)
                let r2 = pseudoRand(seed * 3 + 2)
                let r3 = pseudoRand(seed * 3 + 3)
                let r4 = pseudoRand(seed * 3 + 4)

                let isRightSide = cluster.anchor.x >= 0.5
                let hairRot = cluster.rotation
                let rawOffX: Float
                let rawOffY: Float
                if cluster.gatherRoot {
                    // Gom gọn phần gốc trên đầu để không tua ra ngoài
                    rawOffX = (r1 - 0.5) * 0.010
                    rawOffY = (r2 - 0.25) * 0.018
                } else {
                    rawOffX = (r1 - 0.5) * 0.055 + (isRightSide ? 0.015 : -0.015) * r2
                    rawOffY = (r2 - 0.35) * 0.14
                }
                let rc = cos(hairRot), rs = sin(hairRot)
                let rootOffsetX = rawOffX * rc - rawOffY * rs
                let rootOffsetY = rawOffX * rs + rawOffY * rc
                let rx = Float(min(0.97, max(0.03, cluster.anchor.x + CGFloat(rootOffsetX))))
                let ry = Float(min(0.97, max(0.03, cluster.anchor.y + CGFloat(rootOffsetY))))

                let sideSign: Float = isRightSide ? -1.0 : 1.0
                let baseAngle = Float.pi * 0.5 + hairRot + sideSign * (0.05 + (r3 - 0.35) * (cluster.gatherRoot ? 0.22 : 0.42))
                let spread = (r4 - 0.5) * (cluster.gatherRoot ? 0.68 : 0.55) + (isRightSide ? 0.10 : -0.10) * r1
                let len = (0.09 + r3 * 0.15) * scaleLen
                let thick: Float = 0.0008 + r4 * 0.0010
                let curl = (r1 - 0.5) * 0.48
                let opacity = 0.32 + r2 * 0.46

                strands.append(
                    HairStrandGPU(
                        root: SIMD2<Float>(rx, ry),
                        length: len,
                        baseAngle: baseAngle,
                        phase: r1 * 6.283 + r3 * 3.14,
                        thickness: thick,
                        curl: curl,
                        spread: spread,
                        opacity: opacity
                    )
                )
            }
        }
        hairStrands = strands
    }

    // MARK: - Spring-Damper Physics Step

    func stepSimulation(dt rawDt: Float) {
        guard isPlaying else { return }
        let dt = min(max(rawDt, 1.0 / 120.0), 1.0 / 24.0)
        simTime += Double(dt)
        windPhase += Double(dt * settings.windSpeed)

        if settings.driveMode == .off {
            for region in regions {
                var st = physicsMap[region.id] ?? RegionPhysicsState()
                st.dispX *= 0.82
                st.dispY *= 0.82
                st.velX = 0
                st.velY = 0
                physicsMap[region.id] = st
            }
            return
        }

        let autoEnabled = (settings.driveMode == .auto || settings.driveMode == .hybrid)
        let omega = 2.0 * Float.pi * (1.25 * settings.speed)
        let t = Float(simTime)

        let f = settings.elasticity
        let amp = (0.12 + 0.30 * f) * settings.intensity
        let friction = 0.60 * (1.0 - f)
        let stiffness = (1.0 - f) * (0.55 + 0.65 * settings.speed)
        let accMul = 0.10 + 3.0 * f * f

        for region in regions {
            var st = physicsMap[region.id] ?? RegionPhysicsState()

            if autoEnabled {
                let driveForce = 2.15 * settings.intensity * accMul
                switch settings.autoPattern {
                case .jogging:
                    let stepAngle = (omega * t) * 0.5
                    let jogWave = abs(sin(stepAngle)) * 2.0 - 0.85
                    let rebound = sin(omega * t) * 0.45
                    st.impulseY += (jogWave + rebound) * driveForce * dt
                    st.impulseX += sin(stepAngle + 0.4) * driveForce * 0.10 * dt
                case .bounce:
                    st.impulseY += sin(omega * t) * driveForce * dt
                case .sway:
                    st.impulseX += sin(omega * t) * driveForce * dt
                    st.impulseY += sin(omega * 2.0 * t) * driveForce * 0.16 * dt
                case .orbit:
                    st.impulseX += cos(omega * t) * driveForce * 0.85 * dt
                    st.impulseY += sin(omega * t) * driveForce * 0.85 * dt
                }
            }

            let damping = max(0.12, 1.0 - (0.1 + 8.0 * friction * friction) * dt)
            var vx = st.velX * damping
            var vy = st.velY * damping

            let impScale = 15.0 * dt * accMul
            vx += st.impulseX * impScale
            vy += st.impulseY * impScale
            st.impulseX = 0
            st.impulseY = 0

            let springK = -dt * (1.0 + 260.0 * stiffness * stiffness)
            vx += st.dispX * springK
            vy += st.dispY * springK

            var nx = st.dispX + vx * dt
            var ny = st.dispY + vy * dt

            let maxAmp = 0.05 + 0.45 * amp
            let boundR = region.boundaryRadius(dx: nx, dy: ny)
            let ratioSq = (nx * nx + ny * ny) / max(1e-6, boundR * boundR)
            if ratioSq > maxAmp * maxAmp {
                let ratio = sqrt(ratioSq)
                let clampScale = maxAmp / ratio
                nx *= clampScale
                ny *= clampScale

                let normX = nx / max(1e-5, ratio * boundR)
                let normY = ny / max(1e-5, ratio * boundR)
                let dot = vx * normX + vy * normY
                if dot > 0 {
                    let bounce = 0.5 + 0.5 * friction
                    vx -= normX * dot * (2.0 - bounce)
                    vy -= normY * dot * (2.0 - bounce)
                }
            }

            st.dispX = nx
            st.dispY = ny
            st.velX = vx
            st.velY = vy
            physicsMap[region.id] = st
        }
    }

    private func currentBlinkAmount(atTime t: Float) -> Float {
        guard settings.enableBlink else { return 0 }
        let period = max(1.2, settings.blinkInterval)
        let phase = t.truncatingRemainder(dividingBy: period)
        let blinkDur: Float = 0.25
        guard phase < blinkDur else { return 0 }
        let u = phase / blinkDur
        let curve: Float
        if u < 0.36 {
            curve = sin((u / 0.36) * (.pi / 2))
        } else if u < 0.50 {
            curve = 1.0
        } else {
            curve = cos(((u - 0.50) / 0.50) * (.pi / 2))
        }
        return curve * settings.blinkStrength
    }

    private func currentSmileAmount(atTime t: Float) -> Float {
        guard settings.enableSmile else { return 0 }
        let period = max(2.2, settings.smileInterval)
        let phase = t.truncatingRemainder(dividingBy: period)
        let smileDur: Float = 1.55
        guard phase < smileDur else { return 0 }
        let u = phase / smileDur
        let s = sin(u * .pi)
        return (s * s) * settings.smileIntensity
    }

    private func currentBreathAmount(atTime t: Float) -> Float {
        guard settings.enableBreathing, !settings.breathingDeleted else { return 0 }
        let period = max(1.8, 3.8 / max(0.3, settings.breathingSpeed))
        let phase = (t / period) * 2.0 * .pi
        return (0.5 - 0.5 * cos(phase)) * settings.breathingIntensity
    }

    private func currentHeadTurnAmount(atTime t: Float) -> Float {
        guard settings.enableHeadTurn else { return 0 }
        let spd = max(0.2, settings.headTurnSpeed)
        let maxRad = settings.headTurnAngle * 0.14
        switch settings.headTurnDirection {
        case 1:
            // Xoay nhẹ qua Trái rồi trở lại vị trí cũ theo chu kỳ
            let p = t * spd * 1.45
            return -(0.5 - 0.5 * cos(p)) * maxRad
        case 2:
            // Xoay nhẹ qua Phải rồi trở lại vị trí cũ theo chu kỳ
            let p = t * spd * 1.45
            return (0.5 - 0.5 * cos(p)) * maxRad
        default:
            // Xoay luân phiên Trái <-> Phải mượt mà
            return sin(t * spd * 1.25) * maxRad
        }
    }

    var activeVoiceURL: URL? {
        guard let name = settings.voiceFilename, !name.isEmpty else { return nil }
        let vURL = DataManager.shared.voicesDirectoryURL.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: vURL.path) { return vURL }
        let mURL = DataManager.shared.musicDirectoryURL.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: mURL.path) { return mURL }
        return nil
    }

    func reloadVoiceEnvelopeIfNeeded() {
        guard settings.enableLipSync, let url = activeVoiceURL else {
            loadedVoiceKey = nil
            voiceEnvelope = []
            voiceDuration = 0
            return
        }
        let key = url.path
        if loadedVoiceKey == key, !voiceEnvelope.isEmpty { return }
        loadedVoiceKey = key

        Task.detached(priority: .userInitiated) {
            let result = Self.extractAudioEnvelope(from: url, sampleRateHz: 30.0)
            await MainActor.run {
                self.voiceEnvelope = result.envelope
                self.voiceDuration = result.duration
            }
        }
    }

    nonisolated private static func extractAudioEnvelope(from url: URL, sampleRateHz: Double) -> (envelope: [Float], duration: Double) {
        guard let audioFile = try? AVAudioFile(forReading: url) else {
            return ([], 0)
        }
        let sr = audioFile.processingFormat.sampleRate
        let totalFrames = AVAudioFrameCount(audioFile.length)
        guard sr > 0, totalFrames > 0 else { return ([], 0) }
        let duration = Double(totalFrames) / sr
        let framesPerBin = max(1, Int((sr / sampleRateHz).rounded()))

        guard let buffer = AVAudioPCMBuffer(pcmFormat: audioFile.processingFormat, frameCapacity: AVAudioFrameCount(framesPerBin)) else {
            return ([], 0)
        }

        var bins: [Float] = []
        var maxPeak: Float = 0.001
        while audioFile.framePosition < audioFile.length {
            buffer.frameLength = 0
            do {
                try audioFile.read(into: buffer)
            } catch {
                break
            }
            let count = Int(buffer.frameLength)
            if count == 0 { break }
            var sumSq: Float = 0
            if let ch0 = buffer.floatChannelData?[0] {
                for i in 0..<count {
                    let s = ch0[i]
                    sumSq += s * s
                }
            }
            let rms = sqrt(sumSq / Float(count))
            if rms > maxPeak { maxPeak = rms }
            bins.append(rms)
        }

        // Chuẩn hóa 0..1 và làm mượt nhẹ để khẩu hình mở tự nhiên
        var smoothed: [Float] = []
        smoothed.reserveCapacity(bins.count)
        var prev: Float = 0
        for raw in bins {
            let norm = min(1.0, max(0.0, (raw / max(0.015, maxPeak * 0.85)) * 1.15))
            let gated = norm < 0.06 ? 0.0 : norm
            let smooth = prev * 0.42 + gated * 0.58
            prev = smooth
            smoothed.append(smooth)
        }
        return (smoothed, duration)
    }

    private func currentMouthOpenAmount(atTime t: Float) -> Float {
        guard settings.enableLipSync else { return 0 }
        let sampleTime = currentVoicePlaybackTime ?? Double(t)
        if !voiceEnvelope.isEmpty, voiceDuration > 0.05 {
            let wrapped = sampleTime.truncatingRemainder(dividingBy: voiceDuration)
            let frac = max(0, min(0.9999, wrapped / voiceDuration))
            let idx = min(voiceEnvelope.count - 1, max(0, Int(frac * Double(voiceEnvelope.count))))
            return min(1.4, voiceEnvelope[idx] * settings.lipSyncIntensity)
        }
        // Fallback nếu chưa chọn file âm thanh: khẩu hình nói nhẹ theo nhịp
        let syllable = max(0, sin(t * 9.5) * 0.6 + sin(t * 14.3) * 0.4)
        return Float(syllable) * 0.45 * settings.lipSyncIntensity
    }

    // MARK: - Metal Rendering (Pass 1: Warp + Pass 2: VFX 200 Hair Strands)

    func render(to drawable: CAMetalDrawable, viewportSize: CGSize) {
        guard let commandQueue,
              let pipelineState,
              let sourceTexture,
              let cmdBuffer = commandQueue.makeCommandBuffer() else { return }

        let passDesc = MTLRenderPassDescriptor()
        passDesc.colorAttachments[0].texture = drawable.texture
        passDesc.colorAttachments[0].loadAction = .clear
        passDesc.colorAttachments[0].storeAction = .store
        passDesc.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

        if let encoder = cmdBuffer.makeRenderCommandEncoder(descriptor: passDesc) {
            encodeRenderPasses(encoder: encoder, time: Float(simTime), windTime: Float(windPhase))
            encoder.endEncoding()
        }

        cmdBuffer.present(drawable)
        cmdBuffer.commit()
    }

    private func encodeRenderPasses(encoder: MTLRenderCommandEncoder, time: Float, windTime: Float) {
        guard let pipelineState, let sourceTexture else { return }

        var regionArray: [MotionRegionGPU] = []
        var polarTable = [Float](repeating: 0.12, count: 17 * 360)

        for (idx, r) in regions.prefix(16).enumerated() {
            let st = physicsMap[r.id] ?? RegionPhysicsState()
            regionArray.append(MotionRegionGPU(
                center: SIMD2<Float>(Float(r.center.x), Float(r.center.y)),
                radius: SIMD2<Float>(Float(r.radiusX), Float(r.radiusY)),
                disp: SIMD2<Float>(st.dispX, st.dispY),
                rotation: r.rotation,
                softness: settings.softness,
                isFreehand: r.kind == .freehand ? 1.0 : 0.0,
                regionIndex: Int32(idx)
            ))
            if r.kind == .freehand && r.polarRadii.count == 360 {
                let base = idx * 360
                for d in 0..<360 {
                    polarTable[base + d] = r.polarRadii[d]
                }
            }
        }
        let hasFreehandBreathing = settings.enableBreathing
            && !settings.breathingDeleted
            && settings.breathingFreehandPoints.count >= 3
            && settings.breathingPolarRadii.count == 360
        if hasFreehandBreathing {
            let base = 16 * 360
            for d in 0..<360 {
                polarTable[base + d] = settings.breathingPolarRadii[d]
            }
        }
        if regionArray.isEmpty {
            regionArray.append(MotionRegionGPU(center: .zero, radius: SIMD2<Float>(0.1, 0.1), disp: .zero, rotation: 0, softness: 0.6, isFreehand: 0, regionIndex: 0))
        }

        let blink = currentBlinkAmount(atTime: time)
        let smile = currentSmileAmount(atTime: time)
        let breath = currentBreathAmount(atTime: time)
        let headTurn = currentHeadTurnAmount(atTime: time)
        let mouthOpen = currentMouthOpenAmount(atTime: time)

        let customChestC = resolvedChestCenter()
        let customChestS = resolvedChestSize()

        var faceArray: [FaceMotionGPU] = faces.prefix(4).enumerated().map { idx, f in
            let chestC = (idx == 0)
                ? SIMD2<Float>(Float(customChestC.x), Float(customChestC.y))
                : SIMD2<Float>(Float(f.faceBox.midX), Float(min(0.92, f.faceBox.maxY + f.faceBox.height * 0.70)))
            let chestS = (idx == 0)
                ? SIMD2<Float>(hasFreehandBreathing ? -Float(customChestS.width) : Float(customChestS.width), Float(customChestS.height))
                : SIMD2<Float>(Float(max(0.18, f.faceBox.width * 1.25)), Float(max(0.14, f.faceBox.height * 0.85)))
            return FaceMotionGPU(
                leftEyeCenter: SIMD2<Float>(Float(f.leftEyeCenter.x), Float(f.leftEyeCenter.y)),
                leftEyeSize: SIMD2<Float>(Float(f.leftEyeWidth), Float(f.leftEyeHeight)),
                rightEyeCenter: SIMD2<Float>(Float(f.rightEyeCenter.x), Float(f.rightEyeCenter.y)),
                rightEyeSize: SIMD2<Float>(Float(f.rightEyeWidth), Float(f.rightEyeHeight)),
                mouthCenter: SIMD2<Float>(Float(f.mouthCenter.x), Float(f.mouthCenter.y)),
                mouthSize: SIMD2<Float>(Float(f.mouthWidth), Float(f.mouthHeight)),
                chestCenter: chestC,
                chestSize: chestS,
                leftEyeAngle: f.leftEyeAngle,
                rightEyeAngle: f.rightEyeAngle,
                mouthAngle: f.mouthAngle,
                blinkAmount: blink,
                smileAmount: smile,
                breathAmount: breath,
                headTurnAmount: headTurn,
                mouthOpenAmount: mouthOpen
            )
        }

        // Nếu không nhận diện được khuôn mặt nhưng người dùng bật nhịp thở -> dùng vùng ngực đã chọn
        if faceArray.isEmpty && settings.enableBreathing && !settings.breathingDeleted {
            faceArray.append(FaceMotionGPU(
                leftEyeCenter: .zero, leftEyeSize: .zero,
                rightEyeCenter: .zero, rightEyeSize: .zero,
                mouthCenter: .zero, mouthSize: .zero,
                chestCenter: SIMD2<Float>(Float(customChestC.x), Float(customChestC.y)),
                chestSize: SIMD2<Float>(hasFreehandBreathing ? -Float(customChestS.width) : Float(customChestS.width), Float(customChestS.height)),
                leftEyeAngle: 0, rightEyeAngle: 0, mouthAngle: 0,
                blinkAmount: 0, smileAmount: 0, breathAmount: breath,
                headTurnAmount: 0, mouthOpenAmount: 0
            ))
        }

        let actualFaceCount = Int32(faceArray.count)
        if faceArray.isEmpty {
            faceArray.append(FaceMotionGPU(
                leftEyeCenter: .zero, leftEyeSize: .zero,
                rightEyeCenter: .zero, rightEyeSize: .zero,
                mouthCenter: .zero, mouthSize: .zero,
                chestCenter: .zero, chestSize: .zero,
                leftEyeAngle: 0, rightEyeAngle: 0, mouthAngle: 0,
                blinkAmount: 0, smileAmount: 0, breathAmount: 0,
                headTurnAmount: 0, mouthOpenAmount: 0
            ))
        }

        var uniforms = MotionFrameUniforms(
            imageSize: SIMD2<Float>(Float(imageSize.width), Float(imageSize.height)),
            regionCount: Int32(min(regions.count, 16)),
            faceCount: actualFaceCount,
            windTime: windTime,
            windAmount: settings.enableWind ? settings.windIntensity : 0,
            windDir: settings.windDirection.sign,
            vfxTime: time,
            hairColor: blackHairColor,
            vfxFlags: SIMD4<Float>(
                settings.vfxFog ? settings.vfxFogIntensity : 0.0,
                settings.vfxSunClouds ? settings.vfxSunCloudsIntensity : 0.0,
                settings.vfxFlash ? settings.vfxFlashIntensity : 0.0,
                settings.vfxSnow ? settings.vfxSnowIntensity : 0.0
            ),
            vfxExtra: SIMD4<Float>(
                settings.vfxRain ? settings.vfxRainIntensity : 0.0,
                settings.vfxLeaves ? settings.vfxLeavesIntensity : 0.0,
                settings.vfxFogHeight,
                settings.vfxFireworks ? settings.vfxFireworksIntensity : 0.0
            )
        )

        // Pass 1: Background + Warp + Face + Breathing + Atmospheric VFX
        encoder.setRenderPipelineState(pipelineState)
        encoder.setFragmentTexture(sourceTexture, index: 0)
        encoder.setFragmentTexture(headMaskTexture, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<MotionFrameUniforms>.stride, index: 0)
        encoder.setFragmentBytes(regionArray, length: MemoryLayout<MotionRegionGPU>.stride * regionArray.count, index: 1)
        if let polarBuffer {
            memcpy(polarBuffer.contents(), polarTable, MemoryLayout<Float>.stride * polarTable.count)
            encoder.setFragmentBuffer(polarBuffer, offset: 0, index: 2)
        }
        encoder.setFragmentBytes(faceArray, length: MemoryLayout<FaceMotionGPU>.stride * faceArray.count, index: 3)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)

        // Pass 2: VFX Tóc con màu đen bay tự nhiên (lên tới 1400 sợi qua MTLBuffer)
        let activeCount = settings.enableWind ? min(hairStrands.count, 1400) : 0
        if activeCount > 0, let hairPipelineState, let strandBuffer {
            let activeStrands = Array(hairStrands.prefix(activeCount))
            activeStrands.withUnsafeBytes { ptr in
                if let src = ptr.baseAddress {
                    memcpy(strandBuffer.contents(), src, ptr.count)
                }
            }
            encoder.setRenderPipelineState(hairPipelineState)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<MotionFrameUniforms>.stride, index: 0)
            encoder.setVertexBuffer(strandBuffer, offset: 0, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<MotionFrameUniforms>.stride, index: 0)
            encoder.drawPrimitives(
                type: .triangleStrip,
                vertexStart: 0,
                vertexCount: 24,
                instanceCount: activeStrands.count
            )
        }

        // Pass 3: VFX Lá vàng thu rơi theo chiều gió random (Lá thật 3D flip)
        if settings.vfxLeaves, let leafPipelineState {
            let leafCount = min(160, max(5, settings.vfxLeavesCount))
            encoder.setRenderPipelineState(leafPipelineState)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<MotionFrameUniforms>.stride, index: 0)
            encoder.drawPrimitives(
                type: .triangleStrip,
                vertexStart: 0,
                vertexCount: 4,
                instanceCount: leafCount
            )
        }

        // Pass 4: VFX Cuộn khói 3D thổi bay cuồn cuộn (40 luồng khói sân khấu)
        if settings.vfxFog, let smokePipelineState {
            encoder.setRenderPipelineState(smokePipelineState)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<MotionFrameUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<MotionFrameUniforms>.stride, index: 0)
            encoder.drawPrimitives(
                type: .triangleStrip,
                vertexStart: 0,
                vertexCount: 4,
                instanceCount: 40
            )
        }

        // Pass 5: VFX Ống pháo hoa giấy bắn lên cao rồi rơi tơi tả (tới 360 mảnh 3D đa sắc)
        if settings.vfxFireworks, let confettiPipelineState {
            let cannons = settings.confettiCannons.isEmpty
                ? [ConfettiCannon(anchor: CGPoint(x: 0.5, y: 0.94), angle: -Float.pi * 0.5)]
                : settings.confettiCannons
            let cannonArray: [ConfettiCannonGPU] = cannons.enumerated().map { idx, cn in
                ConfettiCannonGPU(
                    origin: SIMD2<Float>(Float(cn.anchor.x), Float(cn.anchor.y)),
                    angle: cn.angle,
                    delay: Float(idx) / Float(max(1, cannons.count))
                )
            }
            var cannonCount = Int32(cannonArray.count)
            let count = min(360, max(120, Int((settings.vfxFireworksIntensity * 220.0).rounded())))
            encoder.setRenderPipelineState(confettiPipelineState)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<MotionFrameUniforms>.stride, index: 0)
            encoder.setVertexBytes(cannonArray, length: MemoryLayout<ConfettiCannonGPU>.stride * cannonArray.count, index: 1)
            encoder.setVertexBytes(&cannonCount, length: MemoryLayout<Int32>.stride, index: 2)
            encoder.drawPrimitives(
                type: .triangleStrip,
                vertexStart: 0,
                vertexCount: 4,
                instanceCount: count
            )
        }
    }

    // MARK: - Export MP4

    func exportMP4(
        resolutionHeight: Int,
        fps: Int = 30,
        durationSeconds: Double,
        progressHandler: @escaping (Double) -> Void
    ) async throws -> URL {
        guard let device, let commandQueue, pipelineState != nil, sourceTexture != nil else {
            throw NSError(domain: "PhotoMotion", code: -1, userInfo: [NSLocalizedDescriptionKey: "Thiết bị không hỗ trợ Metal render."])
        }

        let aspect = imageSize.width / max(1, imageSize.height)
        let targetH: Int
        let targetW: Int
        if imageSize.height >= imageSize.width {
            targetH = resolutionHeight
            targetW = max(2, Int((CGFloat(resolutionHeight) * aspect).rounded()) & ~1)
        } else {
            targetW = resolutionHeight
            targetH = max(2, Int((CGFloat(resolutionHeight) / max(0.01, aspect)).rounded()) & ~1)
        }

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("motion_\(Int(Date().timeIntervalSince1970)).mp4")
        try? FileManager.default.removeItem(at: outURL)

        let writer = try AVAssetWriter(outputURL: outURL, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: targetW,
            AVVideoHeightKey: targetH,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: resolutionHeight >= 1080 ? 10_000_000 : 5_500_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false

        let pixelAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: targetW,
            kCVPixelBufferHeightKey as String: targetH,
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: pixelAttrs)
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let texDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: targetW,
            height: targetH,
            mipmapped: false
        )
        texDesc.usage = [.renderTarget, .shaderRead]
        guard let offscreenTex = device.makeTexture(descriptor: texDesc) else {
            throw NSError(domain: "PhotoMotion", code: -2, userInfo: [NSLocalizedDescriptionKey: "Không thể tạo bộ đệm render GPU."])
        }

        let savedPhysics = physicsMap
        let savedSimTime = simTime
        let savedWindPhase = windPhase
        let savedPlaying = isPlaying
        let savedMode = settings.driveMode

        isPlaying = true
        if settings.driveMode == .sensor {
            settings.driveMode = .auto
        }
        resetDisplacements()
        simTime = 0
        windPhase = 0

        let totalFrames = max(1, Int((durationSeconds * Double(fps)).rounded()))
        let dt = Float(1.0 / Double(fps))
        let bytesPerRow = targetW * 4
        var rawBytes = [UInt8](repeating: 0, count: bytesPerRow * targetH)

        for frameIdx in 0..<totalFrames {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
            }

            stepSimulation(dt: dt)

            guard let cmdBuffer = commandQueue.makeCommandBuffer() else { continue }
            let passDesc = MTLRenderPassDescriptor()
            passDesc.colorAttachments[0].texture = offscreenTex
            passDesc.colorAttachments[0].loadAction = .clear
            passDesc.colorAttachments[0].storeAction = .store
            passDesc.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

            if let encoder = cmdBuffer.makeRenderCommandEncoder(descriptor: passDesc) {
                encodeRenderPasses(encoder: encoder, time: Float(simTime), windTime: Float(windPhase))
                encoder.endEncoding()
            }
            cmdBuffer.commit()
            cmdBuffer.waitUntilCompleted()

            offscreenTex.getBytes(
                &rawBytes,
                bytesPerRow: bytesPerRow,
                from: MTLRegionMake2D(0, 0, targetW, targetH),
                mipmapLevel: 0
            )

            var pixelBuffer: CVPixelBuffer?
            if let pool = adaptor.pixelBufferPool {
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
            }
            if let pb = pixelBuffer {
                CVPixelBufferLockBaseAddress(pb, [])
                if let baseAddr = CVPixelBufferGetBaseAddress(pb) {
                    let dstBPR = CVPixelBufferGetBytesPerRow(pb)
                    if dstBPR == bytesPerRow {
                        rawBytes.withUnsafeBytes { ptr in
                            if let src = ptr.baseAddress {
                                memcpy(baseAddr, src, bytesPerRow * targetH)
                            }
                        }
                    } else {
                        rawBytes.withUnsafeBytes { ptr in
                            if let src = ptr.baseAddress {
                                for row in 0..<targetH {
                                    memcpy(baseAddr.advanced(by: row * dstBPR), src.advanced(by: row * bytesPerRow), bytesPerRow)
                                }
                            }
                        }
                    }
                }
                CVPixelBufferUnlockBaseAddress(pb, [])
                let pts = CMTime(value: CMTimeValue(frameIdx), timescale: CMTimeScale(fps))
                adaptor.append(pb, withPresentationTime: pts)
            }

            if frameIdx % 3 == 0 || frameIdx == totalFrames - 1 {
                progressHandler(Double(frameIdx + 1) / Double(totalFrames))
            }
        }

        physicsMap = savedPhysics
        simTime = savedSimTime
        windPhase = savedWindPhase
        isPlaying = savedPlaying
        settings.driveMode = savedMode

        input.markAsFinished()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            writer.finishWriting {
                cont.resume()
            }
        }
        return outURL
    }

    private static func downsampleAndNormalize(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let maxSide = max(image.size.width, image.size.height)
        let scale = (maxSide > maxDimension && maxSide > 0) ? (maxDimension / maxSide) : 1.0
        if image.imageOrientation == .up && scale >= 0.99 {
            return image
        }
        let targetSize = CGSize(
            width: max(2, (image.size.width * scale).rounded()),
            height: max(2, (image.size.height * scale).rounded())
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }
}
