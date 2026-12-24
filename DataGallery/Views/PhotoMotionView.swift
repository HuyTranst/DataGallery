import SwiftUI
import MetalKit
import Photos

/// Khung hiển thị Metal 60 FPS cho hiệu ứng Motion trên ảnh
private struct MotionMetalCanvas: UIViewRepresentable {
    @ObservedObject var engine: PhotoMotionEngine

    func makeUIView(context: Context) -> MTKView {
        let mtkView = MTKView()
        mtkView.device = engine.device
        mtkView.framebufferOnly = false
        mtkView.preferredFramesPerSecond = 60
        mtkView.isPaused = false
        mtkView.enableSetNeedsDisplay = false
        mtkView.backgroundColor = .black
        mtkView.delegate = context.coordinator
        return mtkView
    }

    func updateUIView(_ uiView: MTKView, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(engine: engine)
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        let engine: PhotoMotionEngine
        private var lastTime: CFTimeInterval = CACurrentMediaTime()

        init(engine: PhotoMotionEngine) {
            self.engine = engine
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            let now = CACurrentMediaTime()
            let dt = Float(now - lastTime)
            lastTime = now

            guard let drawable = view.currentDrawable else { return }
            let size = view.drawableSize
            MainActor.assumeIsolated {
                engine.stepSimulation(dt: dt)
                engine.render(to: drawable, viewportSize: size)
            }
        }
    }
}

private enum MotionEditorTab: String, CaseIterable, Identifiable {
    case regions = "Vùng"
    case physics = "Chuyển động"
    case face = "Mặt & Tóc"
    case export = "Xuất MP4"
    var id: String { rawValue }
}

private enum ActiveCanvasDrag {
    case none
    case drawFreehand
    case poke
    case moveRegion(UUID, startCenter: CGPoint, startLocation: CGPoint)
    /// Kéo 1 trong 4 góc khung bao để chỉnh kích thước (signX, signY in {-1, +1})
    case resizeCorner(UUID, signX: CGFloat, signY: CGFloat, center: CGPoint)
}

/// Giao diện Motion: tạo chuyển động đàn hồi (vòng tròn chỉnh 4 góc / vẽ tay / lắc điện thoại / chạy bộ tự động), chớp mắt, mỉm cười, gió thổi tóc & xuất MP4
struct PhotoMotionView: View {
    @EnvironmentObject private var dataManager: DataManager
    @Environment(\.dismiss) private var dismiss

    let item: MediaItem
    var onExportedVideo: ((URL) -> Void)?

    @StateObject private var engine: PhotoMotionEngine
    @State private var activeTab: MotionEditorTab = .regions
    @State private var showOverlay: Bool = true
    @State private var isFreehandMode: Bool = false
    @State private var isPokeMode: Bool = false
    @State private var drawingPoints: [CGPoint] = []
    @State private var activeDrag: ActiveCanvasDrag = .none

    // Xuất MP4
    @State private var exportHeight: Int = 1080
    @State private var alsoSaveToPhotos: Bool = false
    @State private var isExporting: Bool = false
    @State private var exportProgress: Double = 0
    @State private var exportAlertMessage: String?

