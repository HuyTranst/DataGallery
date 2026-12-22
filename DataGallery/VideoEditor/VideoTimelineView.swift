import SwiftUI

/// Multi-track Timeline kiểu CapCut chuẩn:
/// - Vạch trắng Playhead CỐ ĐỊNH ở chính giữa màn hình; vuốt ngang Timeline để tua mượt từng 0.05s và chọn điểm cắt chính xác
/// - Track 1: Video / Ảnh hiển thị dải Filmstrip nhiều khung hình nối tiếp theo giây + tay cầm Trim 2 đầu + nút Chuyển cảnh `><` + nút `+`
/// - Track 2: Âm thanh (xanh tím, Waveform thật) — kéo trực tiếp để di chuyển vị trí, kéo 2 đầu để kéo dài / thu ngắn
/// - Track 3: Hiệu ứng (cam đào) — kéo trực tiếp để di chuyển vị trí, kéo 2 đầu để kéo dài / thu ngắn
/// - Track 4: Văn bản / Chữ (xanh ngọc) — kéo trực tiếp để di chuyển vị trí, kéo 2 đầu để kéo dài / thu ngắn
struct VideoTimelineView: View {
    @ObservedObject var vm: VideoEditorViewModel

    var onTapAddMedia: () -> Void
    var onTapTransitionAfterClipIndex: (Int) -> Void
    var onTapAudioClip: (AudioTimelineClip) -> Void
    var onTapEffectClip: (EffectTimelineClip) -> Void
    var onTapTextClip: (TextTimelineClip) -> Void

    @State private var scrubStartTime: Double? = nil
    @State private var baseZoomPPS: CGFloat? = nil

    private var totalSeconds: Double {
        max(6.0, vm.project.totalDuration + 2.0)
    }

    private var trackWidth: CGFloat {
        CGFloat(totalSeconds) * vm.pixelsPerSecond
    }

