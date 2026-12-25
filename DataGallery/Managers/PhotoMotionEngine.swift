import Foundation
import UIKit
import CoreMotion
import Vision
import Metal
import MetalKit
import AVFoundation
import Photos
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

/// Một vùng chuyển động đàn hồi (vòng tròn, elip hoặc vùng vẽ tay tự do)
struct MotionRegion: Identifiable, Codable {
    let id: UUID
    var kind: MotionRegionKind
    var center: CGPoint
    var radiusX: CGFloat
    var radiusY: CGFloat
    var freehandPoints: [CGPoint] = []
    var polarRadii: [Float] = Array(repeating: 0.12, count: 360)

    init(
        id: UUID = UUID(),
        kind: MotionRegionKind = .circle,
        center: CGPoint,
        radiusX: CGFloat = 0.13,
        radiusY: CGFloat = 0.13,
        freehandPoints: [CGPoint] = []
    ) {
        self.id = id
        self.kind = kind
        self.center = center
        self.radiusX = radiusX
        self.radiusY = radiusY
        self.freehandPoints = freehandPoints
        if kind == .freehand && freehandPoints.count >= 3 {
            recomputePolarLookup()
        }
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
            let ang = atan2(dy, dx)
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

struct MotionSettings: Codable {
    var driveMode: MotionDriveMode = .auto
    var autoPattern: MotionAutoPattern = .jogging
    var intensity: Float = 1.0       // 0.1 ... 2.0
    var speed: Float = 1.0           // 0.25 ... 3.0
    /// Độ đàn hồi & độ mượt viền áp dụng đồng nhất cho TẤT CẢ các vòng tròn
    var elasticity: Float = 0.72     // 0.15 ... 1.0
    var softness: Float = 0.55       // 0.1 ... 1.0

    // Chớp mắt
    var enableBlink: Bool = false
    var blinkInterval: Float = 3.0   // giây
    var blinkStrength: Float = 1.15  // 0.4 ... 1.6

    // Mỉm cười lặp nhẹ theo chu kỳ (mặc định nghỉ -> cười nhẹ -> trở về mặc định)
    var enableSmile: Bool = false
    var smileIntensity: Float = 0.45 // 0.1 ... 1.0
    var smileInterval: Float = 4.2   // giây giữa mỗi lần cười nhẹ

    // VFX sợi tóc con bay bay (render phần cứng Metal, không làm méo ảnh nền)
    var enableWind: Bool = false
    var windStrandCount: Int = 8     // 3 ... 14 sợi tóc con
    var windIntensity: Float = 0.60  // 0.1 ... 1.5
    var windSpeed: Float = 1.0       // 0.3 ... 2.5
    var windDirection: WindDirection = .right

    var exportDuration: Double = 6.0 // giây
}

// MARK: - Lưu trữ cấu hình Motion cho từng ảnh (ẩn trong .vault_data/.motion_presets)

struct MotionPresetData: Codable {
    var version: Int = 1
    var regions: [MotionRegion]
    var settings: MotionSettings
    var faces: [FaceMotionFeature]
    var updatedAt: Date = Date()
}

enum MotionPresetStore {
    private static var presetsDirectoryURL: URL {
        DataManager.secureDataDirectoryURL.appendingPathComponent(".motion_presets", isDirectory: true)
    }

    private static func presetURL(for imageURL: URL) -> URL {
        let baseStd = DataManager.secureDataDirectoryURL.standardizedFileURL.path
        let imgStd = imageURL.standardizedFileURL.path
        let keySource: String
        if imgStd.hasPrefix(baseStd + "/") {
            keySource = String(imgStd.dropFirst(baseStd.count + 1))
        } else {
            keySource = imageURL.lastPathComponent
        }
        let safeKey = Data(keySource.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "=", with: "")
        return presetsDirectoryURL.appendingPathComponent("\(safeKey).motion.json")
    }

    static func hasPreset(for imageURL: URL) -> Bool {
        FileManager.default.fileExists(atPath: presetURL(for: imageURL).path)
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
            return true
        } catch {
            return false
        }
    }

    static func deletePreset(for imageURL: URL) {
        try? FileManager.default.removeItem(at: presetURL(for: imageURL))
    }
}

// MARK: - Metal Uniforms

struct MotionRegionGPU {
    var center: SIMD2<Float>
    var radius: SIMD2<Float>
    var disp: SIMD2<Float>
    var softness: Float
    var isFreehand: Float
    var regionIndex: Int32
    var padding: Int32 = 0
}

struct FaceMotionGPU {
    var leftEyeCenter: SIMD2<Float>
    var leftEyeSize: SIMD2<Float>
    var rightEyeCenter: SIMD2<Float>
    var rightEyeSize: SIMD2<Float>
    var mouthCenter: SIMD2<Float>
    var mouthSize: SIMD2<Float>
    var leftEyeAngle: Float
    var rightEyeAngle: Float
    var mouthAngle: Float
    var blinkAmount: Float
    var smileAmount: Float
    var padding: SIMD3<Float> = .zero
}

struct HairStrandGPU {
    var root: SIMD2<Float>
    var length: Float
    var baseAngle: Float
    var phase: Float
    var thickness: Float
    var curl: Float
    var opacity: Float
}

struct MotionFrameUniforms {
    var imageSize: SIMD2<Float>
    var regionCount: Int32
    var faceCount: Int32
    var windTime: Float
    var windAmount: Float
    var windDir: Float
    var strandCount: Int32
    var hairColor: SIMD4<Float>
}

// MARK: - Metal Shader Source (60 FPS Warp + Blink/Smile + GPU VFX Hair Strands)

private let motionMetalShaderSource = """
#include <metal_stdlib>
using namespace metal;

struct MotionRegionGPU {
    float2 center;
    float2 radius;
    float2 disp;
    float softness;
    float isFreehand;
    int regionIndex;
    int padding;
};

struct FaceMotionGPU {
    float2 leftEyeCenter;
    float2 leftEyeSize;
    float2 rightEyeCenter;
    float2 rightEyeSize;
    float2 mouthCenter;
    float2 mouthSize;
    float leftEyeAngle;
    float rightEyeAngle;
    float mouthAngle;
    float blinkAmount;
    float smileAmount;
    float3 padding;
};

struct HairStrandGPU {
    float2 root;
    float length;
    float baseAngle;
    float phase;
    float thickness;
    float curl;
    float opacity;
};

struct MotionFrameUniforms {
    float2 imageSize;
    int regionCount;
    int faceCount;
    float windTime;
    float windAmount;
    float windDir;
    int strandCount;
    float4 hairColor;
};

struct VertexOut {
    float4 position [[position]];
    float2 texCoord;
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

inline float distPointToSegment(float2 p, float2 a, float2 b, thread float &outT) {
    float2 pa = p - a;
    float2 ba = b - a;
    float denom = max(1e-7, dot(ba, ba));
    float h = clamp(dot(pa, ba) / denom, 0.0, 1.0);
    outT = h;
    return length(pa - ba * h);
}

fragment float4 motionFragmentShader(
    VertexOut in [[stage_in]],
    texture2d<float> sourceTexture [[texture(0)]],
    constant MotionFrameUniforms &uniforms [[buffer(0)]],
    constant MotionRegionGPU *regions [[buffer(1)]],
    constant float *polarTable [[buffer(2)]],
    constant FaceMotionGPU *faces [[buffer(3)]],
    constant HairStrandGPU *strands [[buffer(4)]]
) {
    constexpr sampler texSampler(mag_filter::linear, min_filter::linear, address::clamp_to_edge);

    float2 uv = in.texCoord;
    float2 totalOffset = float2(0.0);
    float aspect = uniforms.imageSize.x / max(1.0, uniforms.imageSize.y);

    // 1. Vùng đàn hồi đồng nhất
    for (int i = 0; i < uniforms.regionCount; i++) {
        MotionRegionGPU r = regions[i];
        float2 d = uv - r.center;
        float rNorm = 1.0;

        if (r.isFreehand > 0.5) {
            float dist = length(d);
            float bound = max(0.02, samplePolarRadius(polarTable, r.regionIndex, d));
            rNorm = clamp(dist / bound, 0.0, 1.0);
        } else {
            float2 normD = d / max(float2(0.02), r.radius);
            rNorm = clamp(length(normD), 0.0, 1.0);
        }

        if (rNorm < 1.0) {
            float s = r.softness * 1.5 + 0.5;
            float p = s * s + 0.75;
            float w = 1.0 - pow(rNorm, p);
            totalOffset += w * r.disp;
        }
    }

    float2 sampleUV = uv - totalOffset;
    float eyeLidShade = 0.0;

    // 2. Chớp mắt & Mỉm cười tự nhiên
    for (int f = 0; f < uniforms.faceCount; f++) {
        FaceMotionGPU face = faces[f];

        if (face.blinkAmount > 0.005) {
            for (int e = 0; e < 2; e++) {
                float2 eCenter = (e == 0) ? face.leftEyeCenter : face.rightEyeCenter;
                float2 eSize = (e == 0) ? face.leftEyeSize : face.rightEyeSize;
                float eAngle = (e == 0) ? face.leftEyeAngle : face.rightEyeAngle;

                float2 d = sampleUV - eCenter;
                d.x *= aspect;
                float2 local = rotate2D(d, -eAngle);

                float rx = max(0.015, eSize.x * aspect * 0.92);
                float ry = max(0.012, eSize.y * 1.85);

                float nx = local.x / rx;
                float ny = local.y / ry;
                float dist2 = nx * nx + ny * ny;

                if (dist2 < 1.0) {
                    float falloff = pow(1.0 - dist2, 1.25);
                    float blink = face.blinkAmount;
                    float pull = (ny < 0.05)
                        ? ((0.18 - ny) * ry * 1.05 * blink)
                        : (-ny * ry * 0.35 * blink);
                    float2 localShift = float2(0.0, pull * falloff);
                    float2 worldShift = rotate2D(localShift, eAngle);
                    worldShift.x /= aspect;
                    sampleUV -= worldShift;

                    float lidBand = exp(-pow((ny - 0.14) * 2.8, 2.0)) * (1.0 - clamp(abs(nx), 0.0, 1.0));
                    eyeLidShade = max(eyeLidShade, lidBand * clamp(blink, 0.0, 1.2) * 0.22);
                }
            }
        }

        // Mỉm cười nhẹ nhàng (chỉ nhếch nhẹ khóe môi, không làm méo răng/môi)
        if (face.smileAmount > 0.005) {
            float2 d = sampleUV - face.mouthCenter;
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
                sampleUV -= worldShift;
            }
        }
    }

    float4 color = sourceTexture.sample(texSampler, clamp(sampleUV, float2(0.001), float2(0.999)));
    if (eyeLidShade > 0.001) {
        color.rgb *= (1.0 - eyeLidShade);
    }

    // 3. VFX Sợi tóc con bay bay (render đường cong mảnh anti-aliased bằng GPU, giữ nguyên ảnh nền)
    if (uniforms.strandCount > 0 && uniforms.windAmount > 0.005) {
        float2 pAspect = float2(uv.x * aspect, uv.y);
        float t = uniforms.windTime;
        float dir = uniforms.windDir;
        float hairOverlayAlpha = 0.0;

        for (int i = 0; i < uniforms.strandCount; i++) {
            HairStrandGPU st = strands[i];
            float2 rootA = float2(st.root.x * aspect, st.root.y);

            // Kiểm tra bounding box nhanh trước khi tính đường cong
            float maxR = st.length * 1.25;
            if (abs(pAspect.x - rootA.x) > maxR || abs(pAspect.y - rootA.y) > maxR) {
                continue;
            }

            float2 prevPt = rootA;
            float minDist = 10.0;
            float bestS = 0.0;

            const int SEGS = 6;
            for (int seg = 1; seg <= SEGS; seg++) {
                float s = float(seg) / float(SEGS);
                float sway = sin(t * 2.4 + st.phase - s * 3.2) * 0.22 * uniforms.windAmount * s * s;
                float flutter = cos(t * 4.5 + st.phase * 1.7 - s * 5.0) * 0.09 * uniforms.windAmount * s * s;
                float windBend = dir * (0.28 * uniforms.windAmount) * (s * s);
                float ang = st.baseAngle + st.curl * s + sway + flutter + windBend;

                // Điểm dọc theo sợi tóc uốn cong
                float segLen = st.length / float(SEGS);
                float2 nextPt = prevPt + float2(cos(ang), sin(ang)) * segLen;

                float localT = 0.0;
                float d = distPointToSegment(pAspect, prevPt, nextPt, localT);
                if (d < minDist) {
                    minDist = d;
                    bestS = (float(seg - 1) + localT) / float(SEGS);
                }
                prevPt = nextPt;
            }

            // Độ dày mảnh dần về ngọn tóc + mờ nhẹ ở gốc và ngọn
            float halfW = st.thickness * (1.0 - 0.65 * bestS);
            float aa = 0.0012;
            float edge = 1.0 - smoothstep(max(0.0002, halfW - aa), halfW + aa, minDist);
            if (edge > 0.001) {
                float fadeRoot = smoothstep(0.0, 0.16, bestS);
                float fadeTip = 1.0 - smoothstep(0.65, 1.0, bestS);
                float alpha = edge * fadeRoot * fadeTip * st.opacity;
                hairOverlayAlpha = max(hairOverlayAlpha, alpha);
            }
        }

        if (hairOverlayAlpha > 0.001) {
            color.rgb = mix(color.rgb, uniforms.hairColor.rgb, clamp(hairOverlayAlpha, 0.0, 0.85));
        }
    }

    return color;
}
"""

// MARK: - CoreMotion + Physics + Metal Renderer Engine

@MainActor
final class PhotoMotionEngine: ObservableObject {
    /// Chỉ publish khi cấu trúc vùng / khuôn mặt / cài đặt thay đổi, KHÔNG publish ở 60 FPS!
    @Published var regions: [MotionRegion] = []
    @Published var selectedRegionID: UUID?
    @Published var faces: [FaceMotionFeature] = []
    @Published var settings = MotionSettings()
    @Published var isPlaying: Bool = true
    @Published var isDetectingFaces: Bool = false
    @Published var hasSavedPreset: Bool = false

