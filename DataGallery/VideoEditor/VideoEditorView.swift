import SwiftUI

/// Giao diện chính của Trình Biên tập Video (thiết kế tối hiện đại kiểu CapCut)
struct VideoEditorView: View {
    @EnvironmentObject private var dataManager: DataManager
    @Environment(\.dismiss) private var dismiss

    @StateObject private var vm: VideoEditorViewModel

    // Các Sheet công cụ
    @State private var activeSheet: EditorSheet? = nil
    @State private var isFullscreenPreview: Bool = false
    @State private var showingRenameAlert: Bool = false
    @State private var renameText: String = ""
    @State private var audioFileToSave: URL? = nil

    // Trạng thái Zoom 2 ngón tay & Kéo vị trí trực tiếp trên khung Preview
    @State private var previewPanSnapshot: VideoProject? = nil
    @State private var previewPanClipID: UUID? = nil
    @State private var previewPinchSnapshot: VideoProject? = nil
    @State private var previewPinchClipID: UUID? = nil
    @State private var previewGestureInitZoom: Double = 1.0
    @State private var previewGestureInitOffsetX: Double = 0.0
    @State private var previewGestureInitOffsetY: Double = 0.0

    enum EditorSheet: Identifiable {
        case addMedia
        case clipEdit
        case speed
        case colorFilter
        case crop
        case volume
        case audioLibrary
        case audioEdit(UUID)
        case effectsLibrary
        case effectEdit(UUID)
        case transition(Int)
        case textEdit(UUID)
        case exportVideo

        var id: String {
            switch self {
            case .addMedia: return "addMedia"
            case .clipEdit: return "clipEdit"
            case .speed: return "speed"
            case .colorFilter: return "colorFilter"
            case .crop: return "crop"
            case .volume: return "volume"
            case .audioLibrary: return "audioLibrary"
            case .audioEdit(let id): return "audioEdit_\(id.uuidString)"
            case .effectsLibrary: return "effectsLibrary"
            case .effectEdit(let id): return "effectEdit_\(id.uuidString)"
            case .transition(let idx): return "transition_\(idx)"
            case .textEdit(let id): return "textEdit_\(id.uuidString)"
            case .exportVideo: return "exportVideo"
            }
        }
    }