    var body: some View {
        VStack(spacing: 4) {
            // Thanh công cụ nhanh phía trên Timeline: Tắt âm gốc + Cắt nhanh (Split) + Zoom
            topQuickBar

            // Khu vực Timeline với vạch trắng cố định giữa màn hình (không dùng ScrollView để không bị nuốt gesture)
            GeometryReader { geo in
                let halfW = geo.size.width * 0.5
                let contentOffsetX = halfW - CGFloat(vm.currentTime) * vm.pixelsPerSecond

                ZStack(alignment: .topLeading) {
                    // Nền tối đón cử chỉ vuốt ngang để tua Timeline (scrub) mượt 60fps
                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .gesture(timelineScrubGesture)

                    // Nội dung 4 Track trượt ngang qua vạch trắng ở giữa
                    VStack(alignment: .leading, spacing: 6) {
                        timeRulerView
                        videoTrackRow
                        audioTrackRow
                        effectTrackRow
                        textTrackRow
                    }
                    .frame(width: max(trackWidth + 120, geo.size.width), alignment: .leading)
                    .offset(x: contentOffsetX)
                    .allowsHitTesting(true)
                    .gesture(timelineScrubGesture)

                    // Vạch trắng Playhead CỐ ĐỊNH ở chính giữa màn hình (giống CapCut)
                    VStack(spacing: 0) {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 7, height: 7)
                        Rectangle()
                            .fill(Color.white)
                            .frame(width: 2)
                    }
                    .shadow(color: .black.opacity(0.75), radius: 2)
                    .position(x: halfW, y: geo.size.height * 0.5)
                    .allowsHitTesting(false)
                }
                .clipped()
                .simultaneousGesture(
                    MagnificationGesture()
                        .onChanged { scale in
                            if baseZoomPPS == nil { baseZoomPPS = vm.pixelsPerSecond }
                            if let base = baseZoomPPS {
                                vm.pixelsPerSecond = min(150, max(24, base * scale))
                            }
                        }
                        .onEnded { _ in
                            baseZoomPPS = nil
                        }
                )
            }
        }
    }

    private var timelineScrubGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                if scrubStartTime == nil {
                    if vm.isPlaying { vm.pause() }
                    scrubStartTime = vm.currentTime
                }
                let startT = scrubStartTime ?? vm.currentTime
                let deltaSec = -Double(value.translation.width / max(1, vm.pixelsPerSecond))
                vm.seek(to: startT + deltaSec)
            }
            .onEnded { _ in
                scrubStartTime = nil
            }
    }

    // MARK: - Thanh phụ phía trên Timeline

    private var topQuickBar: some View {
        HStack(spacing: 8) {
            Button {
                vm.commitMutation { $0.muteAllOriginalAudio.toggle() }
                vm.showBanner(vm.project.muteAllOriginalAudio ? "Đã tắt âm thanh gốc của video" : "Đã bật lại âm thanh gốc")
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: vm.project.muteAllOriginalAudio ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    Text(vm.project.muteAllOriginalAudio ? "Âm gốc: Tắt" : "Tắt âm gốc")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundColor(vm.project.muteAllOriginalAudio ? .black : .white)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(vm.project.muteAllOriginalAudio ? Color.yellow : Color.white.opacity(0.14))
                .clipShape(Capsule())
            }

            // Nút Cắt nhanh tại vạch trắng (1 chạm sau khi kéo Timeline)
            Button {
                vm.pause()
                vm.splitSelectedVideoClipAtPlayhead()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "scissors")
                    Text("Cắt tại vạch")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.pink.opacity(0.85))
                .clipShape(Capsule())
            }

            Spacer()

            HStack(spacing: 6) {
                Button {
                    vm.pixelsPerSecond = max(24, vm.pixelsPerSecond - 12)
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.8))
                }
                Text("\(Int(vm.pixelsPerSecond))px/s")
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(.white.opacity(0.55))
                Button {
                    vm.pixelsPerSecond = min(150, vm.pixelsPerSecond + 12)
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.8))
                }
            }
        }
        .padding(.horizontal, 12)
    }

    // MARK: - Thước thời gian chia theo giây

    private var timeRulerView: some View {
        let stepSec = vm.pixelsPerSecond >= 50 ? 2 : 4
        let count = Int(ceil(totalSeconds / Double(stepSec)))

        return ZStack(alignment: .leading) {
            Color.clear.frame(width: trackWidth, height: 20)

            ForEach(0...count, id: \.self) { idx in
                let sec = idx * stepSec
                let x = CGFloat(sec) * vm.pixelsPerSecond
                VStack(alignment: .leading, spacing: 2) {
                    Text(vm.formatTime(Double(sec)))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(.white.opacity(0.6))
                    Rectangle()
                        .fill(Color.white.opacity(0.35))
                        .frame(width: 1, height: 4)
                }
                .offset(x: x)
            }
        }
        .frame(height: 20)
    }

    // MARK: - TRACK 1: Video / Ảnh (Filmstrip nhiều khung hình + Trim 2 đầu trực tiếp)

    private var videoTrackRow: some View {
        let placements = vm.project.computedVideoClipRanges()

        return ZStack(alignment: .leading) {
            Color.white.opacity(0.05)
                .frame(width: max(trackWidth, 260), height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 8))

            ForEach(placements, id: \.clip.id) { item in
                let x = CGFloat(item.start) * vm.pixelsPerSecond
                let w = max(44, CGFloat(item.clip.effectiveDuration) * vm.pixelsPerSecond)
                let isSelected = (vm.selectedVideoClipID == item.clip.id)

                TimelineVideoClipCell(
                    vm: vm,
                    clip: item.clip,
                    width: w,
                    pps: vm.pixelsPerSecond,
                    isSelected: isSelected,
                    onSelect: {
                        vm.selectedVideoClipID = item.clip.id
                        vm.selectedAudioClipID = nil
                        vm.selectedEffectClipID = nil
                        vm.selectedTextClipID = nil
                    }
                )
                .offset(x: x)
            }

            // Các nút Chuyển cảnh (icon 2 tam giác trắng giống mẫu CapCut) nằm giữa 2 đoạn clip
            ForEach(0..<max(0, placements.count - 1), id: \.self) { idx in
                let p = placements[idx]
                let hasTransition = (p.clip.transitionAfter != nil)
                let joinX = CGFloat(p.end) * vm.pixelsPerSecond - 13

                Button {
                    onTapTransitionAfterClipIndex(idx)
                } label: {
                    Image(systemName: "arrowtriangle.right.and.line.vertical.and.arrowtriangle.left.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(hasTransition ? .white : .black)
                        .frame(width: 26, height: 26)
                        .background(hasTransition ? Color.pink : Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .shadow(color: .black.opacity(0.45), radius: 3)
                }
                .offset(x: max(0, joinX))
            }

            // Nút `+` trắng ở cuối Track 1
            let endX = CGFloat(placements.last?.end ?? 0) * vm.pixelsPerSecond + 10
            Button {
                onTapAddMedia()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(.black)
                    .frame(width: 34, height: 34)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .offset(x: endX)
        }
        .frame(height: 56)
    }

    // MARK: - TRACK 2: Âm thanh (kéo di chuyển + kéo dài/thu ngắn trực tiếp + Waveform)

    private var audioTrackRow: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.white.opacity(0.04))
                .frame(width: max(trackWidth, 260), height: 40)

            if vm.project.audioClips.isEmpty {
                Text("♪ Track Âm thanh (nhấn nút Âm thanh bên dưới để thêm nhạc)")
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.4))
                    .padding(.leading, 10)
            } else {
                ForEach(vm.project.audioClips) { audio in
                    let x = CGFloat(audio.startTime) * vm.pixelsPerSecond
                    let w = max(64, CGFloat(audio.effectiveDuration) * vm.pixelsPerSecond)
                    let isSelected = (vm.selectedAudioClipID == audio.id)

                    TimelineAudioClipCell(
                        vm: vm,
                        clip: audio,
                        width: w,
                        pps: vm.pixelsPerSecond,
                        isSelected: isSelected,
                        onSelect: {
                            vm.selectedAudioClipID = audio.id
                            vm.selectedVideoClipID = nil
                            vm.selectedEffectClipID = nil
                            vm.selectedTextClipID = nil
                        },
                        onOpenEdit: {
                            onTapAudioClip(audio)
                        }
                    )
                    .offset(x: x)
                }
            }
        }
        .frame(height: 40)
    }

    // MARK: - TRACK 3: Hiệu ứng (kéo di chuyển + kéo dài/thu ngắn trực tiếp)

    private var effectTrackRow: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.white.opacity(0.04))
                .frame(width: max(trackWidth, 260), height: 36)

            if vm.project.effectClips.isEmpty {
                Text("✦ Track Hiệu ứng (Tuyết, Mưa, Cánh hoa, Bokeh...)")
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.4))
                    .padding(.leading, 10)
            } else {
                ForEach(vm.project.effectClips) { eff in
                    let x = CGFloat(eff.startTime) * vm.pixelsPerSecond
                    let w = max(60, CGFloat(eff.duration) * vm.pixelsPerSecond)
                    let isSelected = (vm.selectedEffectClipID == eff.id)

                    DraggableRangeBarCell(
                        vm: vm,
                        startTime: eff.startTime,
                        duration: eff.duration,
                        width: w,
                        height: 34,
                        pps: vm.pixelsPerSecond,
                        isSelected: isSelected,
                        backgroundColor: Color(red: 0.96, green: 0.77, blue: 0.60),
                        iconName: eff.effectType.iconName,
                        title: eff.effectType.displayName,
                        onSelect: {
                            vm.selectedEffectClipID = eff.id
                            vm.selectedVideoClipID = nil
                            vm.selectedAudioClipID = nil
                            vm.selectedTextClipID = nil
                        },
                        onOpenEdit: {
                            onTapEffectClip(eff)
                        },
                        onLiveChange: { newStart, newDur in
                            vm.applyLiveMutation({ proj in
                                if let idx = proj.effectClips.firstIndex(where: { $0.id == eff.id }) {
                                    proj.effectClips[idx].startTime = newStart
                                    proj.effectClips[idx].duration = newDur
                                }
                            }, refreshPreview: true)
                        }
                    )
                    .offset(x: x)
                }
            }
        }
        .frame(height: 36)
    }

    // MARK: - TRACK 4: Văn bản / Chữ (kéo di chuyển + kéo dài/thu ngắn trực tiếp)

    private var textTrackRow: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.white.opacity(0.04))
                .frame(width: max(trackWidth, 260), height: 32)

            if vm.project.textClips.isEmpty {
                Text("Aa Track Văn bản (nhấn nút Văn bản để thêm chữ)")
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.4))
                    .padding(.leading, 10)
            } else {
                ForEach(vm.project.textClips) { txt in
                    let x = CGFloat(txt.startTime) * vm.pixelsPerSecond
                    let w = max(60, CGFloat(txt.duration) * vm.pixelsPerSecond)
                    let isSelected = (vm.selectedTextClipID == txt.id)

                    DraggableRangeBarCell(
                        vm: vm,
                        startTime: txt.startTime,
                        duration: txt.duration,
                        width: w,
                        height: 30,
                        pps: vm.pixelsPerSecond,
                        isSelected: isSelected,
                        backgroundColor: Color(red: 0.35, green: 0.85, blue: 0.78),
                        iconName: "textformat",
                        title: txt.text,
                        onSelect: {
                            vm.selectedTextClipID = txt.id
                            vm.selectedVideoClipID = nil
                            vm.selectedAudioClipID = nil
                            vm.selectedEffectClipID = nil
                        },
                        onOpenEdit: {
                            onTapTextClip(txt)
                        },
                        onLiveChange: { newStart, newDur in
                            vm.applyLiveMutation({ proj in
                                if let idx = proj.textClips.firstIndex(where: { $0.id == txt.id }) {
                                    proj.textClips[idx].startTime = newStart
                                    proj.textClips[idx].duration = newDur
                                }
                            }, refreshPreview: true)
                        }
                    )
                    .offset(x: x)
                }
            }
        }
        .frame(height: 32)
    }
}

