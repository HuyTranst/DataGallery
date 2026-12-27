import SwiftUI
import UIKit
import Metal
import MetalKit
import simd

// MARK: - Models & Metal Shader cho Tô hồng / Chỉnh màu vùng chọn

private struct TintRegionGPU {
    var center: SIMD2<Float>
    var radius: SIMD2<Float>
    var rotation: Float
    var softness: Float
    var isFreehand: Float
    var regionIndex: Int32
}

private struct TintUniforms {
    var imageSize: SIMD2<Float>
    var regionCount: Int32
    var rosyAmount: Float
    var warmth: Float
    var saturation: Float
    var brightness: Float
    var padding: Float = 0
}

private let regionColorMetalSource = """
#include <metal_stdlib>
using namespace metal;

struct TintRegionGPU {
    float2 center;
    float2 radius;
    float rotation;
    float softness;
    float isFreehand;
    int regionIndex;
};

struct TintUniforms {
    float2 imageSize;
    int regionCount;
    float rosyAmount;
    float warmth;
    float saturation;
    float brightness;
    float padding;
};

struct VertexOut {
    float4 position [[position]];
    float2 texCoord;
};

vertex VertexOut tintVertexShader(uint vid [[vertex_id]]) {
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

fragment float4 tintFragmentShader(
    VertexOut in [[stage_in]],
    texture2d<float> sourceTexture [[texture(0)]],
    constant TintUniforms &uniforms [[buffer(0)]],
    constant TintRegionGPU *regions [[buffer(1)]],
    constant float *polarTable [[buffer(2)]]
) {
    constexpr sampler texSampler(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    float2 uv = in.texCoord;
    float4 color = sourceTexture.sample(texSampler, uv);
    float aspect = uniforms.imageSize.x / max(1.0, uniforms.imageSize.y);

    // Tính trọng số lan mượt từ tâm vùng chọn ra ngoài viền để da khớp liền lạc
    float mask = 0.0;
    for (int i = 0; i < uniforms.regionCount; i++) {
        TintRegionGPU r = regions[i];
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
            // Đường cong S mượt giúp vùng chuyển tiếp ngoài viền hoàn toàn không thấy ranh giới
            float edgeStart = clamp(0.15 + (1.0 - r.softness) * 0.65, 0.1, 0.85);
            float t = clamp((rNorm - edgeStart) / max(0.05, 1.0 - edgeStart), 0.0, 1.0);
            float smoothFalloff = 1.0 - (t * t * (3.0 - 2.0 * t));
            // Làm dịu thêm ở tâm bằng bình phương nhẹ khi feather cao
            float w = mix(smoothFalloff, smoothFalloff * (1.0 - 0.15 * rNorm), r.softness);
            mask = max(mask, w);
        }
    }

    if (mask > 0.001) {
        float3 rgb = color.rgb;
        float luma = dot(rgb, float3(0.299, 0.587, 0.114));

        // 1. Tô hồng da tự nhiên (tăng sắc hồng đỏ ấm ở vùng trung tính, bảo vệ tóc tối & vùng cháy sáng)
        if (uniforms.rosyAmount > 0.001) {
            float midTone = smoothstep(0.06, 0.30, luma) * (1.0 - smoothstep(0.88, 1.0, luma));
            float rosy = uniforms.rosyAmount * midTone;
            rgb.r = clamp(rgb.r + rosy * 0.22, 0.0, 1.0);
            rgb.g = clamp(rgb.g - rosy * 0.025, 0.0, 1.0);
            rgb.b = clamp(rgb.b + rosy * 0.03, 0.0, 1.0);
        }

        // 2. Độ ấm (Warmth)
        if (abs(uniforms.warmth) > 0.001) {
            rgb.r = clamp(rgb.r + uniforms.warmth * 0.12, 0.0, 1.0);
            rgb.b = clamp(rgb.b - uniforms.warmth * 0.10, 0.0, 1.0);
        }

        // 3. Độ bão hòa (Saturation)
        float newLuma = dot(rgb, float3(0.299, 0.587, 0.114));
        rgb = clamp(mix(float3(newLuma), rgb, uniforms.saturation), 0.0, 1.0);

        // 4. Độ sáng (Brightness)
        rgb = clamp(rgb + float3(uniforms.brightness), 0.0, 1.0);

        color.rgb = mix(color.rgb, rgb, mask);
    }

    return color;
}
"""