    init(project: VideoProject) {
        _vm = StateObject(wrappedValue: VideoEditorViewModel(project: project))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {
                // 1. Thanh trên cùng (Đóng `<`, Tên dự án + Tỷ lệ khung hình + Lưu, Nút hồng đỏ Xuất `->`)
                topNavigationBar

                // 2. Khu vực A - Khung Preview Video
                previewArea
                    .frame(maxWidth: .infinity)
                    .layoutPriority(1)

                // 3. Thanh điều khiển phát thử (00:05 / 00:16, Play/Pause, Undo, Redo, Fullscreen)
                playbackControlBar

                // 4. Khu vực B - Timeline nhiều lớp (Video/Ảnh, Âm thanh Waveform, Hiệu ứng, Chữ)
                VideoTimelineView(
                    vm: vm,
                    onTapAddMedia: {
                        vm.pause()
                        activeSheet = .addMedia
                    },
                    onTapTransitionAfterClipIndex: { idx in
                        vm.pause()
                        activeSheet = .transition(idx)
                    },
                    onTapAudioClip: { audio in
                        vm.pause()
                        activeSheet = .audioEdit(audio.id)
                    },
                    onTapEffectClip: { eff in
                        vm.pause()
                        activeSheet = .effectEdit(eff.id)
                    },
                    onTapTextClip: { txt in
                        vm.pause()
                        activeSheet = .textEdit(txt.id)
                    }
                )
                .frame(height: 252)

                // 5. Thanh công cụ 10 nút chỉnh sửa phía dưới (kiểu CapCut)
                bottomToolbar
            }

            // Banner thông báo trạng thái ngắn gọn
            if let banner = vm.statusBanner {
                VStack {
                    Text(banner)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.82))
                        .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 1))
                        .clipShape(Capsule())
                        .padding(.top, 56)
                    Spacer()
                }
                .transition(.opacity)
                .allowsHitTesting(false)
            }
        }
        .preferredColorScheme(.dark)
        .onDisappear {
            vm.pause()
            VideoProjectStore.shared.saveProject(vm.project)
        }
        .alert("Đổi tên dự án", isPresented: $showingRenameAlert) {
            TextField("Tên dự án", text: $renameText)
            Button("Hủy", role: .cancel) {}
            Button("Lưu") {
                let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    vm.commitMutation { $0.name = trimmed }
                }
            }
        }
        .fullScreenCover(isPresented: $isFullscreenPreview) {
            fullscreenPreviewOverlay
        }
        .sheet(item: $activeSheet) { sheet in
            sheetContent(for: sheet)
        }
        .sheet(isPresented: Binding(
            get: { audioFileToSave != nil },
            set: { if !$0 { audioFileToSave = nil } }
        )) {
            if let audioURL = audioFileToSave {
                ShareSheet(items: [audioURL])
            }
        }
    }

    // MARK: - 1. Top Bar

    private var topNavigationBar: some View {
        HStack(spacing: 10) {
            // Nút quay lại tròn tối
            Button {
                vm.pause()
                VideoProjectStore.shared.saveProject(vm.project)
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.headline.weight(.semibold))
                    .foregroundColor(.white)
                    .frame(width: 38, height: 38)
                    .background(Color.white.opacity(0.14))
                    .clipShape(Circle())
            }

            // Tên dự án (chạm để đổi tên)
            Button {
                renameText = vm.project.name
                showingRenameAlert = true
            } label: {
                Text(vm.project.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
            }

            Spacer()

            // Chọn nhanh tỷ lệ khung hình 9:16 / 16:9 / 1:1
            Menu {
                ForEach(VideoAspectRatio.allCases) { ratio in
                    Button {
                        vm.commitMutation { $0.aspectRatio = ratio }
                    } label: {
                        HStack {
                            Text("Tỷ lệ \(ratio.rawValue)")
                            if vm.project.aspectRatio == ratio {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Text(vm.project.aspectRatio.rawValue)
                    .font(.caption.weight(.bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.14))
                    .clipShape(Capsule())
            }

            // Lưu thủ công
            Button {
                vm.saveManually()
            } label: {
                Image(systemName: "square.and.arrow.down")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.14))
                    .clipShape(Circle())
            }

            // Nút Xuất Video màu hồng đỏ nổi bật giống hình mẫu
            Button {
                vm.pause()
                activeSheet = .exportVideo
            } label: {
                Image(systemName: "arrow.right")
                    .font(.headline.weight(.bold))
                    .foregroundColor(.white)
                    .frame(width: 38, height: 38)
                    .background(Color(red: 0.96, green: 0.16, blue: 0.36))
                    .clipShape(Circle())
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 6)
    }

    // MARK: - 2. Khung Preview Video

    private var previewArea: some View {
        GeometryReader { geo in
            let availW = max(80, geo.size.width - 24)
            let availH = max(120, geo.size.height - 8)
            let targetRatio = vm.project.aspectRatio.ratioValue
            let boxSize: CGSize = {
                if availW / availH > targetRatio {
                    return CGSize(width: availH * targetRatio, height: availH)
                } else {
                    return CGSize(width: availW, height: availW / targetRatio)
                }
            }()

            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(white: 0.08))
                    .frame(width: boxSize.width, height: boxSize.height)

                if let img = vm.previewImage {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .frame(width: boxSize.width, height: boxSize.height)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 4)
                                .onChanged { val in
                                    guard let active = vm.activeVideoClipAtPlayhead else { return }
                                    if previewPanSnapshot == nil {
                                        previewPanSnapshot = vm.project
                                        previewPanClipID = active.id
                                        previewGestureInitOffsetX = active.offsetX
                                        previewGestureInitOffsetY = active.offsetY
                                        vm.selectedVideoClipID = active.id
                                    }
                                    guard let cid = previewPanClipID else { return }
                                    let dx = Double(val.translation.width / max(1, boxSize.width))
                                    let dy = Double(val.translation.height / max(1, boxSize.height))
                                    vm.applyLiveMutation({ proj in
                                        if let idx = proj.videoClips.firstIndex(where: { $0.id == cid }) {
                                            proj.videoClips[idx].offsetX = max(-0.8, min(0.8, previewGestureInitOffsetX + dx))
                                            proj.videoClips[idx].offsetY = max(-0.8, min(0.8, previewGestureInitOffsetY + dy))
                                        }
                                    }, refreshPreview: true)
                                }
                                .onEnded { _ in
                                    if let snap = previewPanSnapshot {
                                        vm.finishLiveMutation(previousSnapshot: snap)
                                    }
                                    previewPanSnapshot = nil
                                    previewPanClipID = nil
                                }
                        )
                        .simultaneousGesture(
                            MagnificationGesture()
                                .onChanged { scale in
                                    guard let active = vm.activeVideoClipAtPlayhead else { return }
                                    if previewPinchSnapshot == nil {
                                        previewPinchSnapshot = vm.project
                                        previewPinchClipID = active.id
                                        previewGestureInitZoom = active.zoom
                                        vm.selectedVideoClipID = active.id
                                    }
                                    guard let cid = previewPinchClipID else { return }
                                    let newZoom = max(0.5, min(4.0, previewGestureInitZoom * Double(scale)))
                                    vm.applyLiveMutation({ proj in
                                        if let idx = proj.videoClips.firstIndex(where: { $0.id == cid }) {
                                            proj.videoClips[idx].zoom = newZoom
                                        }
                                    }, refreshPreview: true)
                                }
                                .onEnded { _ in
                                    if let snap = previewPinchSnapshot {
                                        vm.finishLiveMutation(previousSnapshot: snap)
                                    }
                                    previewPinchSnapshot = nil
                                    previewPinchClipID = nil
                                }
                        )
                        .onTapGesture(count: 2) {
                            vm.toggleFillFrameForActiveClip()
                        }
                        .overlay(alignment: .bottomTrailing) {
                            if let active = vm.activeVideoClipAtPlayhead {
                                Button {
                                    vm.toggleFillFrameForActiveClip()
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: active.zoom > 1.05 ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                                            .font(.caption2.bold())
                                        Text(active.zoom > 1.05 ? "Vừa khung" : "Đầy khung")
                                            .font(.caption2.weight(.semibold))
                                    }
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(Color.black.opacity(0.65))
                                    .overlay(Capsule().stroke(Color.white.opacity(0.28), lineWidth: 1))
                                    .clipShape(Capsule())
                                }
                                .padding(8)
                            }
                        }
                } else if vm.project.videoClips.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "film.stack")
                            .font(.largeTitle)
                            .foregroundColor(.white.opacity(0.45))
                        Text("Nhấn + để thêm ảnh hoặc video")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.6))
                        Button {
                            activeSheet = .addMedia
                        } label: {
                            Text("Chọn từ Album")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(Color.pink)
                                .foregroundColor(.white)
                                .clipShape(Capsule())
                        }
                    }
                    .frame(width: boxSize.width, height: boxSize.height)
                }

                if vm.isProcessingReverse || vm.isExtractingAudio {
                    VStack(spacing: 8) {
                        ProgressView().tint(.white)
                        Text(vm.isExtractingAudio ? "Đang trích xuất âm thanh..." : "Đang xử lý đảo ngược video...")
                            .font(.caption)
                            .foregroundColor(.white)
                    }
                    .padding(14)
                    .background(Color.black.opacity(0.75))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - 3. Thanh Play / Thời gian / Undo / Redo / Fullscreen

    private var playbackControlBar: some View {
        HStack {
            // Thời gian hiện tại / tổng thời lượng
            HStack(spacing: 2) {
                Text(vm.formatTime(vm.currentTime))
                    .foregroundColor(.white)
                Text("/")
                    .foregroundColor(.white.opacity(0.45))
                Text(vm.formatTime(vm.project.totalDuration))
                    .foregroundColor(.white.opacity(0.55))
            }
            .font(.caption.monospacedDigit().weight(.medium))

            Spacer()

            // Tua lui 2s - Play/Pause - Tua tới 2s
            HStack(spacing: 18) {
                Button {
                    vm.stepTime(by: -2.0)
                } label: {
                    Image(systemName: "gobackward.5")
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.8))
                }

                Button {
                    vm.togglePlayPause()
                } label: {
                    Image(systemName: vm.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .foregroundColor(.white)
                        .frame(width: 34, height: 34)
                }

                Button {
                    vm.stepTime(by: 2.0)
                } label: {
                    Image(systemName: "goforward.5")
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.8))
                }
            }

            Spacer()

            // Undo, Redo, Fullscreen
            HStack(spacing: 14) {
                Button {
                    vm.undo()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.subheadline)
                        .foregroundColor(vm.canUndo ? .white : .white.opacity(0.3))
                }
                .disabled(!vm.canUndo)

                Button {
                    vm.redo()
                } label: {
                    Image(systemName: "arrow.uturn.forward")
                        .font(.subheadline)
                        .foregroundColor(vm.canRedo ? .white : .white.opacity(0.3))
                }
                .disabled(!vm.canRedo)

                Button {
                    isFullscreenPreview = true
                } label: {
                    Image(systemName: "viewfinder")
                        .font(.subheadline)
                        .foregroundColor(.white)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: - 4. Thanh công cụ ngữ cảnh phía dưới (tự hiện trực tiếp Phân chia, Tua ngược, Trích âm thanh, Sao chép khi chọn Video / Nhạc)

    private var bottomToolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let audioID = vm.selectedAudioClipID {
                    // Thanh công cụ trực tiếp cho NHẠC / ÂM THANH
                    toolButton(title: "Quay lại", icon: "chevron.left") {
                        vm.clearAllSelections()
                    }
                    toolButton(title: "Phân chia", icon: "scissors", accent: true) {
                        vm.pause()
                        vm.splitAudioClipAtPlayhead(id: audioID)
                    }
                    toolButton(title: "Sao chép", icon: "plus.square.on.square") {
                        vm.pause()
                        vm.duplicateAudioClip(id: audioID)
                    }
                    toolButton(title: "Save nhạc", icon: "square.and.arrow.down") {
                        vm.pause()
                        if let audio = vm.project.audioClips.first(where: { $0.id == audioID }) {
                            audioFileToSave = VideoProjectStore.resolveURL(for: audio.relativePath)
                        }
                    }
                    toolButton(title: "Chỉnh nhạc", icon: "slider.horizontal.3") {
                        vm.pause()
                        activeSheet = .audioEdit(audioID)
                    }
                    toolButton(title: "Thêm nhạc", icon: "music.note.list") {
                        vm.pause()
                        activeSheet = .audioLibrary
                    }
                    toolButton(title: "Xóa", icon: "trash") {
                        vm.pause()
                        vm.deleteAudioClip(id: audioID)
                    }
                } else if let effID = vm.selectedEffectClipID {
                    // Thanh công cụ trực tiếp cho HIỆU ỨNG VFX
                    toolButton(title: "Quay lại", icon: "chevron.left") {
                        vm.clearAllSelections()
                    }
                    toolButton(title: "Chỉnh VFX", icon: "slider.horizontal.3", accent: true) {
                        vm.pause()
                        activeSheet = .effectEdit(effID)
                    }
                    toolButton(title: "Sao chép", icon: "plus.square.on.square") {
                        vm.pause()
                        vm.duplicateEffectClip(id: effID)
                    }
                    toolButton(title: "VFX Library", icon: "sparkles") {
                        vm.pause()
                        activeSheet = .effectsLibrary
                    }
                    toolButton(title: "Xóa", icon: "trash") {
                        vm.pause()
                        vm.deleteEffectClip(id: effID)
                    }
                } else if let txtID = vm.selectedTextClipID {
                    // Thanh công cụ trực tiếp cho VĂN BẢN
                    toolButton(title: "Quay lại", icon: "chevron.left") {
                        vm.clearAllSelections()
                    }
                    toolButton(title: "Sửa chữ", icon: "textformat", accent: true) {
                        vm.pause()
                        activeSheet = .textEdit(txtID)
                    }
                    toolButton(title: "Thêm chữ", icon: "plus.bubble") {
                        vm.pause()
                        let created = vm.addTextClip()
                        activeSheet = .textEdit(created.id)
                    }
                    toolButton(title: "Xóa", icon: "trash") {
                        vm.pause()
                        vm.deleteTextClip(id: txtID)
                    }
                } else if vm.selectedVideoClipID != nil {
                    // Thanh công cụ trực tiếp cho VIDEO / ẢNH (Phân chia, Tua ngược, Trích âm thanh, Sao chép hiển thị ngay ngoài!)
                    toolButton(title: "Quay lại", icon: "chevron.left") {
                        vm.clearAllSelections()
                    }
                    toolButton(title: "Phân chia", icon: "scissors", accent: true) {
                        vm.pause()
                        vm.splitSelectedVideoClipAtPlayhead()
                    }
                    toolButton(title: "Tua ngược", icon: "backward.frame.fill") {
                        vm.pause()
                        vm.toggleReverseSelectedVideoClip()
                    }
                    toolButton(title: "Trích âm", icon: "waveform.badge.plus") {
                        vm.extractAudioFromSelectedVideoClip()
                    }
                    toolButton(title: "Sao chép", icon: "plus.square.on.square") {
                        vm.pause()
                        vm.duplicateSelectedVideoClip()
                    }
                    toolButton(title: "Tốc độ", icon: "speedometer") {
                        vm.pause()
                        activeSheet = .speed
                    }
                    toolButton(title: "Bộ lọc", icon: "camera.filters") {
                        vm.pause()
                        activeSheet = .colorFilter
                    }
                    toolButton(title: "Crop", icon: "crop.rotate") {
                        vm.pause()
                        activeSheet = .crop
                    }
                    toolButton(title: "Âm lượng", icon: "speaker.wave.2.fill") {
                        vm.pause()
                        activeSheet = .volume
                    }
                    toolButton(title: "Xóa", icon: "trash") {
                        vm.pause()
                        vm.deleteSelectedVideoClip()
                    }
                    toolButton(title: "Sửa thêm", icon: "ellipsis.circle") {
                        vm.pause()
                        activeSheet = .clipEdit
                    }
                } else {
                    // Thanh công cụ CHÍNH (khi không chọn riêng track nào)
                    toolButton(title: "VFX Library", icon: "sparkles", accent: true) {
                        vm.pause()
                        activeSheet = .effectsLibrary
                    }
                    toolButton(title: "Âm thanh", icon: "music.note") {
                        vm.pause()
                        activeSheet = .audioLibrary
                    }
                    toolButton(title: "Văn bản", icon: "textformat") {
                        vm.pause()
                        let created = vm.addTextClip()
                        activeSheet = .textEdit(created.id)
                    }
                    toolButton(title: "Chuyển cảnh", icon: "square.2.layers.3d") {
                        vm.pause()
                        if vm.project.videoClips.count >= 2 {
                            let idx = min(
                                max(0, vm.project.videoClips.firstIndex(where: { $0.id == vm.selectedVideoClipID }) ?? 0),
                                vm.project.videoClips.count - 2
                            )
                            activeSheet = .transition(idx)
                        } else {
                            vm.showBanner("Cần ít nhất 2 đoạn để thêm Chuyển cảnh")
                        }
                    }
                    toolButton(title: "Sửa video", icon: "scissors") {
                        vm.pause()
                        activeSheet = .clipEdit
                    }
                    toolButton(title: "Xuất video", icon: "square.and.arrow.up.fill") {
                        vm.pause()
                        activeSheet = .exportVideo
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(Color(white: 0.05))
    }

    private func toolButton(title: String, icon: String, accent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundColor(.white)
            .frame(width: 68, height: 58)
            .background(accent ? Color(red: 0.96, green: 0.16, blue: 0.36) : Color(white: 0.14))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Fullscreen Preview

    private var fullscreenPreviewOverlay: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let img = vm.previewImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .ignoresSafeArea()
            }
            VStack {
                HStack {
                    Spacer()
                    Button {
                        isFullscreenPreview = false
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title)
                            .foregroundColor(.white.opacity(0.85))
                            .padding()
                    }
                }
                Spacer()
                HStack(spacing: 24) {
                    Button { vm.stepTime(by: -2.0) } label: {
                        Image(systemName: "gobackward.5").font(.title2).foregroundColor(.white)
                    }
                    Button { vm.togglePlayPause() } label: {
                        Image(systemName: vm.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 46))
                            .foregroundColor(.white)
                    }
                    Button { vm.stepTime(by: 2.0) } label: {
                        Image(systemName: "goforward.5").font(.title2).foregroundColor(.white)
                    }
                }
                .padding(.bottom, 28)
            }
        }
    }

    // MARK: - Sheet Router

    @ViewBuilder
    private func sheetContent(for sheet: EditorSheet) -> some View {
        switch sheet {
        case .addMedia:
            AlbumMediaMultiPickerSheet(
                title: "Thêm Ảnh & Video vào Timeline",
                initialAlbumFilter: vm.project.defaultAlbumName
            ) { items in
                vm.addMediaItems(items)
            }
            .environmentObject(dataManager)
        case .clipEdit:
            ClipEditToolSheet(vm: vm)
        case .speed:
            SpeedToolSheet(vm: vm)
        case .colorFilter:
            ColorFilterToolSheet(vm: vm)
        case .crop:
            ClipCropToolSheet(vm: vm)
        case .volume:
            ClipVolumeToolSheet(vm: vm)
        case .audioLibrary:
            AudioLibrarySheet(vm: vm)
                .environmentObject(dataManager)
        case .audioEdit(let id):
            AudioEditSheet(vm: vm, audioClipID: id)
        case .effectsLibrary:
            EffectsLibrarySheet(vm: vm)
        case .effectEdit(let id):
            EffectEditSheet(vm: vm, effectClipID: id)
        case .transition(let idx):
            TransitionLibrarySheet(vm: vm, clipIndex: idx)
        case .textEdit(let id):
            TextEditorSheet(vm: vm, textClipID: id)
        case .exportVideo:
            VideoExportSheet(vm: vm)
                .environmentObject(dataManager)
        }
    }
}