// MARK: - Cell Video/Ảnh với dải Filmstrip nhiều khung hình + Tay cầm Trim trái/phải trực tiếp

private struct TimelineVideoClipCell: View {
    @ObservedObject var vm: VideoEditorViewModel
    let clip: VideoTimelineClip
    let width: CGFloat
    let pps: CGFloat
    let isSelected: Bool
    let onSelect: () -> Void

    @State private var filmstrip: [UIImage] = []
    @State private var dragSnapshot: VideoProject? = nil
    @State private var initTrimStart: Double = 0
    @State private var initTrimEnd: Double = 0

    private let tileWidth: CGFloat = 46

    private var tileCount: Int {
        max(1, Int(ceil(width / tileWidth)))
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            // Dải Filmstrip nối tiếp các ô khung hình theo thời gian (không bị kéo dãn 1 ảnh)
            if !filmstrip.isEmpty {
                HStack(spacing: 0) {
                    ForEach(0..<tileCount, id: \.self) { idx in
                        let imgIndex = min(filmstrip.count - 1, Int(Double(idx) / Double(max(1, tileCount)) * Double(filmstrip.count)))
                        Image(uiImage: filmstrip[imgIndex])
                            .resizable()
                            .scaledToFill()
                            .frame(width: tileWidth, height: 54)
                            .clipped()
                    }
                }
                .frame(width: width, height: 54, alignment: .leading)
                .clipped()
            } else {
                Color.gray.opacity(0.32)
                    .frame(width: width, height: 54)
            }

            // Nhãn thông số ngắn (tốc độ / đảo ngược / thời lượng)
            HStack(spacing: 4) {
                if clip.isReversed {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 8))
                }
                if abs(clip.speed - 1.0) > 0.02 {
                    Text(String(format: "%.2gx", clip.speed))
                        .font(.system(size: 9, weight: .bold))
                }
                Text(String(format: "%.1fs", clip.effectiveDuration))
                    .font(.system(size: 9, weight: .semibold))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Color.black.opacity(0.62))
            .clipShape(Capsule())
            .padding(.leading, isSelected ? 20 : 5)
            .padding(.bottom, 4)

            // 2 Tay cầm Trim trái / phải khi đang chọn đoạn Video/Ảnh
            if isSelected {
                HStack {
                    trimHandleView(isLeft: true)
                        .highPriorityGesture(leftTrimGesture)
                    Spacer()
                    trimHandleView(isLeft: false)
                        .highPriorityGesture(rightTrimGesture)
                }
                .frame(width: width, height: 54)
            }
        }
        .frame(width: width, height: 54)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isSelected ? Color.white : Color.white.opacity(0.22), lineWidth: isSelected ? 2.5 : 1)
        )
        .onTapGesture {
            onSelect()
        }
        .task(id: "\(clip.relativePath)_\(tileCount)_\(Int(clip.trimStart * 2))_\(Int(clip.trimEnd * 2))") {
            let url = VideoProjectStore.resolveURL(for: clip.relativePath)
            filmstrip = await VideoFilmstripGenerator.shared.frames(
                for: url,
                isVideo: clip.mediaKind == .video,
                trimStart: clip.trimStart,
                trimEnd: clip.trimEnd,
                count: tileCount
            )
        }
    }

    private func trimHandleView(isLeft: Bool) -> some View {
        ZStack {
            Rectangle()
                .fill(Color.white)
                .frame(width: 16, height: 54)
            Capsule()
                .fill(Color.black.opacity(0.7))
                .frame(width: 3, height: 22)
        }
        .contentShape(Rectangle().inset(by: -6))
    }

    private var leftTrimGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { val in
                if dragSnapshot == nil {
                    dragSnapshot = vm.project
                    initTrimStart = clip.trimStart
                    initTrimEnd = clip.trimEnd
                }
                let deltaTimelineSec = Double(val.translation.width / max(1, pps))
                vm.applyLiveMutation({ proj in
                    if let idx = proj.videoClips.firstIndex(where: { $0.id == clip.id }) {
                        if proj.videoClips[idx].mediaKind == .image {
                            let newDur = max(0.5, min(20.0, initTrimEnd - deltaTimelineSec))
                            proj.videoClips[idx].trimStart = 0
                            proj.videoClips[idx].trimEnd = newDur
                        } else {
                            let deltaSrc = deltaTimelineSec * max(0.25, proj.videoClips[idx].speed)
                            let newStart = max(0.0, min(initTrimEnd - 0.25, initTrimStart + deltaSrc))
                            proj.videoClips[idx].trimStart = newStart
                        }
                    }
                }, refreshPreview: true)
            }
            .onEnded { _ in
                if let snap = dragSnapshot {
                    vm.finishLiveMutation(previousSnapshot: snap)
                }
                dragSnapshot = nil
            }
    }

    private var rightTrimGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { val in
                if dragSnapshot == nil {
                    dragSnapshot = vm.project
                    initTrimStart = clip.trimStart
                    initTrimEnd = clip.trimEnd
                }
                let deltaTimelineSec = Double(val.translation.width / max(1, pps))
                vm.applyLiveMutation({ proj in
                    if let idx = proj.videoClips.firstIndex(where: { $0.id == clip.id }) {
                        if proj.videoClips[idx].mediaKind == .image {
                            let newDur = max(0.5, min(25.0, initTrimEnd + deltaTimelineSec))
                            proj.videoClips[idx].trimStart = 0
                            proj.videoClips[idx].trimEnd = newDur
                        } else {
                            let deltaSrc = deltaTimelineSec * max(0.25, proj.videoClips[idx].speed)
                            let newEnd = max(initTrimStart + 0.25, min(proj.videoClips[idx].sourceDuration, initTrimEnd + deltaSrc))
                            proj.videoClips[idx].trimEnd = newEnd
                        }
                    }
                }, refreshPreview: true)
            }
            .onEnded { _ in
                if let snap = dragSnapshot {
                    vm.finishLiveMutation(previousSnapshot: snap)
                }
                dragSnapshot = nil
            }
    }
}