private struct TintRegionItem: Identifiable {
    let id = UUID()
    var kind: MotionRegionKind = .circle
    var center: CGPoint
    var radiusX: CGFloat
    var radiusY: CGFloat
    var rotation: Float = 0
    var freehandPoints: [CGPoint] = []
    var polarRadii: [Float] = Array(repeating: 0.12, count: 360)

    mutating func recomputePolar() {
        guard freehandPoints.count >= 3 else { return }
        var sx: CGFloat = 0, sy: CGFloat = 0
        for p in freehandPoints { sx += p.x; sy += p.y }
        let cx = sx / CGFloat(freehandPoints.count)
        let cy = sy / CGFloat(freehandPoints.count)
        center = CGPoint(x: cx, y: cy)

        var maxRx: CGFloat = 0.02, maxRy: CGFloat = 0.02
        for p in freehandPoints {
            maxRx = max(maxRx, abs(p.x - cx))
            maxRy = max(maxRy, abs(p.y - cy))
        }
        radiusX = maxRx
        radiusY = maxRy

        var table = [Float](repeating: 0, count: 360)
        let n = freehandPoints.count
        for deg in 0..<360 {
            let rad = Float(deg) * (.pi / 180.0)
            let dx = cos(rad), dy = sin(rad)
            var bestT: Float = 0.02
            for i in 0..<n {
                let p1 = freehandPoints[i]
                let p2 = freehandPoints[(i + 1) % n]
                let x1 = Float(p1.x - cx), y1 = Float(p1.y - cy)
                let ex = Float(p2.x - p1.x), ey = Float(p2.y - p1.y)
                let denom = dx * ey - dy * ex
                if abs(denom) < 1e-6 { continue }
                let t = (x1 * ey - y1 * ex) / denom
                let u = (x1 * dy - y1 * dx) / denom
                if t > 0.01 && u >= -0.02 && u <= 1.02 && t > bestT {
                    bestT = t
                }
            }
            table[deg] = bestT
        }
        var smooth = table
        for deg in 0..<360 {
            var acc: Float = 0
            for k in -4...4 { acc += table[(deg + k + 360) % 360] }
            smooth[deg] = acc / 9.0
        }
        polarRadii = smooth
    }

    func boundaryRadius(dx: Float, dy: Float, aspect: Float) -> Float {
        if kind == .circle {
            let c = cos(-rotation), s = sin(-rotation)
            let dAx = dx * aspect
            let rx = dAx * c - dy * s
            let ry = dAx * s + dy * c
            let ax = max(0.02, Float(radiusX) * aspect)
            let ay = max(0.02, Float(radiusY))
            let v = hypot(rx / ax, ry / ay)
            return v > 1e-5 ? hypot(dx, dy) / v : 0.1
        } else {
            var deg = Int((atan2(dy, dx) * 180.0 / .pi).rounded()) % 360
            if deg < 0 { deg += 360 }
            return max(0.02, polarRadii[deg])
        }
    }
}

@MainActor
private final class RegionColorRenderer: ObservableObject {
    @Published var regions: [TintRegionItem] = []
    @Published var selectedID: UUID?
    @Published var rosyAmount: Float = 0.35
    @Published var warmth: Float = 0.08
    @Published var saturation: Float = 1.05
    @Published var brightness: Float = 0.0
    @Published var softness: Float = 0.72

    let sourceImage: UIImage
    let imageSize: CGSize
    let device: MTLDevice?
    private let queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var texture: MTLTexture?
    private var polarBuffer: MTLBuffer?

    init(image: UIImage) {
        let norm = Self.normalize(image)
        self.sourceImage = norm
        self.imageSize = norm.size
        self.device = MTLCreateSystemDefaultDevice()
        self.queue = device?.makeCommandQueue()
        setupMetal()
        addCircle()
    }

    private func setupMetal() {
        guard let device,
              let lib = try? device.makeLibrary(source: regionColorMetalSource, options: nil),
              let vf = lib.makeFunction(name: "tintVertexShader"),
              let ff = lib.makeFunction(name: "tintFragmentShader") else { return }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vf
        desc.fragmentFunction = ff
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline = try? device.makeRenderPipelineState(descriptor: desc)

        polarBuffer = device.makeBuffer(length: MemoryLayout<Float>.stride * 16 * 360, options: .storageModeShared)
        texture = Self.makeBGRA8Texture(device: device, image: sourceImage)
    }

