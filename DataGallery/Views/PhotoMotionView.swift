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
            Task { @MainActor in
                engine.stepSimulation(dt: dt)
                engine.render(to: drawable, viewportSize: size)
            }
        }
    }
}

private enum MotionEditorTab: String, CaseIterable, Identifiable {
    case regions = "Vùng"
    case physics = "Chuyển động"
    case face = "Khuôn mặt"
    case export = "Xuất MP4"
    var id: String { rawValue }
}

/// Giao diện Motion: tạo chuyển động đàn hồi (vòng tròn / vẽ tay / lắc điện thoại / tự động), chớp mắt, mỉm cười & xuất MP4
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

                // Khung Canvas xem trước & tương tác
                GeometryReader { geo in
                    let imageRect = fittedRect(for: engine.imageSize, in: geo.size)
                    ZStack {
                        MotionMetalCanvas(engine: engine)
                            .frame(width: imageRect.width, height: imageRect.height)
                            .position(x: imageRect.midX, y: imageRect.midY)

                        if showOverlay && !isPokeMode {
                            regionOverlay(in: imageRect)
                        }

                        // Nét vẽ tay đang vẽ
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
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(canvasGesture(in: imageRect))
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

    // MARK: - Region Overlays & Gestures

    @ViewBuilder
    private func regionOverlay(in rect: CGRect) -> some View {
        ForEach(engine.regions) { region in
            let isSelected = (region.id == engine.selectedRegionID)
            let cx = rect.minX + (region.center.x + CGFloat(region.dispX)) * rect.width
            let cy = rect.minY + (region.center.y + CGFloat(region.dispY)) * rect.height

            if region.kind == .circle {
                let w = region.radiusX * 2 * rect.width
                let h = region.radiusY * 2 * rect.height

                ZStack {
                    Ellipse()
                        .fill((isSelected ? Color.cyan : Color.white).opacity(0.10))
                        .overlay(
                            Ellipse()
                                .stroke(isSelected ? Color.cyan : Color.white.opacity(0.75), lineWidth: isSelected ? 2.2 : 1.4)
                        )
                        .frame(width: w, height: h)
                        .position(x: cx, y: cy)
                        .gesture(
                            DragGesture()
                                .onChanged { val in
                                    guard !isFreehandMode else { return }
                                    engine.selectedRegionID = region.id
                                    let nx = (val.location.x - rect.minX) / max(1, rect.width)
                                    let ny = (val.location.y - rect.minY) / max(1, rect.height)
                                    if let idx = engine.regions.firstIndex(where: { $0.id == region.id }) {
                                        engine.regions[idx].center = CGPoint(
                                            x: min(0.95, max(0.05, nx)),
                                            y: min(0.95, max(0.05, ny))
                                        )
                                    }
                                }
                        )

                    if isSelected {
                        // Tay cầm chỉnh kích thước ở cạnh phải
                        Circle()
                            .fill(Color.cyan)
                            .frame(width: 22, height: 22)
                            .overlay(Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 10, weight: .bold)).foregroundColor(.black))
                            .position(x: cx + w * 0.5, y: cy)
                            .gesture(
                                DragGesture()
                                    .onChanged { val in
                                        let rx = abs(val.location.x - cx) / max(1, rect.width)
                                        let clamped = min(0.45, max(0.04, rx))
                                        if let idx = engine.regions.firstIndex(where: { $0.id == region.id }) {
                                            let ratio = engine.regions[idx].radiusY / max(0.01, engine.regions[idx].radiusX)
                                            engine.regions[idx].radiusX = clamped
                                            engine.regions[idx].radiusY = min(0.45, max(0.04, clamped * ratio))
                                        }
                                    }
                            )
                    }
                }
            } else if region.freehandPoints.count >= 3 {
                Path { path in
                    for (i, pt) in region.freehandPoints.enumerated() {
                        let px = rect.minX + (pt.x + CGFloat(region.dispX)) * rect.width
                        let py = rect.minY + (pt.y + CGFloat(region.dispY)) * rect.height
                        if i == 0 { path.move(to: CGPoint(x: px, y: py)) } else { path.addLine(to: CGPoint(x: px, y: py)) }
                    }
                    path.closeSubpath()
                }
                .fill((isSelected ? Color.green : Color.white).opacity(0.12))
                .overlay(
                    Path { path in
                        for (i, pt) in region.freehandPoints.enumerated() {
                            let px = rect.minX + (pt.x + CGFloat(region.dispX)) * rect.width
                            let py = rect.minY + (pt.y + CGFloat(region.dispY)) * rect.height
                            if i == 0 { path.move(to: CGPoint(x: px, y: py)) } else { path.addLine(to: CGPoint(x: px, y: py)) }
                        }
                        path.closeSubpath()
                    }
                    .stroke(isSelected ? Color.green : Color.white.opacity(0.75), lineWidth: isSelected ? 2 : 1.3)
                )
                .onTapGesture {
                    engine.selectedRegionID = region.id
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

                if isFreehandMode {
                    if let last = drawingPoints.last {
                        if hypot(last.x - nx, last.y - ny) > 0.012 {
                            drawingPoints.append(normPt)
                        }
                    } else {
                        drawingPoints.append(normPt)
                    }
                } else if isPokeMode {
                    engine.poke(at: normPt, velocity: CGPoint(x: val.translation.width, y: val.translation.height))
                }
            }
            .onEnded { _ in
                if isFreehandMode {
                    if drawingPoints.count >= 5 {
                        engine.addFreehandRegion(points: drawingPoints)
                    }
                    drawingPoints.removeAll()
                    isFreehandMode = false
                }
            }
    }

    // MARK: - Bottom Control Dock

    private var bottomDock: some View {
        VStack(spacing: 10) {
            // Thanh chọn tab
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

            // Nội dung từng tab
            Group {
                switch activeTab {
                case .regions: regionsTab
                case .physics: physicsTab
                case .face: faceTab
                case .export: exportTab
                }
            }
            .frame(minHeight: 150)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color(white: 0.08).ignoresSafeArea(edges: .bottom))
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
                    .disabled(engine.selectedRegionID == nil)
                }
            }

            if let selID = engine.selectedRegionID,
               let idx = engine.regions.firstIndex(where: { $0.id == selID }) {
                if engine.regions[idx].kind == .circle {
                    sliderRow(
                        title: "Kích thước",
                        value: Binding(
                            get: { Float(engine.regions[idx].radiusX) },
                            set: { v in
                                engine.regions[idx].radiusX = CGFloat(v)
                                engine.regions[idx].radiusY = CGFloat(v)
                            }
                        ),
                        range: 0.04...0.40,
                        label: "\(Int(engine.regions[idx].radiusX * 100))%"
                    )
                }
                sliderRow(
                    title: "Độ đàn hồi",
                    value: $engine.regions[idx].elasticity,
                    range: 0.15...1.0,
                    label: "\(Int(engine.regions[idx].elasticity * 100))%"
                )
                sliderRow(
                    title: "Độ mượt viền",
                    value: $engine.regions[idx].softness,
                    range: 0.1...1.0,
                    label: "\(Int(engine.regions[idx].softness * 100))%"
                )
            } else {
                Text("Chạm vào vòng tròn hoặc vẽ tay lên ảnh để chỉnh sửa.")
                    .font(.caption)
                    .foregroundColor(.secondary)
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
        VStack(spacing: 10) {
            HStack {
                Text(engine.isDetectingFaces
                     ? "Đang nhận diện khuôn mặt..."
                     : (engine.faces.isEmpty ? "Chưa tìm thấy khuôn mặt rõ nét" : "Đã nhận diện \(engine.faces.count) khuôn mặt"))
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
                    title: "Chu kỳ chớp",
                    value: $engine.settings.blinkInterval,
                    range: 1.5...6.0,
                    label: String(format: "%.1fs", engine.settings.blinkInterval)
                )
            }

            Toggle("Môi mỉm cười tự nhiên", isOn: $engine.settings.enableSmile)
                .font(.subheadline)
                .foregroundColor(.white)

            if engine.settings.enableSmile {
                sliderRow(
                    title: "Mức độ cười",
                    value: $engine.settings.smileIntensity,
                    range: 0.1...1.0,
                    label: "\(Int(engine.settings.smileIntensity * 100))%"
                )
            }
        }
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

                // Lưu vào đúng album hiện tại của ảnh gốc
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