// MARK: - Cell Âm thanh (kéo thân để di chuyển + kéo 2 đầu để kéo dài/thu ngắn + Waveform thật)

private struct TimelineAudioClipCell: View {
    @ObservedObject var vm: VideoEditorViewModel
    let clip: AudioTimelineClip
    let width: CGFloat
    let pps: CGFloat
    let isSelected: Bool
    let onSelect: () -> Void
    let onOpenEdit: () -> Void

    @State private var waveform: [Float] = []
    @State private var dragSnapshot: VideoProject? = nil
    @State private var initStartTime: Double = 0
    @State private var initTrimStart: Double = 0
    @State private var initTrimEnd: Double = 0
    @State private var initLoopDur: Double = 0

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(red: 0.57, green: 0.65, blue: 0.98))

            // Waveform thật
            if !waveform.isEmpty {
                HStack(alignment: .center, spacing: 2) {
                    ForEach(Array(waveform.enumerated()), id: \.offset) { _, amp in
                        Capsule()
                            .fill(Color(red: 0.25, green: 0.34, blue: 0.78).opacity(0.55))
                            .frame(width: 2, height: max(4, CGFloat(amp) * 26))
                    }
                }
                .padding(.horizontal, 6)
                .frame(width: width, height: 36, alignment: .leading)
                .clipped()
            }

            HStack(spacing: 5) {
                Image(systemName: "music.note")
                    .font(.caption2.weight(.bold))
                Text(clip.displayName)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if isSelected && width > 90 {
                    Button {
                        onOpenEdit()
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(.white)
                            .padding(4)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Circle())
                    }
                    .padding(.trailing, 14)
                }
            }
            .foregroundColor(.black.opacity(0.88))
            .padding(.leading, isSelected ? 20 : 8)
            .padding(.trailing, 6)

            // Tay cầm kéo dài / thu ngắn 2 đầu khi đang chọn
            if isSelected {
                HStack {
                    edgeHandle(height: 36)
                        .highPriorityGesture(leftResizeGesture)
                    Spacer()
                    edgeHandle(height: 36)
                        .highPriorityGesture(rightResizeGesture)
                }
                .frame(width: width, height: 36)
            }
        }
        .frame(width: width, height: 36)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isSelected ? Color.white : Color.clear, lineWidth: 2)
        )
        .onTapGesture {
            if isSelected {
                onOpenEdit()
            } else {
                onSelect()
            }
        }
        .highPriorityGesture(moveBodyGesture, including: isSelected ? .all : .none)
        .task(id: clip.relativePath) {
            let url = VideoProjectStore.resolveURL(for: clip.relativePath)
            let barCount = max(20, Int(width / 5))
            waveform = await WaveformGenerator.shared.waveform(for: url, sampleCount: min(140, barCount))
        }
    }

    private func edgeHandle(height: CGFloat) -> some View {
        ZStack {
            Rectangle().fill(Color.white).frame(width: 15, height: height)
            Capsule().fill(Color.black.opacity(0.7)).frame(width: 3, height: 16)
        }
        .contentShape(Rectangle().inset(by: -6))
    }

    private var moveBodyGesture: some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { val in
                if dragSnapshot == nil {
                    dragSnapshot = vm.project
                    initStartTime = clip.startTime
                }
                let deltaSec = Double(val.translation.width / max(1, pps))
                let newStart = max(0, initStartTime + deltaSec)
                vm.applyLiveMutation({ proj in
                    if let idx = proj.audioClips.firstIndex(where: { $0.id == clip.id }) {
                        proj.audioClips[idx].startTime = newStart
                    }
                }, refreshPreview: false)
            }
            .onEnded { _ in
                if let snap = dragSnapshot { vm.finishLiveMutation(previousSnapshot: snap) }
                dragSnapshot = nil
            }
    }

    private var leftResizeGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { val in
                if dragSnapshot == nil {
                    dragSnapshot = vm.project
                    initStartTime = clip.startTime
                    initTrimStart = clip.trimStart
                    initTrimEnd = clip.trimEnd
                }
                let deltaSec = Double(val.translation.width / max(1, pps))
                vm.applyLiveMutation({ proj in
                    if let idx = proj.audioClips.firstIndex(where: { $0.id == clip.id }) {
                        let clampedDelta = max(-initStartTime, min(initTrimEnd - initTrimStart - 0.3, deltaSec))
                        let newTrimStart = max(0, min(initTrimEnd - 0.3, initTrimStart + clampedDelta))
                        let appliedDelta = newTrimStart - initTrimStart
                        proj.audioClips[idx].trimStart = newTrimStart
                        proj.audioClips[idx].startTime = max(0, initStartTime + appliedDelta)
                    }
                }, refreshPreview: false)
            }
            .onEnded { _ in
                if let snap = dragSnapshot { vm.finishLiveMutation(previousSnapshot: snap) }
                dragSnapshot = nil
            }
    }

    private var rightResizeGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { val in
                if dragSnapshot == nil {
                    dragSnapshot = vm.project
                    initTrimStart = clip.trimStart
                    initTrimEnd = clip.trimEnd
                    initLoopDur = clip.effectiveDuration
                }
                let deltaSec = Double(val.translation.width / max(1, pps))
                vm.applyLiveMutation({ proj in
                    if let idx = proj.audioClips.firstIndex(where: { $0.id == clip.id }) {
                        if proj.audioClips[idx].isLooping {
                            proj.audioClips[idx].loopTotalDuration = max(0.5, initLoopDur + deltaSec)
                        } else {
                            let newEnd = max(initTrimStart + 0.3, min(proj.audioClips[idx].sourceDuration, initTrimEnd + deltaSec))
                            proj.audioClips[idx].trimEnd = newEnd
                        }
                    }
                }, refreshPreview: false)
            }
            .onEnded { _ in
                if let snap = dragSnapshot { vm.finishLiveMutation(previousSnapshot: snap) }
                dragSnapshot = nil
            }
    }
}