    init(item: MediaItem, onExportedVideo: ((URL) -> Void)? = nil) {
        self.item = item
        self.onExportedVideo = onExportedVideo
        let loaded = UIImage(contentsOfFile: item.url.path) ?? UIImage()
        _engine = StateObject(wrappedValue: PhotoMotionEngine(image: loaded))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar

                GeometryReader { geo in
                    let imageRect = fittedRect(for: engine.imageSize, in: geo.size)
                    ZStack {
                        MotionMetalCanvas(engine: engine)
                            .frame(width: imageRect.width, height: imageRect.height)
                            .position(x: imageRect.midX, y: imageRect.midY)

                        if showOverlay && !isPokeMode {
                            regionOverlayCanvas(in: imageRect)
                                .allowsHitTesting(false)
                        }

                        if isFreehandMode && drawingPoints.count > 1 {
                            Path { path in
                                for (idx, pt) in drawingPoints.enumerated() {
                                    let viewPt = CGPoint(
                                        x: imageRect.minX + pt.x * imageRect.width,
                                        y: imageRect.minY + pt.y * imageRect.height
                                    )
                                    if idx == 0 { path.move(to: viewPt) } else { path.addLine(to: viewPt) }
                                }
                            }
                            .stroke(Color.cyan, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round, dash: [6, 4]))
                            .allowsHitTesting(false)
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .contentShape(Rectangle())
                    .gesture(unifiedCanvasGesture(in: imageRect))
                }

                bottomDock
            }

            if isExporting {
                exportOverlay
            }
        }
        .onAppear {
            engine.startSensors()
            engine.detectFaces()
        }
        .onDisappear {
            engine.stopSensors()
        }
        .alert("Thông báo", isPresented: Binding(
            get: { exportAlertMessage != nil },
            set: { if !$0 { exportAlertMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(exportAlertMessage ?? "")
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.15))
                    .clipShape(Circle())
            }

            Text("Motion")
                .font(.headline)
                .foregroundColor(.white)

            Spacer()

            Button {
                isPokeMode.toggle()
                if isPokeMode { isFreehandMode = false }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: isPokeMode ? "hand.tap.fill" : "hand.tap")
                    Text(isPokeMode ? "Chạm thử" : "Chỉnh vùng")
                }
                .font(.caption.weight(.semibold))
                .foregroundColor(isPokeMode ? .black : .white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(isPokeMode ? Color.yellow : Color.white.opacity(0.15))
                .clipShape(Capsule())
            }