    /// Tạo MTLTexture bgra8Unorm trực tiếp qua CGContext (tương thích 100% mọi ảnh HEIC/P3/Grayscale/CIImage)
    private static func makeBGRA8Texture(device: MTLDevice, image: UIImage) -> MTLTexture? {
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

    private var aspectRatio: CGFloat {
        guard imageSize.height > 0 else { return 1.0 }
        return imageSize.width / imageSize.height
    }

    func addCircle() {
        guard regions.count < 16 else { return }
        let rx: CGFloat = 0.16
        let ry = min(0.42, rx * aspectRatio)
        let offset = CGFloat(regions.count % 3) * 0.08
        let r = TintRegionItem(
            kind: .circle,
            center: CGPoint(x: min(0.8, 0.46 + offset), y: 0.48),
            radiusX: rx,
            radiusY: ry
        )
        regions.append(r)
        selectedID = r.id
    }

    func addTwoCircles() {
        let rx: CGFloat = 0.14
        let ry = min(0.42, rx * aspectRatio)
        let r1 = TintRegionItem(kind: .circle, center: CGPoint(x: 0.36, y: 0.48), radiusX: rx, radiusY: ry)
        let r2 = TintRegionItem(kind: .circle, center: CGPoint(x: 0.64, y: 0.48), radiusX: rx, radiusY: ry)
        regions = [r1, r2]
        selectedID = r1.id
    }

    func addFreehand(points: [CGPoint]) {
        guard regions.count < 16, points.count >= 5 else { return }
        var item = TintRegionItem(kind: .freehand, center: .zero, radiusX: 0.1, radiusY: 0.1, freehandPoints: points)
        item.recomputePolar()
        regions.append(item)
        selectedID = item.id
    }

    func deleteSelected() {
        guard let id = selectedID else { return }
        selectedID = nil
        regions.removeAll { $0.id == id }
        selectedID = regions.first?.id
    }

    func render(to drawable: CAMetalDrawable) {
        guard let queue, let pipeline, let texture,
              let cmd = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

        if let enc = cmd.makeRenderCommandEncoder(descriptor: pass) {
            enc.setRenderPipelineState(pipeline)
            enc.setFragmentTexture(texture, index: 0)
            encodeUniforms(enc)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            enc.endEncoding()
        }
        cmd.present(drawable)
        cmd.commit()
    }

    func renderFullResolutionUIImage() -> UIImage? {
        guard let device, let queue, let pipeline, let texture else { return nil }
        let w = Int(imageSize.width)
        let h = Int(imageSize.height)
        guard w > 0, h > 0 else { return nil }

        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        td.usage = [.renderTarget, .shaderRead]
        guard let outTex = device.makeTexture(descriptor: td),
              let cmd = queue.makeCommandBuffer() else { return nil }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = outTex
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

        if let enc = cmd.makeRenderCommandEncoder(descriptor: pass) {
            enc.setRenderPipelineState(pipeline)
            enc.setFragmentTexture(texture, index: 0)
            encodeUniforms(enc)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            enc.endEncoding()
        }
        cmd.commit()
        cmd.waitUntilCompleted()

        let bpr = w * 4
        var bytes = [UInt8](repeating: 0, count: bpr * h)
        outTex.getBytes(&bytes, bytesPerRow: bpr, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)

        let cs = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let cg = CGImage(
                width: w, height: h,
                bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bpr,
                space: cs, bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
              ) else { return nil }
        return UIImage(cgImage: cg)
    }

    private func encodeUniforms(_ enc: MTLRenderCommandEncoder) {
        var gpuRegions: [TintRegionGPU] = []
        var polarTable = [Float](repeating: 0.12, count: 16 * 360)

        for (idx, r) in regions.prefix(16).enumerated() {
            gpuRegions.append(TintRegionGPU(
                center: SIMD2<Float>(Float(r.center.x), Float(r.center.y)),
                radius: SIMD2<Float>(Float(r.radiusX), Float(r.radiusY)),
                rotation: r.rotation,
                softness: softness,
                isFreehand: r.kind == .freehand ? 1.0 : 0.0,
                regionIndex: Int32(idx)
            ))
            if r.kind == .freehand && r.polarRadii.count == 360 {
                let base = idx * 360
                for d in 0..<360 { polarTable[base + d] = r.polarRadii[d] }
            }
        }
        if gpuRegions.isEmpty {
            gpuRegions.append(TintRegionGPU(center: .zero, radius: SIMD2<Float>(0.1, 0.1), rotation: 0, softness: 0.7, isFreehand: 0, regionIndex: 0))
        }

        var uniforms = TintUniforms(
            imageSize: SIMD2<Float>(Float(imageSize.width), Float(imageSize.height)),
            regionCount: Int32(min(regions.count, 16)),
            rosyAmount: rosyAmount,
            warmth: warmth,
            saturation: saturation,
            brightness: brightness
        )
        enc.setFragmentBytes(&uniforms, length: MemoryLayout<TintUniforms>.stride, index: 0)
        enc.setFragmentBytes(gpuRegions, length: MemoryLayout<TintRegionGPU>.stride * gpuRegions.count, index: 1)
        if let polarBuffer {
            memcpy(polarBuffer.contents(), polarTable, MemoryLayout<Float>.stride * polarTable.count)
            enc.setFragmentBuffer(polarBuffer, offset: 0, index: 2)
        }
    }

    private static func normalize(_ img: UIImage) -> UIImage {
        if img.imageOrientation == .up { return img }
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1.0
        return UIGraphicsImageRenderer(size: img.size, format: fmt).image { _ in
            img.draw(in: CGRect(origin: .zero, size: img.size))
        }
    }
}

private struct RegionTintCanvasView: UIViewRepresentable {
    @ObservedObject var renderer: RegionColorRenderer