// MARK: - Cell chung cho Track 3 (Hiệu ứng) & Track 4 (Văn bản): kéo di chuyển + kéo dài/thu ngắn 2 đầu trực tiếp

private struct DraggableRangeBarCell: View {
    @ObservedObject var vm: VideoEditorViewModel
    let startTime: Double
    let duration: Double
    let width: CGFloat
    let height: CGFloat
    let pps: CGFloat
    let isSelected: Bool
    let backgroundColor: Color
    let iconName: String
    let title: String
    let onSelect: () -> Void
    let onOpenEdit: () -> Void
    let onLiveChange: (Double, Double) -> Void

    @State private var dragSnapshot: VideoProject? = nil
    @State private var initStart: Double = 0
    @State private var initDur: Double = 0

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 8)
                .fill(backgroundColor)

            HStack(spacing: 5) {
                Image(systemName: iconName)
                    .font(.caption2.weight(.bold))
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if isSelected && width > 86 {
                    Button {
                        onOpenEdit()
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(.white)
                            .padding(4)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Circle())
                    }
                    .padding(.trailing, 14)
                }
            }
            .foregroundColor(.black.opacity(0.88))
            .padding(.leading, isSelected ? 20 : 8)
            .padding(.trailing, 6)

            // 2 Tay cầm kéo dài / thu ngắn khi đang chọn
            if isSelected {
                HStack {
                    edgeHandle
                        .highPriorityGesture(leftResizeGesture)
                    Spacer()
                    edgeHandle
                        .highPriorityGesture(rightResizeGesture)
                }
                .frame(width: width, height: height)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isSelected ? Color.white : Color.clear, lineWidth: 2)
        )
        .onTapGesture {
            if isSelected {
                onOpenEdit()
            } else {
                onSelect()
            }
        }
        .highPriorityGesture(moveBodyGesture, including: isSelected ? .all : .none)
    }

    private var edgeHandle: some View {
        ZStack {
            Rectangle().fill(Color.white).frame(width: 15, height: height)
            Capsule().fill(Color.black.opacity(0.7)).frame(width: 3, height: height * 0.45)
        }
        .contentShape(Rectangle().inset(by: -6))
    }

    private var moveBodyGesture: some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { val in
                if dragSnapshot == nil {
                    dragSnapshot = vm.project
                    initStart = startTime
                    initDur = duration
                }
                let deltaSec = Double(val.translation.width / max(1, pps))
                let newStart = max(0, initStart + deltaSec)
                onLiveChange(newStart, initDur)
            }
            .onEnded { _ in
                if let snap = dragSnapshot { vm.finishLiveMutation(previousSnapshot: snap) }
                dragSnapshot = nil
            }
    }

    private var leftResizeGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { val in
                if dragSnapshot == nil {
                    dragSnapshot = vm.project
                    initStart = startTime
                    initDur = duration
                }
                let deltaSec = Double(val.translation.width / max(1, pps))
                let endFixed = initStart + initDur
                let newStart = max(0, min(endFixed - 0.3, initStart + deltaSec))
                let newDur = max(0.3, endFixed - newStart)
                onLiveChange(newStart, newDur)
            }
            .onEnded { _ in
                if let snap = dragSnapshot { vm.finishLiveMutation(previousSnapshot: snap) }
                dragSnapshot = nil
            }
    }

    private var rightResizeGesture: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { val in
                if dragSnapshot == nil {
                    dragSnapshot = vm.project
                    initStart = startTime
                    initDur = duration
                }
                let deltaSec = Double(val.translation.width / max(1, pps))
                let newDur = max(0.3, initDur + deltaSec)
                onLiveChange(initStart, newDur)
            }
            .onEnded { _ in
                if let snap = dragSnapshot { vm.finishLiveMutation(previousSnapshot: snap) }
                dragSnapshot = nil
            }
    }
}