            Button {
                showOverlay.toggle()
            } label: {
                Image(systemName: showOverlay ? "eye.fill" : "eye.slash")
                    .font(.subheadline)
                    .foregroundColor(.white)
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(0.15))
                    .clipShape(Circle())
            }

            Button {
                engine.isPlaying.toggle()
            } label: {
                Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                    .font(.subheadline)
                    .foregroundColor(.white)
                    .frame(width: 34, height: 34)
                    .background(Color.blue)
                    .clipShape(Circle())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.85))
    }

    // MARK: - Unified Non-Blocking Visual Overlay + Hit-Test Gesture

    private func regionOverlayCanvas(in rect: CGRect) -> some View {
        Canvas { context, _ in
            for region in engine.regions {
                let isSelected = (region.id == engine.selectedRegionID)
                let cx = rect.minX + (region.center.x + CGFloat(region.dispX)) * rect.width
                let cy = rect.minY + (region.center.y + CGFloat(region.dispY)) * rect.height

                if region.kind == .circle {
                    let w = region.radiusX * 2 * rect.width
                    let h = region.radiusY * 2 * rect.height
                    let box = CGRect(x: cx - w * 0.5, y: cy - h * 0.5, width: w, height: h)

                    let fillColor = (isSelected ? Color.cyan : Color.white).opacity(isSelected ? 0.12 : 0.06)
                    let strokeColor = isSelected ? Color.cyan : Color.white.opacity(0.75)
                    context.fill(Path(ellipseIn: box), with: .color(fillColor))
                    context.stroke(Path(ellipseIn: box), with: .color(strokeColor), lineWidth: isSelected ? 2.2 : 1.4)

                    if isSelected {
                        // Khung nét đứt + 4 tay cầm ở 4 góc để kéo rộng/hẹp/to/nhỏ
                        context.stroke(
                            Path(box),
                            with: .color(Color.cyan.opacity(0.55)),
                            style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                        )
                        let corners = [
                            CGPoint(x: box.minX, y: box.minY),
                            CGPoint(x: box.maxX, y: box.minY),
                            CGPoint(x: box.minX, y: box.maxY),
                            CGPoint(x: box.maxX, y: box.maxY)
                        ]
                        for c in corners {
                            let handleRect = CGRect(x: c.x - 8, y: c.y - 8, width: 16, height: 16)
                            context.fill(Path(ellipseIn: handleRect), with: .color(.cyan))
                            context.stroke(Path(ellipseIn: handleRect), with: .color(.black), lineWidth: 1.5)
                        }
                    }
                } else if region.freehandPoints.count >= 3 {
                    var path = Path()
                    for (i, pt) in region.freehandPoints.enumerated() {
                        let px = rect.minX + (pt.x + CGFloat(region.dispX)) * rect.width
                        let py = rect.minY + (pt.y + CGFloat(region.dispY)) * rect.height
                        if i == 0 { path.move(to: CGPoint(x: px, y: py)) } else { path.addLine(to: CGPoint(x: px, y: py)) }
                    }
                    path.closeSubpath()
                    let fillColor = (isSelected ? Color.green : Color.white).opacity(isSelected ? 0.14 : 0.06)
                    let strokeColor = isSelected ? Color.green : Color.white.opacity(0.75)
                    context.fill(path, with: .color(fillColor))
                    context.stroke(path, with: .color(strokeColor), lineWidth: isSelected ? 2.2 : 1.4)
                }
            }
        }
    }

    private func unifiedCanvasGesture(in rect: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { val in
                let nx = min(1, max(0, (val.location.x - rect.minX) / max(1, rect.width)))
                let ny = min(1, max(0, (val.location.y - rect.minY) / max(1, rect.height)))
                let normPt = CGPoint(x: nx, y: ny)

                if case .none = activeDrag {
                    if isFreehandMode {
                        activeDrag = .drawFreehand
                        drawingPoints = [normPt]
                        return
                    }
                    if isPokeMode {
                        activeDrag = .poke
                        engine.poke(at: normPt, velocity: CGPoint(x: val.translation.width, y: val.translation.height))
                        return
                    }

                    // 1. Ưu tiên kiểm tra chạm vào 4 góc của vùng đang chọn
                    if let selID = engine.selectedRegionID,
                       let sel = engine.regions.first(where: { $0.id == selID }),
                       sel.kind == .circle {
                        let cx = rect.minX + (sel.center.x + CGFloat(sel.dispX)) * rect.width
                        let cy = rect.minY + (sel.center.y + CGFloat(sel.dispY)) * rect.height
                        let hw = sel.radiusX * rect.width
                        let hh = sel.radiusY * rect.height
                        let cornerDefs: [(CGFloat, CGFloat)] = [(-1, -1), (1, -1), (-1, 1), (1, 1)]
                        for (sx, sy) in cornerDefs {
                            let cornerPt = CGPoint(x: cx + sx * hw, y: cy + sy * hh)
                            if hypot(val.startLocation.x - cornerPt.x, val.startLocation.y - cornerPt.y) <= 26 {
                                activeDrag = .resizeCorner(sel.id, signX: sx, signY: sy, center: sel.center)
                                return
                            }
                        }
                    }

                    // 2. Kiểm tra chạm vào bất kỳ vòng tròn / vùng vẽ tay nào (duyệt ngược để ưu tiên vùng trên)
                    let startNx = (val.startLocation.x - rect.minX) / max(1, rect.width)
                    let startNy = (val.startLocation.y - rect.minY) / max(1, rect.height)
                    for region in engine.regions.reversed() {
                        let dx = Float(startNx - (region.center.x + CGFloat(region.dispX)))
                        let dy = Float(startNy - (region.center.y + CGFloat(region.dispY)))
                        let bound = region.boundaryRadius(dx: dx, dy: dy)
                        if hypot(dx, dy) <= bound * 1.15 {
                            engine.selectedRegionID = region.id
                            activeDrag = .moveRegion(region.id, startCenter: region.center, startLocation: val.startLocation)
                            return
                        }
                    }
                    return
                }

                // Tiếp tục xử lý drag hiện tại
                switch activeDrag {
                case .none:
                    break
                case .drawFreehand:
                    if let last = drawingPoints.last {
                        if hypot(last.x - nx, last.y - ny) > 0.012 {
                            drawingPoints.append(normPt)
                        }
                    } else {
                        drawingPoints.append(normPt)
                    }
                case .poke:
                    engine.poke(at: normPt, velocity: CGPoint(x: val.translation.width, y: val.translation.height))
                case .moveRegion(let id, let startCenter, let startLoc):
                    guard let idx = engine.regions.firstIndex(where: { $0.id == id }) else { return }
                    let dxNorm = (val.location.x - startLoc.x) / max(1, rect.width)
                    let dyNorm = (val.location.y - startLoc.y) / max(1, rect.height)
                    let newCenter = CGPoint(
                        x: min(0.95, max(0.05, startCenter.x + dxNorm)),
                        y: min(0.95, max(0.05, startCenter.y + dyNorm))
                    )
                    if engine.regions[idx].kind == .freehand {
                        let shiftX = newCenter.x - engine.regions[idx].center.x
                        let shiftY = newCenter.y - engine.regions[idx].center.y
                        for pIdx in engine.regions[idx].freehandPoints.indices {
                            engine.regions[idx].freehandPoints[pIdx].x += shiftX
                            engine.regions[idx].freehandPoints[pIdx].y += shiftY
                        }
                    }
                    engine.regions[idx].center = newCenter
                case .resizeCorner(let id, _, _, let center):
                    guard let idx = engine.regions.firstIndex(where: { $0.id == id }) else { return }
                    let newRx = min(0.45, max(0.04, abs(nx - center.x)))
                    let newRy = min(0.45, max(0.04, abs(ny - center.y)))
                    engine.regions[idx].radiusX = newRx
                    engine.regions[idx].radiusY = newRy
                }
            }
            .onEnded { _ in
                if case .drawFreehand = activeDrag {
                    if drawingPoints.count >= 5 {
                        engine.addFreehandRegion(points: drawingPoints)
                    }
                    drawingPoints.removeAll()
                    isFreehandMode = false
                }
                activeDrag = .none
            }
    }

    // MARK: - Bottom Control Dock

    private var bottomDock: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(MotionEditorTab.allCases) { tab in
                    Button {
                        activeTab = tab
                    } label: {
                        Text(tab.rawValue)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(activeTab == tab ? .black : .white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(activeTab == tab ? Color.white : Color.white.opacity(0.12))
                            .clipShape(Capsule())
                    }
                }
            }

            Group {
                switch activeTab {
                case .regions: regionsTab
                case .physics: physicsTab
                case .face: faceTab
                case .export: exportTab
                }
            }
            .frame(minHeight: 165)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color(white: 0.08).ignoresSafeArea(edges: .bottom))
    }

    /// Binding an toàn theo UUID để tránh crash Index out of range khi xóa vùng cuối cùng
    private func safeRegionBinding(
        id: UUID,
        get: @escaping (MotionRegion) -> Float,
        set: @escaping (inout MotionRegion, Float) -> Void
    ) -> Binding<Float> {
        Binding(
            get: {
                guard let r = engine.regions.first(where: { $0.id == id }) else { return 0.5 }
                return get(r)
            },
            set: { newVal in
                guard let idx = engine.regions.firstIndex(where: { $0.id == id }) else { return }
                set(&engine.regions[idx], newVal)
            }
        )
    }

    private var regionsTab: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button {
                        isFreehandMode = false
                        isPokeMode = false
                        engine.addCircleRegion()
                    } label: {
                        Label("Thêm vòng tròn", systemImage: "plus.circle")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(Color.blue.opacity(0.85)).foregroundColor(.white).clipShape(Capsule())
                    }

                    Button {
                        isFreehandMode.toggle()
                        isPokeMode = false
                        drawingPoints.removeAll()
                    } label: {
                        Label(isFreehandMode ? "Đang vẽ tay..." : "Vẽ tay", systemImage: "scribble.variable")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(isFreehandMode ? Color.cyan : Color.white.opacity(0.15))
                            .foregroundColor(isFreehandMode ? .black : .white)
                            .clipShape(Capsule())
                    }

                    Button {
                        engine.addTwoDefaultCircles()
                    } label: {
                        Label("2 vòng mặc định", systemImage: "circle.grid.2x1")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(Color.white.opacity(0.15)).foregroundColor(.white).clipShape(Capsule())
                    }

                    Button(role: .destructive) {
                        engine.deleteSelectedRegion()
                    } label: {
                        Label("Xóa vùng", systemImage: "trash")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(Color.red.opacity(0.75)).foregroundColor(.white).clipShape(Capsule())
                    }
                    .disabled(engine.selectedRegionID == nil || engine.regions.isEmpty)
                }
            }

            if let selID = engine.selectedRegionID,
               let selected = engine.regions.first(where: { $0.id == selID }) {
                if selected.kind == .circle {
                    sliderRow(
                        title: "Kích thước",
                        value: safeRegionBinding(
                            id: selID,
                            get: { Float($0.radiusX) },
                            set: { region, v in
                                let ratio = region.radiusY / max(0.01, region.radiusX)
                                region.radiusX = CGFloat(v)
                                region.radiusY = min(0.45, max(0.04, CGFloat(v) * ratio))
                            }
                        ),
                        range: 0.04...0.40,
                        label: "\(Int(selected.radiusX * 100))%"
                    )
                }
                sliderRow(
                    title: "Độ đàn hồi",
                    value: safeRegionBinding(
                        id: selID,
                        get: { $0.elasticity },
                        set: { $0.elasticity = $1 }
                    ),
                    range: 0.15...1.0,
                    label: "\(Int(selected.elasticity * 100))%"
                )
                sliderRow(
                    title: "Độ mượt viền",
                    value: safeRegionBinding(
                        id: selID,
                        get: { $0.softness },
                        set: { $0.softness = $1 }
                    ),
                    range: 0.1...1.0,
                    label: "\(Int(selected.softness * 100))%"
                )
            } else {
                Text("Chạm vào vòng tròn (hoặc 4 góc để kéo kích thước) hoặc bấm Thêm vòng tròn / Vẽ tay.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.vertical, 16)
            }
        }
    }

    private var physicsTab: some View {
        VStack(spacing: 10) {
            Picker("Chế độ", selection: $engine.settings.driveMode) {
                ForEach(MotionDriveMode.allCases) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .pickerStyle(.segmented)

            if engine.settings.driveMode != .sensor {
                Picker("Kiểu tự động", selection: $engine.settings.autoPattern) {
                    ForEach(MotionAutoPattern.allCases) { p in
                        Text(p.rawValue).tag(p)
                    }
                }
                .pickerStyle(.segmented)
            }

            sliderRow(
                title: "Rung nhiều / ít",
                value: $engine.settings.intensity,
                range: 0.1...2.0,
                label: String(format: "%.1fx", engine.settings.intensity)
            )
            sliderRow(
                title: "Nhanh / chậm",
                value: $engine.settings.speed,
                range: 0.25...3.0,
                label: String(format: "%.1fx", engine.settings.speed)
            )
        }
    }

    private var faceTab: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 9) {
                HStack {
                    Text(engine.isDetectingFaces
                         ? "Đang nhận diện khuôn mặt..."
                         : (engine.faces.isEmpty ? "Chưa thấy mặt (Gió tóc vẫn chạy)" : "Đã nhận diện \(engine.faces.count) khuôn mặt"))
                        .font(.caption)
                        .foregroundColor(engine.faces.isEmpty ? .orange : .green)
                    Spacer()
                    Button("Quét lại") {
                        engine.detectFaces()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.cyan)
                }

                Toggle("Chớp mắt tự nhiên", isOn: $engine.settings.enableBlink)
                    .font(.subheadline)
                    .foregroundColor(.white)

                if engine.settings.enableBlink {
                    sliderRow(
                        title: "Độ rộng chớp",
                        value: $engine.settings.blinkStrength,
                        range: 0.4...1.6,
                        label: engine.settings.blinkStrength < 0.8 ? "Nhẹ" : (engine.settings.blinkStrength > 1.25 ? "Rộng" : "Vừa")
                    )
                    sliderRow(
                        title: "Chu kỳ chớp",
                        value: $engine.settings.blinkInterval,
                        range: 1.5...6.0,
                        label: String(format: "%.1fs", engine.settings.blinkInterval)
                    )
                }

                Toggle("Môi mỉm cười", isOn: $engine.settings.enableSmile)
                    .font(.subheadline)
                    .foregroundColor(.white)

                if engine.settings.enableSmile {
                    sliderRow(
                        title: "Độ rộng cười",
                        value: $engine.settings.smileIntensity,
                        range: 0.15...1.3,
                        label: "\(Int(engine.settings.smileIntensity * 100))%"
                    )
                }

                Divider().background(Color.white.opacity(0.2))

                Toggle("Gió thổi nhẹ tóc bay", isOn: $engine.settings.enableWind)
                    .font(.subheadline)
                    .foregroundColor(.white)

                if engine.settings.enableWind {
                    Picker("Hướng gió", selection: $engine.settings.windDirection) {
                        ForEach(WindDirection.allCases) { d in
                            Text(d.rawValue).tag(d)
                        }
                    }
                    .pickerStyle(.segmented)

                    sliderRow(
                        title: "Độ mạnh gió",
                        value: $engine.settings.windIntensity,
                        range: 0.1...1.5,
                        label: String(format: "%.1fx", engine.settings.windIntensity)
                    )
                    sliderRow(
                        title: "Tốc độ gió",
                        value: $engine.settings.windSpeed,
                        range: 0.3...2.5,
                        label: String(format: "%.1fx", engine.settings.windSpeed)
                    )
                }
            }
        }
        .frame(maxHeight: 200)
    }

    private var exportTab: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Thời lượng")
                    .font(.caption)
                    .foregroundColor(.white)
                Spacer()
                Picker("Thời lượng", selection: $engine.settings.exportDuration) {
                    Text("3s").tag(3.0)
                    Text("6s").tag(6.0)
                    Text("10s").tag(10.0)
                }
                .pickerStyle(.segmented)
                .frame(width: 190)
            }

            HStack {
                Text("Độ phân giải")
                    .font(.caption)
                    .foregroundColor(.white)
                Spacer()
                Picker("Độ phân giải", selection: $exportHeight) {
                    Text("720p").tag(720)
                    Text("1080p").tag(1080)
                }
                .pickerStyle(.segmented)
                .frame(width: 190)
            }

            Toggle("Lưu thêm vào Bộ sưu tập iPhone", isOn: $alsoSaveToPhotos)
                .font(.caption)
                .foregroundColor(.white)

            Button {
                startExport()
            } label: {
                Label("Xuất Video MP4 vào Album", systemImage: "square.and.arrow.down.fill")
                    .font(.subheadline.weight(.bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color.blue)
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .disabled(isExporting)
        }
    }

    private var exportOverlay: some View {
        ZStack {
            Color.black.opacity(0.72).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView(value: exportProgress)
                    .progressViewStyle(.linear)
                    .tint(.cyan)
                    .frame(width: 220)
                Text("Đang xuất MP4... \(Int(exportProgress * 100))%")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
            }
            .padding(24)
            .background(Color(white: 0.14))
            .clipShape(RoundedRectangle(cornerRadius: 16))
        }
    }

    private func sliderRow(title: String, value: Binding<Float>, range: ClosedRange<Float>, label: String) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.caption)
                .foregroundColor(.white.opacity(0.85))
                .frame(width: 96, alignment: .leading)
            Slider(value: value, in: range)
                .tint(.cyan)
            Text(label)
                .font(.caption.monospacedDigit())
                .foregroundColor(.cyan)
                .frame(width: 44, alignment: .trailing)
        }
    }

    private func startExport() {
        isExporting = true
        exportProgress = 0
        Task {
            do {
                let tempURL = try await engine.exportMP4(
                    resolutionHeight: exportHeight,
                    fps: 30,
                    durationSeconds: engine.settings.exportDuration
                ) { prog in
                    Task { @MainActor in
                        exportProgress = prog
                    }
                }

                let targetDir: URL
                if let albumName = item.albumName, !albumName.isEmpty {
                    targetDir = dataManager.dataDirectoryURL.appendingPathComponent(albumName, isDirectory: true)
                } else {
                    targetDir = dataManager.dataDirectoryURL
                }
                try? FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

                let baseName = item.url.deletingPathExtension().lastPathComponent
                let finalName = "\(baseName)_motion_\(Int(Date().timeIntervalSince1970)).mp4"
                let destURL = targetDir.appendingPathComponent(finalName)
                try? FileManager.default.removeItem(at: destURL)
                try FileManager.default.moveItem(at: tempURL, to: destURL)

                if alsoSaveToPhotos {
                    let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                    if status == .authorized || status == .limited {
                        try? await PHPhotoLibrary.shared().performChanges {
                            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: destURL)
                        }
                    }
                }

                dataManager.reloadData()
                onExportedVideo?(destURL)
                isExporting = false
                exportAlertMessage = "Đã xuất video MP4 vào album thành công: \(finalName)"
            } catch {
                isExporting = false
                exportAlertMessage = "Lỗi xuất video: \(error.localizedDescription)"
            }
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
        return CGRect(
            x: (containerSize.width - w) * 0.5,
            y: (containerSize.height - h) * 0.5,
            width: w,
            height: h
        )
    }
}