    func makeUIView(context: Context) -> MTKView {
        let v = MTKView()
        v.device = renderer.device
        v.colorPixelFormat = .bgra8Unorm
        v.framebufferOnly = false
        v.preferredFramesPerSecond = 60
        v.isPaused = false
        v.enableSetNeedsDisplay = false
        v.backgroundColor = .black
        v.delegate = context.coordinator
        return v
    }

    func updateUIView(_ uiView: MTKView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(renderer: renderer) }

    final class Coordinator: NSObject, MTKViewDelegate {
        let renderer: RegionColorRenderer
        init(renderer: RegionColorRenderer) { self.renderer = renderer }
        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
        func draw(in view: MTKView) {
            guard let drawable = view.currentDrawable else { return }
            MainActor.assumeIsolated { renderer.render(to: drawable) }
        }
    }
}

private enum TintDragState {
    case none
    case drawFreehand
    case moveRegion(UUID, startCenter: CGPoint, startLoc: CGPoint)
    case resizeCorner(UUID, center: CGPoint, rotation: Float)
    case rotateRegion(UUID, centerView: CGPoint)
}

/// Công cụ Tô hồng da & Chỉnh màu theo 1–2 vòng tròn (kéo 4 góc, xoay) hoặc vẽ tay với viền lan mượt
struct RegionColorTintView: View {
    @Environment(\.dismiss) private var dismiss
    var onApply: (UIImage) -> Void

    @StateObject private var renderer: RegionColorRenderer
    @State private var isFreehandMode: Bool = false
    @State private var showOverlay: Bool = true
    @State private var drawingPoints: [CGPoint] = []
    @State private var dragState: TintDragState = .none

    init(image: UIImage, onApply: @escaping (UIImage) -> Void) {
        self.onApply = onApply
        _renderer = StateObject(wrappedValue: RegionColorRenderer(image: image))
    }

