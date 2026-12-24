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

enum MotionDriveMode: String, CaseIterable, Identifiable {
    case auto = "Tự động"
    case sensor = "Rung ĐT"
    case hybrid = "Kết hợp"
    var id: String { rawValue }
}

enum MotionAutoPattern: String, CaseIterable, Identifiable {
    case jogging = "Chạy bộ"
    case bounce = "Lên xuống"
    case sway = "Lắc ngang"
    case orbit = "Xoay tròn"
    var id: String { rawValue }
}

enum WindDirection: String, CaseIterable, Identifiable {
    case right = "Thổi phải"
    case left = "Thổi trái"
    var id: String { rawValue }
    var sign: Float { self == .right ? 1.0 : -1.0 }
}

/// Một vùng chuyển động đàn hồi (vòng tròn, elip hoặc vùng vẽ tay tự do)
struct MotionRegion: Identifiable {
    let id: UUID
    var kind: MotionRegionKind
    /// Tâm vùng chuẩn hóa trong hệ tọa độ ảnh [0, 1] (gốc trên-trái)
    var center: CGPoint
    /// Bán kính theo trục X, Y chuẩn hóa [0, 1]
    var radiusX: CGFloat
    var radiusY: CGFloat
    /// Độ mềm chuyển tiếp ở biên [0, 1]
    var softness: Float = 0.55
    /// Độ đàn hồi [0.1, 1.0] (tương ứng tham số `f` trong mô hình lò xo-giảm chấn)
    var elasticity: Float = 0.72
    /// Đa giác vẽ tay chuẩn hóa [0, 1]
    var freehandPoints: [CGPoint] = []
    /// Bảng tra bán kính theo 360 góc cực (chuẩn hóa) cho vùng vẽ tay
    var polarRadii: [Float] = Array(repeating: 0.12, count: 360)

    // Trạng thái vật lý thời gian thực (tọa độ chuẩn hóa)
    var dispX: Float = 0
    var dispY: Float = 0
    var velX: Float = 0
    var velY: Float = 0
    var impulseX: Float = 0
    var impulseY: Float = 0

    init(
        id: UUID = UUID(),
        kind: MotionRegionKind = .circle,
        center: CGPoint,
        radiusX: CGFloat = 0.13,
        radiusY: CGFloat = 0.13,
        softness: Float = 0.55,
        elasticity: Float = 0.72,
        freehandPoints: [CGPoint] = []
    ) {
        self.id = id
        self.kind = kind
        self.center = center
        self.radiusX = radiusX
        self.radiusY = radiusY
        self.softness = softness
        self.elasticity = elasticity
        self.freehandPoints = freehandPoints
        if kind == .freehand && freehandPoints.count >= 3 {
            recomputePolarLookup()
        }
    }