    let sourceImage: UIImage
    let sourceURL: URL?
    let imageSize: CGSize

    /// Trạng thái vật lý 60 FPS tách riêng để thanh trượt/picker luôn mượt
    private var physicsMap: [UUID: RegionPhysicsState] = [:]
    private var hairStrands: [HairStrandGPU] = []
    private var sampledHairColor = SIMD4<Float>(0.12, 0.09, 0.07, 1.0)

    private let motionManager = CMMotionManager()
    private var lastAccel = CMAcceleration(x: 0, y: 0, z: 0)
    private var hasLastAccel = false
    private var simTime: Double = 0
    private var windPhase: Double = 0

    let device: MTLDevice?
    private let commandQueue: MTLCommandQueue?
    private var pipelineState: MTLRenderPipelineState?
    private var sourceTexture: MTLTexture?

    init(image: UIImage, sourceURL: URL? = nil) {
        let normalized = Self.normalizeOrientation(image)
        self.sourceImage = normalized
        self.sourceURL = sourceURL
        self.imageSize = normalized.size

        self.device = MTLCreateSystemDefaultDevice()
        self.commandQueue = device?.makeCommandQueue()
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

    deinit {
        motionManager.stopDeviceMotionUpdates()
    }

    private func setupMetal() {
        guard let device,
              let library = try? device.makeLibrary(source: motionMetalShaderSource, options: nil),
              let vFunc = library.makeFunction(name: "motionVertexShader"),
              let fFunc = library.makeFunction(name: "motionFragmentShader") else {
            return
        }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vFunc
        desc.fragmentFunction = fFunc
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipelineState = try? device.makeRenderPipelineState(descriptor: desc)

        if let cgImage = sourceImage.cgImage {
            let loader = MTKTextureLoader(device: device)
            sourceTexture = try? loader.newTexture(cgImage: cgImage, options: [
                .SRGB: false,
                .origin: MTKTextureLoader.Origin.topLeft
            ])
        }
    }

    private var circleAspectRatio: CGFloat {
        guard imageSize.height > 0 else { return 1.0 }
        return imageSize.width / imageSize.height
    }

    func currentDisplacement(for id: UUID) -> CGPoint {
        let st = physicsMap[id] ?? RegionPhysicsState()
        return CGPoint(x: CGFloat(st.dispX), y: CGFloat(st.dispY))
    }

    // MARK: - Region Management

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

    // MARK: - Face Landmarks Detection + Manual Fallback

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
                self.rebuildHairStrands()
            }
        }
    }

    /// Tạo các sợi tóc con VFX neo quanh vùng thái dương/đỉnh đầu & lấy màu tóc tự nhiên từ ảnh
    func rebuildHairStrands() {
        var strands: [HairStrandGPU] = []
        let faceBox = faces.first?.faceBox ?? CGRect(x: 0.32, y: 0.16, width: 0.36, height: 0.32)

        // Lấy màu tóc trung bình phía trên đỉnh đầu
        let samplePt = CGPoint(
            x: min(0.95, max(0.05, faceBox.midX)),
            y: min(0.95, max(0.03, faceBox.minY - faceBox.height * 0.12))
        )
        sampledHairColor = sampleImageColor(at: samplePt)

        let anchors: [(dx: CGFloat, dy: CGFloat, baseAng: Float, len: Float, thick: Float, curl: Float, op: Float)] = [
            (-0.54, 0.05, 1.85, 0.14, 0.0022, -0.35, 0.65),
            (-0.58, 0.22, 1.72, 0.18, 0.0025, -0.25, 0.72),
            (-0.48, -0.15, 2.05, 0.12, 0.0018, -0.45, 0.58),
            (0.54, 0.05, 1.28, 0.14, 0.0022, 0.35, 0.65),
            (0.58, 0.22, 1.40, 0.18, 0.0025, 0.25, 0.72),
            (0.48, -0.15, 1.08, 0.12, 0.0018, 0.45, 0.58),
            (-0.24, -0.34, 2.55, 0.09, 0.0016, -0.50, 0.50),
            (0.24, -0.34, 0.60, 0.09, 0.0016, 0.50, 0.50),
            (-0.62, 0.42, 1.62, 0.16, 0.0020, -0.18, 0.55),
            (0.62, 0.42, 1.52, 0.16, 0.0020, 0.18, 0.55),
            (-0.38, -0.26, 2.25, 0.11, 0.0017, -0.30, 0.52),
            (0.38, -0.26, 0.90, 0.11, 0.0017, 0.30, 0.52),
            (-0.52, 0.58, 1.58, 0.15, 0.0019, -0.22, 0.48),
            (0.52, 0.58, 1.56, 0.15, 0.0019, 0.22, 0.48)
        ]

        for (i, a) in anchors.enumerated() {
            let rx = Float(min(0.96, max(0.04, faceBox.midX + a.dx * faceBox.width)))
            let ry = Float(min(0.96, max(0.04, faceBox.midY + a.dy * faceBox.height)))
            strands.append(
                HairStrandGPU(
                    root: SIMD2<Float>(rx, ry),
                    length: a.len * Float(max(0.55, min(1.4, faceBox.height / 0.32))),
                    baseAngle: a.baseAng,
                    phase: Float(i) * 0.85,
                    thickness: a.thick,
                    curl: a.curl,
                    opacity: a.op
                )
            )
        }
        hairStrands = strands
    }

    private func sampleImageColor(at normPt: CGPoint) -> SIMD4<Float> {
        guard let cgImage = sourceImage.cgImage else { return SIMD4<Float>(0.12, 0.09, 0.07, 1.0) }
        let x = min(cgImage.width - 1, max(0, Int(normPt.x * CGFloat(cgImage.width))))
        let y = min(cgImage.height - 1, max(0, Int(normPt.y * CGFloat(cgImage.height))))
        var pixel = [UInt8](repeating: 0, count: 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return SIMD4<Float>(0.12, 0.09, 0.07, 1.0)
        }
        ctx.draw(cgImage, in: CGRect(x: -x, y: -(cgImage.height - 1 - y), width: cgImage.width, height: cgImage.height))
        let r = max(0.04, Float(pixel[0]) / 255.0 * 0.82)
        let g = max(0.03, Float(pixel[1]) / 255.0 * 0.82)
        let b = max(0.03, Float(pixel[2]) / 255.0 * 0.82)
        return SIMD4<Float>(r, g, b, 1.0)
    }

    // MARK: - Spring-Damper Physics Step (Đồng bộ cho tất cả vòng tròn)

    func stepSimulation(dt rawDt: Float) {
        guard isPlaying else { return }
        let dt = min(max(rawDt, 1.0 / 120.0), 1.0 / 24.0)
        simTime += Double(dt)
        windPhase += Double(dt * settings.windSpeed)

        // Nếu tắt rung vùng -> đưa dần về 0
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

        // Dùng chung 1 thông số đàn hồi cho mọi vòng tròn để độ rung giống hệt nhau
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
                    // Nhịp chạy bộ tưng tưng đồng bộ cho các vòng tròn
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

    /// Mỉm cười lặp theo chu kỳ: nghỉ ở vị trí mặc định (0) -> cười nhẹ -> giữ êm -> quay lại mặc định (0)
    private func currentSmileAmount(atTime t: Float) -> Float {
        guard settings.enableSmile else { return 0 }
        let period = max(2.2, settings.smileInterval)
        let phase = t.truncatingRemainder(dividingBy: period)
        let smileDur: Float = 1.55
        guard phase < smileDur else { return 0 }
        let u = phase / smileDur
        // Đường cong sin^2 mượt mà từ 0 -> 1 -> 0
        let s = sin(u * .pi)
        return (s * s) * settings.smileIntensity
    }

    // MARK: - Metal Rendering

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

        guard let encoder = cmdBuffer.makeRenderCommandEncoder(descriptor: passDesc) else { return }
        encoder.setRenderPipelineState(pipelineState)
        encoder.setFragmentTexture(sourceTexture, index: 0)
        encodeUniforms(encoder: encoder, time: Float(simTime), windTime: Float(windPhase))
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()

        cmdBuffer.present(drawable)
        cmdBuffer.commit()
    }

    private func encodeUniforms(encoder: MTLRenderCommandEncoder, time: Float, windTime: Float) {
        var regionArray: [MotionRegionGPU] = []
        var polarTable = [Float](repeating: 0.12, count: 16 * 360)

        for (idx, r) in regions.prefix(16).enumerated() {
            let st = physicsMap[r.id] ?? RegionPhysicsState()
            regionArray.append(MotionRegionGPU(
                center: SIMD2<Float>(Float(r.center.x), Float(r.center.y)),
                radius: SIMD2<Float>(Float(r.radiusX), Float(r.radiusY)),
                disp: SIMD2<Float>(st.dispX, st.dispY),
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
        if regionArray.isEmpty {
            regionArray.append(MotionRegionGPU(center: .zero, radius: SIMD2<Float>(0.1, 0.1), disp: .zero, softness: 0.5, isFreehand: 0, regionIndex: 0))
        }

        let blink = currentBlinkAmount(atTime: time)
        let smile = currentSmileAmount(atTime: time)
        var faceArray: [FaceMotionGPU] = faces.prefix(4).map { f in
            FaceMotionGPU(
                leftEyeCenter: SIMD2<Float>(Float(f.leftEyeCenter.x), Float(f.leftEyeCenter.y)),
                leftEyeSize: SIMD2<Float>(Float(f.leftEyeWidth), Float(f.leftEyeHeight)),
                rightEyeCenter: SIMD2<Float>(Float(f.rightEyeCenter.x), Float(f.rightEyeCenter.y)),
                rightEyeSize: SIMD2<Float>(Float(f.rightEyeWidth), Float(f.rightEyeHeight)),
                mouthCenter: SIMD2<Float>(Float(f.mouthCenter.x), Float(f.mouthCenter.y)),
                mouthSize: SIMD2<Float>(Float(f.mouthWidth), Float(f.mouthHeight)),
                leftEyeAngle: f.leftEyeAngle,
                rightEyeAngle: f.rightEyeAngle,
                mouthAngle: f.mouthAngle,
                blinkAmount: blink,
                smileAmount: smile
            )
        }
        let actualFaceCount = Int32(faceArray.count)
        if faceArray.isEmpty {
            faceArray.append(FaceMotionGPU(
                leftEyeCenter: .zero, leftEyeSize: .zero,
                rightEyeCenter: .zero, rightEyeSize: .zero,
                mouthCenter: .zero, mouthSize: .zero,
                leftEyeAngle: 0, rightEyeAngle: 0, mouthAngle: 0,
                blinkAmount: 0, smileAmount: 0
            ))
        }

        let activeStrands = settings.enableWind ? Array(hairStrands.prefix(settings.windStrandCount)) : []
        var strandBuffer = activeStrands
        if strandBuffer.isEmpty {
            strandBuffer.append(HairStrandGPU(root: .zero, length: 0, baseAngle: 0, phase: 0, thickness: 0, curl: 0, opacity: 0))
        }

        var uniforms = MotionFrameUniforms(
            imageSize: SIMD2<Float>(Float(imageSize.width), Float(imageSize.height)),
            regionCount: Int32(min(regions.count, 16)),
            faceCount: actualFaceCount,
            windTime: windTime,
            windAmount: settings.enableWind ? settings.windIntensity : 0,
            windDir: settings.windDirection.sign,
            strandCount: Int32(activeStrands.count),
            hairColor: sampledHairColor
        )

        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<MotionFrameUniforms>.stride, index: 0)
        encoder.setFragmentBytes(regionArray, length: MemoryLayout<MotionRegionGPU>.stride * regionArray.count, index: 1)
        encoder.setFragmentBytes(polarTable, length: MemoryLayout<Float>.stride * polarTable.count, index: 2)
        encoder.setFragmentBytes(faceArray, length: MemoryLayout<FaceMotionGPU>.stride * faceArray.count, index: 3)
        encoder.setFragmentBytes(strandBuffer, length: MemoryLayout<HairStrandGPU>.stride * strandBuffer.count, index: 4)
    }

    // MARK: - Export MP4

    func exportMP4(
        resolutionHeight: Int,
        fps: Int = 30,
        durationSeconds: Double,
        progressHandler: @escaping (Double) -> Void
    ) async throws -> URL {
        guard let device, let commandQueue, let pipelineState, let sourceTexture else {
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
                encoder.setRenderPipelineState(pipelineState)
                encoder.setFragmentTexture(sourceTexture, index: 0)
                encodeUniforms(encoder: encoder, time: Float(simTime), windTime: Float(windPhase))
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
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

    private static func normalizeOrientation(_ image: UIImage) -> UIImage {
        if image.imageOrientation == .up { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }
}