    var body: some View {
        NavigationView {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 0) {
                    GeometryReader { geo in
                        let rect = fittedRect(for: renderer.imageSize, in: geo.size)
                        ZStack {
                            RegionTintCanvasView(renderer: renderer)
                                .frame(width: rect.width, height: rect.height)
                                .position(x: rect.midX, y: rect.midY)

                            if showOverlay {
                                overlayCanvas(in: rect)
                                    .allowsHitTesting(false)
                            }

                            if isFreehandMode && drawingPoints.count > 1 {
                                Path { path in
                                    for (i, pt) in drawingPoints.enumerated() {
                                        let vx = rect.minX + pt.x * rect.width
                                        let vy = rect.minY + pt.y * rect.height
                                        if i == 0 { path.move(to: CGPoint(x: vx, y: vy)) } else { path.addLine(to: CGPoint(x: vx, y: vy)) }
                                    }
                                }
                                .stroke(Color.pink, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round, dash: [6, 4]))
                                .allowsHitTesting(false)
                            }
                        }
                        .frame(width: geo.size.width, height: geo.size.height)
                        .contentShape(Rectangle())
                        .gesture(canvasGesture(in: rect))
                    }

                    controlsPanel
                }
            }
            .navigationTitle("Tô hồng & Chỉnh màu vùng")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Hủy") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Áp dụng") {
                        if let out = renderer.renderFullResolutionUIImage() {
                            onApply(out)
                        }
                        dismiss()
                    }
                    .font(.headline)
                }
            }
        }
    }

    private func overlayCanvas(in rect: CGRect) -> some View {
        Canvas { context, _ in
            for r in renderer.regions {
                let isSel = (r.id == renderer.selectedID)
                let cx = rect.minX + r.center.x * rect.width
                let cy = rect.minY + r.center.y * rect.height

                if r.kind == .circle {
                    let w = r.radiusX * 2 * rect.width
                    let h = r.radiusY * 2 * rect.height
                    let box = CGRect(x: -w * 0.5, y: -h * 0.5, width: w, height: h)

                    var ctx = context
                    ctx.translateBy(x: cx, y: cy)
                    ctx.rotate(by: Angle(radians: Double(r.rotation)))

                    ctx.fill(Path(ellipseIn: box), with: .color((isSel ? Color.pink : Color.white).opacity(isSel ? 0.10 : 0.05)))
                    ctx.stroke(Path(ellipseIn: box), with: .color(isSel ? Color.pink : Color.white.opacity(0.7)), lineWidth: isSel ? 2 : 1.3)

                    if isSel {
                        ctx.stroke(Path(box), with: .color(Color.pink.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        let corners = [
                            CGPoint(x: box.minX, y: box.minY),
                            CGPoint(x: box.maxX, y: box.minY),
                            CGPoint(x: box.minX, y: box.maxY),
                            CGPoint(x: box.maxX, y: box.maxY)
                        ]
                        for c in corners {
                            let hr = CGRect(x: c.x - 7, y: c.y - 7, width: 14, height: 14)
                            ctx.fill(Path(ellipseIn: hr), with: .color(.pink))
                            ctx.stroke(Path(ellipseIn: hr), with: .color(.white), lineWidth: 1.2)
                        }
                        // Tay cầm xoay phía trên khung
                        let rotPt = CGPoint(x: 0, y: box.minY - 24)
                        var stem = Path()
                        stem.move(to: CGPoint(x: 0, y: box.minY))
                        stem.addLine(to: rotPt)
                        ctx.stroke(stem, with: .color(.yellow), lineWidth: 1.5)
                        let rotHandle = CGRect(x: rotPt.x - 9, y: rotPt.y - 9, width: 18, height: 18)
                        ctx.fill(Path(ellipseIn: rotHandle), with: .color(.yellow))
                        ctx.stroke(Path(ellipseIn: rotHandle), with: .color(.black), lineWidth: 1.2)
                    }
                } else if r.freehandPoints.count >= 3 {
                    var path = Path()
                    for (i, pt) in r.freehandPoints.enumerated() {
                        let px = rect.minX + pt.x * rect.width
                        let py = rect.minY + pt.y * rect.height
                        if i == 0 { path.move(to: CGPoint(x: px, y: py)) } else { path.addLine(to: CGPoint(x: px, y: py)) }
                    }
                    path.closeSubpath()
                    context.fill(path, with: .color((isSel ? Color.pink : Color.white).opacity(0.12)))
                    context.stroke(path, with: .color(isSel ? Color.pink : Color.white.opacity(0.75)), lineWidth: isSel ? 2 : 1.3)
                }
            }
        }
    }

    private func canvasGesture(in rect: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { val in
                let nx = min(1, max(0, (val.location.x - rect.minX) / max(1, rect.width)))
                let ny = min(1, max(0, (val.location.y - rect.minY) / max(1, rect.height)))
                let normPt = CGPoint(x: nx, y: ny)
                let startNx = (val.startLocation.x - rect.minX) / max(1, rect.width)
                let startNy = (val.startLocation.y - rect.minY) / max(1, rect.height)
                let aspect = Float(rect.width / max(1, rect.height))

                if case .none = dragState {
                    if isFreehandMode {
                        dragState = .drawFreehand
                        drawingPoints = [normPt]
                        return
                    }

                    if let selID = renderer.selectedID,
                       let sel = renderer.regions.first(where: { $0.id == selID }),
                       sel.kind == .circle {
                        let cx = rect.minX + sel.center.x * rect.width
                        let cy = rect.minY + sel.center.y * rect.height
                        let hw = sel.radiusX * rect.width
                        let hh = sel.radiusY * rect.height
                        let c = CGFloat(cos(sel.rotation)), s = CGFloat(sin(sel.rotation))

                        // Kiểm tra tay cầm xoay phía trên
                        let rotLocal = CGPoint(x: 0, y: -hh - 24)
                        let rotWorld = CGPoint(x: cx + rotLocal.x * c - rotLocal.y * s, y: cy + rotLocal.x * s + rotLocal.y * c)
                        if hypot(val.startLocation.x - rotWorld.x, val.startLocation.y - rotWorld.y) <= 26 {
                            dragState = .rotateRegion(sel.id, centerView: CGPoint(x: cx, y: cy))
                            return
                        }

                        // Kiểm tra 4 góc
                        let localCorners = [CGPoint(x: -hw, y: -hh), CGPoint(x: hw, y: -hh), CGPoint(x: -hw, y: hh), CGPoint(x: hw, y: hh)]
                        for lc in localCorners {
                            let wc = CGPoint(x: cx + lc.x * c - lc.y * s, y: cy + lc.x * s + lc.y * c)
                            if hypot(val.startLocation.x - wc.x, val.startLocation.y - wc.y) <= 26 {
                                dragState = .resizeCorner(sel.id, center: sel.center, rotation: sel.rotation)
                                return
                            }
                        }
                    }

                    for r in renderer.regions.reversed() {
                        let dx = Float(startNx - r.center.x)
                        let dy = Float(startNy - r.center.y)
                        let bound = r.boundaryRadius(dx: dx, dy: dy, aspect: aspect)
                        if hypot(dx, dy) <= bound * 1.15 {
                            renderer.selectedID = r.id
                            dragState = .moveRegion(r.id, startCenter: r.center, startLoc: val.startLocation)
                            return
                        }
                    }
                    return
                }

                switch dragState {
                case .none:
                    break
                case .drawFreehand:
                    if let last = drawingPoints.last {
                        if hypot(last.x - normPt.x, last.y - normPt.y) > 0.012 { drawingPoints.append(normPt) }
                    } else {
                        drawingPoints.append(normPt)
                    }
                case .moveRegion(let id, let startCenter, let startLoc):
                    guard let idx = renderer.regions.firstIndex(where: { $0.id == id }) else { return }
                    let dxN = (val.location.x - startLoc.x) / max(1, rect.width)
                    let dyN = (val.location.y - startLoc.y) / max(1, rect.height)
                    let nc = CGPoint(x: min(0.95, max(0.05, startCenter.x + dxN)), y: min(0.95, max(0.05, startCenter.y + dyN)))
                    if renderer.regions[idx].kind == .freehand {
                        let sx = nc.x - renderer.regions[idx].center.x
                        let sy = nc.y - renderer.regions[idx].center.y
                        for pi in renderer.regions[idx].freehandPoints.indices {
                            renderer.regions[idx].freehandPoints[pi].x += sx
                            renderer.regions[idx].freehandPoints[pi].y += sy
                        }
                    }
                    renderer.regions[idx].center = nc
                case .resizeCorner(let id, let center, let rot):
                    guard let idx = renderer.regions.firstIndex(where: { $0.id == id }) else { return }
                    let vx = (normPt.x - center.x) * rect.width
                    let vy = (normPt.y - center.y) * rect.height
                    let c = CGFloat(cos(-rot)), s = CGFloat(sin(-rot))
                    let lx = abs(vx * c - vy * s) / max(1, rect.width)
                    let ly = abs(vx * s + vy * c) / max(1, rect.height)
                    renderer.regions[idx].radiusX = min(0.45, max(0.04, lx))
                    renderer.regions[idx].radiusY = min(0.45, max(0.04, ly))
                case .rotateRegion(let id, let centerView):
                    guard let idx = renderer.regions.firstIndex(where: { $0.id == id }) else { return }
                    let ang = Float(atan2(val.location.y - centerView.y, val.location.x - centerView.x) + .pi / 2)
                    renderer.regions[idx].rotation = ang
                }
            }
            .onEnded { _ in
                if case .drawFreehand = dragState {
                    if drawingPoints.count >= 5 { renderer.addFreehand(points: drawingPoints) }
                    drawingPoints.removeAll()
                    isFreehandMode = false
                }
                dragState = .none
            }
    }

    private var controlsPanel: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button {
                        isFreehandMode = false
                        renderer.addCircle()
                    } label: {
                        Label("1 Vòng tròn", systemImage: "plus.circle")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color.pink.opacity(0.85)).foregroundColor(.white).clipShape(Capsule())
                    }

                    Button {
                        isFreehandMode = false
                        renderer.addTwoCircles()
                    } label: {
                        Label("2 Vòng tròn", systemImage: "circle.grid.2x1")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color.white.opacity(0.16)).foregroundColor(.white).clipShape(Capsule())
                    }

                    Button {
                        isFreehandMode.toggle()
                        drawingPoints.removeAll()
                    } label: {
                        Label(isFreehandMode ? "Đang vẽ..." : "Vẽ tay", systemImage: "scribble.variable")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(isFreehandMode ? Color.pink : Color.white.opacity(0.16))
                            .foregroundColor(.white).clipShape(Capsule())
                    }

                    Button {
                        showOverlay.toggle()
                    } label: {
                        Label(showOverlay ? "Ẩn viền" : "Hiện viền", systemImage: showOverlay ? "eye.slash" : "eye")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color.white.opacity(0.16)).foregroundColor(.white).clipShape(Capsule())
                    }

                    Button(role: .destructive) {
                        renderer.deleteSelected()
                    } label: {
                        Label("Xóa vùng", systemImage: "trash")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color.red.opacity(0.75)).foregroundColor(.white).clipShape(Capsule())
                    }
                    .disabled(renderer.selectedID == nil || renderer.regions.isEmpty)
                }
            }

            ScrollView {
                VStack(spacing: 8) {
                    tintSlider("Tô hồng da", value: $renderer.rosyAmount, range: 0...1.0, label: "\(Int(renderer.rosyAmount * 100))%")
                    tintSlider("Độ ấm màu", value: $renderer.warmth, range: -0.5...0.8, label: String(format: "%+.2f", renderer.warmth))
                    tintSlider("Độ bão hòa", value: $renderer.saturation, range: 0.3...1.8, label: "\(Int(renderer.saturation * 100))%")
                    tintSlider("Độ sáng", value: $renderer.brightness, range: -0.25...0.25, label: String(format: "%+.2f", renderer.brightness))
                    tintSlider("Độ lan viền", value: $renderer.softness, range: 0.2...1.0, label: "\(Int(renderer.softness * 100))%")
                }
            }
            .frame(height: 155)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color(white: 0.08).ignoresSafeArea(edges: .bottom))
    }

    private func tintSlider(_ title: String, value: Binding<Float>, range: ClosedRange<Float>, label: String) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.caption)
                .foregroundColor(.white.opacity(0.85))
                .frame(width: 92, alignment: .leading)
            Slider(value: value, in: range)
                .tint(.pink)
            Text(label)
                .font(.caption.monospacedDigit())
                .foregroundColor(.pink)
                .frame(width: 48, alignment: .trailing)
        }
    }

    private func fittedRect(for contentSize: CGSize, in containerSize: CGSize) -> CGRect {
        guard contentSize.width > 0, contentSize.height > 0,
              containerSize.width > 0, containerSize.height > 0 else {
            return CGRect(origin: .zero, size: containerSize)
        }
        let scale = min(containerSize.width / contentSize.width, containerSize.height / contentSize.height)
        let w = contentSize.width * scale
        let h = contentSize.height * scale
        return CGRect(x: (containerSize.width - w) * 0.5, y: (containerSize.height - h) * 0.5, width: w, height: h)
    }
}