    /// Tính tâm và bảng tra bán kính 360° theo góc cực từ nét vẽ tay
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

/// Dữ liệu điểm mốc khuôn mặt từ Apple Vision (chuẩn hóa [0, 1], gốc trên-trái)
struct FaceMotionFeature: Identifiable {
    let id = UUID()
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

struct MotionSettings {
    var driveMode: MotionDriveMode = .auto
    var autoPattern: MotionAutoPattern = .jogging
    var intensity: Float = 1.0       // 0.1 ... 2.0
    var speed: Float = 1.0           // 0.25 ... 3.0
    var enableBlink: Bool = false
    var blinkInterval: Float = 3.0   // giây
    var blinkStrength: Float = 1.15  // 0.4 (nhẹ) ... 1.6 (rộng/khép kín)
    var enableSmile: Bool = false
    var smileIntensity: Float = 0.65 // 0.1 ... 1.3
    var enableWind: Bool = false
    var windIntensity: Float = 0.55  // 0.1 ... 1.5
    var windSpeed: Float = 1.0       // 0.3 ... 2.5
    var windDirection: WindDirection = .right
    var exportDuration: Double = 6.0 // giây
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
    var faceCenter: SIMD2<Float>
    var faceSize: SIMD2<Float>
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

struct MotionFrameUniforms {
    var imageSize: SIMD2<Float>
    var regionCount: Int32
    var faceCount: Int32
    var windTime: Float
    var windAmount: Float
    var windDir: Float
    var padding: Float = 0
}

// MARK: - Metal Shader Source (60 FPS GPU Warp + Natural Blink/Smile + Hair Wind)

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
    float2 faceCenter;
    float2 faceSize;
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

struct MotionFrameUniforms {
    float2 imageSize;
    int regionCount;
    int faceCount;
    float windTime;
    float windAmount;
    float windDir;
    float padding;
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

fragment float4 motionFragmentShader(
    VertexOut in [[stage_in]],
    texture2d<float> sourceTexture [[texture(0)]],
    constant MotionFrameUniforms &uniforms [[buffer(0)]],
    constant MotionRegionGPU *regions [[buffer(1)]],
    constant float *polarTable [[buffer(2)]],
    constant FaceMotionGPU *faces [[buffer(3)]]
) {
    constexpr sampler texSampler(mag_filter::linear, min_filter::linear, address::clamp_to_edge);

    float2 uv = in.texCoord;
    float2 totalOffset = float2(0.0);
    float aspect = uniforms.imageSize.x / max(1.0, uniforms.imageSize.y);

    // 1. Vùng đàn hồi (AndWobble smooth polynomial falloff: 1 - r^p)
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

    // 2. Gió thổi nhẹ tóc con bay bay (bảo vệ vùng giữa khuôn mặt, chỉ tác động viền tóc/đầu)
    if (uniforms.windAmount > 0.005) {
        float hairMask = 0.0;
        if (uniforms.faceCount > 0) {
            for (int f = 0; f < uniforms.faceCount; f++) {
                FaceMotionGPU face = faces[f];
                // Tâm vùng tóc hơi cao hơn tâm mặt
                float2 hairCenter = face.faceCenter + float2(0.0, -face.faceSize.y * 0.10);
                float2 outerR = face.faceSize * float2(1.25, 1.35);
                float2 dOuter = (uv - hairCenter) / max(float2(0.05), outerR);
                float outerDist = length(dOuter);

                // Bảo vệ phần mắt/mũi/miệng ở lõi mặt
                float2 innerR = face.faceSize * float2(0.46, 0.52);
                float2 dInner = (uv - face.faceCenter) / max(float2(0.03), innerR);
                float innerDist = length(dInner);

                float outerW = 1.0 - smoothstep(0.45, 1.0, outerDist);
                float innerProtect = smoothstep(0.70, 1.15, innerDist);
                hairMask = max(hairMask, outerW * innerProtect);
            }
        } else {
            // Nếu không nhận diện được khuôn mặt, tạo mặt nạ gió nhẹ ở 2/3 phía trên ảnh
            hairMask = (1.0 - smoothstep(0.15, 0.75, uv.y)) * 0.85;
        }

        if (hairMask > 0.005) {
            float t = uniforms.windTime;
            float dir = uniforms.windDir;
            // Sóng gió đa tần số để tóc con bay lơ thơ tự nhiên
            float wave1 = sin(uv.y * 26.0 - t * 3.1 + uv.x * 8.0 * dir);
            float wave2 = cos(uv.y * 48.0 + uv.x * 19.0 - t * 4.7);
            float gust = 0.62 + 0.38 * sin(t * 1.45 + uv.y * 5.0);

            float dx = (0.0045 * wave1 + 0.0022 * wave2 + 0.0025 * dir) * uniforms.windAmount * gust * hairMask;
            float dy = (0.0018 * wave2 - 0.0012 * abs(wave1)) * uniforms.windAmount * hairMask;
            sampleUV -= float2(dx, dy);
        }
    }

    // 3. Chuyển động khuôn mặt tự nhiên (Chớp mắt + Mỉm cười)
    for (int f = 0; f < uniforms.faceCount; f++) {
        FaceMotionGPU face = faces[f];

        // --- Chớp mắt (có tùy chọn nhẹ <-> rộng/khép kín) ---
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
                    // Kéo mi trên xuống khép vào đường mí dưới, mi dưới nhích nhẹ lên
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

        // --- Mỉm cười (nâng khóe môi + mở nhẹ + nâng gò má) ---
        if (face.smileAmount > 0.005) {
            float2 d = sampleUV - face.mouthCenter;
            d.x *= aspect;
            float2 local = rotate2D(d, -face.mouthAngle);

            float mx = max(0.025, face.mouthSize.x * aspect * 1.12);
            float my = max(0.018, face.mouthSize.y * 2.6);

            float nx = local.x / mx;
            float ny = local.y / my;
            float dist2 = nx * nx + ny * ny;

            if (dist2 < 1.0) {
                float radial = pow(1.0 - dist2, 1.25);
                float cornerFactor = smoothstep(0.10, 0.85, abs(nx));
                float liftY = -my * 0.48 * face.smileAmount * cornerFactor * radial;
                float widenX = sign(nx) * mx * 0.13 * face.smileAmount * cornerFactor * radial;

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
    return color;
}
"""

// MARK: - CoreMotion + Physics + Metal Renderer Engine

@MainActor
final class PhotoMotionEngine: ObservableObject {
    @Published var regions: [MotionRegion] = []
    @Published var selectedRegionID: UUID?
    @Published var faces: [FaceMotionFeature] = []
    @Published var settings = MotionSettings()
    @Published var isPlaying: Bool = true
    @Published var isDetectingFaces: Bool = false

    let sourceImage: UIImage
    let imageSize: CGSize

    private let motionManager = CMMotionManager()
    private var lastAccel = CMAcceleration(x: 0, y: 0, z: 0)
    private var hasLastAccel = false
    private var simTime: Double = 0
    private var windPhase: Double = 0

    // Metal resources
    let device: MTLDevice?
    private let commandQueue: MTLCommandQueue?
    private var pipelineState: MTLRenderPipelineState?
    private var sourceTexture: MTLTexture?

    init(image: UIImage) {
        let normalized = Self.normalizeOrientation(image)
        self.sourceImage = normalized
        self.imageSize = normalized.size

        self.device = MTLCreateSystemDefaultDevice()
        self.commandQueue = device?.makeCommandQueue()
        setupMetal()

        addTwoDefaultCircles()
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

    /// Tỉ lệ khung ảnh để chuyển bán kính chuẩn thành hình tròn đều 1:1 trên màn hình
    private var circleAspectRatio: CGFloat {
        guard imageSize.height > 0 else { return 1.0 }
        return imageSize.width / imageSize.height
    }

    // MARK: - Region Management

    func addTwoDefaultCircles() {
        let rx: CGFloat = 0.13
        let ry = min(0.42, rx * circleAspectRatio)
        let r1 = MotionRegion(kind: .circle, center: CGPoint(x: 0.36, y: 0.50), radiusX: rx, radiusY: ry)
        let r2 = MotionRegion(kind: .circle, center: CGPoint(x: 0.64, y: 0.50), radiusX: rx, radiusY: ry)
        regions = [r1, r2]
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
        regions.append(region)
        selectedRegionID = region.id
    }

    func deleteSelectedRegion() {
        guard let id = selectedRegionID else { return }
        selectedRegionID = nil
        regions.removeAll { $0.id == id }
        selectedRegionID = regions.first?.id
    }

    func resetDisplacements() {
        for i in regions.indices {
            regions[i].dispX = 0
            regions[i].dispY = 0
            regions[i].velX = 0
            regions[i].velY = 0
            regions[i].impulseX = 0
            regions[i].impulseY = 0
        }
    }

    func poke(at normalizedPoint: CGPoint, velocity: CGPoint) {
        let scale: Float = 0.0006 * settings.intensity
        for i in regions.indices {
            let dx = Float(normalizedPoint.x - regions[i].center.x)
            let dy = Float(normalizedPoint.y - regions[i].center.y)
            let bound = regions[i].boundaryRadius(dx: dx, dy: dy)
            let dist = hypot(dx, dy)
            if dist <= bound * 1.35 {
                let falloff = max(0.15, 1.0 - (dist / (bound * 1.35)))
                regions[i].impulseX += Float(velocity.x) * scale * falloff
                regions[i].impulseY += Float(velocity.y) * scale * falloff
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
                    let forceScale: Float = 0.52 * self.settings.intensity
                    for i in self.regions.indices {
                        let f = self.regions[i].elasticity
                        let accMul = 0.1 + 3.0 * f * f
                        self.regions[i].velX += dAx * forceScale * accMul
                        self.regions[i].velY += dAy * forceScale * accMul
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

    // MARK: - Face Landmarks Detection (Apple Vision On-Device)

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
                let box = obs.boundingBox // bottom-left normalized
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
            }
        }
    }

    // MARK: - Spring-Damper Physics Step (Mượt mà, có nhịp chạy bộ / lò xo lên xuống)

    func stepSimulation(dt rawDt: Float) {
        guard isPlaying else { return }
        let dt = min(max(rawDt, 1.0 / 120.0), 1.0 / 24.0)
        simTime += Double(dt)
        windPhase += Double(dt * settings.windSpeed)

        let autoEnabled = (settings.driveMode == .auto || settings.driveMode == .hybrid)
        let omega = 2.0 * Float.pi * (1.25 * settings.speed)
        let t = Float(simTime)

        for i in regions.indices {
            let f = regions[i].elasticity
            let amp = (0.12 + 0.30 * f) * settings.intensity
            let friction = 0.60 * (1.0 - f)
            let stiffness = (1.0 - f) * (0.55 + 0.65 * settings.speed)
            let accMul = 0.10 + 3.0 * f * f

            if autoEnabled {
                // Pha lệch nhẹ để 2 vùng chuyển động tự nhiên như bước chạy
                let phase = Float(i) * 0.35
                let driveForce = 2.15 * settings.intensity * accMul
                switch settings.autoPattern {
                case .jogging:
                    // Nhịp chạy bộ tưng tưng: sóng bật dọc (|sin| bất đối xứng) + nảy lò xo đàn hồi mượt
                    let stepAngle = (omega * t + phase) * 0.5
                    let jogWave = abs(sin(stepAngle)) * 2.0 - 0.85
                    let rebound = sin(omega * t + phase) * 0.45
                    regions[i].impulseY += (jogWave + rebound) * driveForce * dt
                    regions[i].impulseX += sin(stepAngle + 0.4) * driveForce * 0.14 * dt
                case .bounce:
                    // Nhún lên xuống thuần dọc
                    regions[i].impulseY += sin(omega * t + phase) * driveForce * dt
                case .sway:
                    // Lắc ngang trái-phải
                    regions[i].impulseX += sin(omega * t + phase) * driveForce * dt
                    regions[i].impulseY += sin(omega * 2.0 * t + phase) * driveForce * 0.18 * dt
                case .orbit:
                    // Xoay tròn mượt
                    regions[i].impulseX += cos(omega * t + phase) * driveForce * 0.85 * dt
                    regions[i].impulseY += sin(omega * t + phase) * driveForce * 0.85 * dt
                }
            }

            // 1. Giảm chấn
            let damping = max(0.12, 1.0 - (0.1 + 8.0 * friction * friction) * dt)
            var vx = regions[i].velX * damping
            var vy = regions[i].velY * damping

            // 2. Xung lực ngoài
            let impScale = 15.0 * dt * accMul
            vx += regions[i].impulseX * impScale
            vy += regions[i].impulseY * impScale
            regions[i].impulseX = 0
            regions[i].impulseY = 0

            // 3. Lực kéo lò xo về tâm
            let springK = -dt * (1.0 + 260.0 * stiffness * stiffness)
            vx += regions[i].dispX * springK
            vy += regions[i].dispY * springK

            // 4. Tích phân & giới hạn biên đàn hồi
            var nx = regions[i].dispX + vx * dt
            var ny = regions[i].dispY + vy * dt

            let maxAmp = 0.05 + 0.45 * amp
            let boundR = regions[i].boundaryRadius(dx: nx, dy: ny)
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

            regions[i].dispX = nx
            regions[i].dispY = ny
            regions[i].velX = vx
            regions[i].velY = vy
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
        let breathe = 0.90 + 0.10 * sin(t * 1.4)
        return settings.smileIntensity * breathe
    }

    // MARK: - Metal Rendering (Preview & Export)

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
            regionArray.append(MotionRegionGPU(
                center: SIMD2<Float>(Float(r.center.x), Float(r.center.y)),
                radius: SIMD2<Float>(Float(r.radiusX), Float(r.radiusY)),
                disp: SIMD2<Float>(r.dispX, r.dispY),
                softness: r.softness,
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
                faceCenter: SIMD2<Float>(Float(f.faceBox.midX), Float(f.faceBox.midY)),
                faceSize: SIMD2<Float>(Float(f.faceBox.width), Float(f.faceBox.height)),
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
                faceCenter: .zero, faceSize: .zero,
                leftEyeCenter: .zero, leftEyeSize: .zero,
                rightEyeCenter: .zero, rightEyeSize: .zero,
                mouthCenter: .zero, mouthSize: .zero,
                leftEyeAngle: 0, rightEyeAngle: 0, mouthAngle: 0,
                blinkAmount: 0, smileAmount: 0
            ))
        }

        var uniforms = MotionFrameUniforms(
            imageSize: SIMD2<Float>(Float(imageSize.width), Float(imageSize.height)),
            regionCount: Int32(min(regions.count, 16)),
            faceCount: actualFaceCount,
            windTime: windTime,
            windAmount: settings.enableWind ? settings.windIntensity : 0,
            windDir: settings.windDirection.sign
        )

        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<MotionFrameUniforms>.stride, index: 0)
        encoder.setFragmentBytes(regionArray, length: MemoryLayout<MotionRegionGPU>.stride * regionArray.count, index: 1)
        encoder.setFragmentBytes(polarTable, length: MemoryLayout<Float>.stride * polarTable.count, index: 2)
        encoder.setFragmentBytes(faceArray, length: MemoryLayout<FaceMotionGPU>.stride * faceArray.count, index: 3)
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

        let savedRegions = regions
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

        regions = savedRegions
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
