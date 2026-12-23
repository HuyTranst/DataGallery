import SwiftUI
import UIKit

/// Multi-track Timeline kiểu CapCut hoàn chỉnh:
/// - Dùng `.named("TIMELINE_SPACE")` cho mọi DragGesture để không bao giờ bị giật/đứng im khi view tự đổi `.offset(x:)`
/// - Vạch trắng Playhead cố định chính giữa màn hình; vuốt trên Thước thời gian hoặc nền trống (hoặc vuốt ngang trên Video) để tua mượt 60fps
/// - Nhấn giữ 0.25s + kéo trên bất kỳ đoạn Video/Ảnh nào để nắm thả đổi thứ tự (VD: kéo Video 2 lên trước Video 1)
/// - Chạm hoặc nắm kéo trực tiếp trên thanh Âm thanh, Hiệu ứng, Text để chọn, di chuyển qua lại, kéo dài/thu ngắn 2 đầu mượt mà
/// - Đồng bộ chỉnh sửa Âm thanh, Hiệu ứng, Text cùng lúc với Video ngay trên 1 màn hình
struct VideoTimelineView: View {
    @ObservedObject var vm: VideoEditorViewModel

    var onTapAddMedia: () -> Void
    var onTapTransitionAfterClipIndex: (Int) -> Void
    var onTapAudioClip: (AudioTimelineClip) -> Void
    var onTapEffectClip: (EffectTimelineClip) -> Void
    var onTapTextClip: (TextTimelineClip) -> Void

    @State private var scrubStartTime: Double? = nil
    @State private var baseZoomPPS: CGFloat? = nil

    // Trạng thái nắm thả đổi thứ tự Video/Ảnh trên Track 1
    @State private var draggingVideoID: UUID? = nil
    @State private var draggingVideoDeltaX: CGFloat = 0
    @State private var draggingVideoSnapshot: VideoProject? = nil

    private let coordSpaceName = "TIMELINE_SPACE"

    private var totalSeconds: Double {
        max(6.0, vm.project.totalDuration + 3.0)
    }

    private var trackWidth: CGFloat {
        CGFloat(totalSeconds) * vm.pixelsPerSecond
    }

    var body: some View {
        VStack(spacing: 4) {
            // Thanh công cụ nhanh phía trên Timeline (Tắt âm gốc, Cắt tại vạch, Chỉnh mục đang chọn, Zoom)
            topQuickBar

            // Khu vực Timeline với vạch trắng cố định ở giữa màn hình
            GeometryReader { geo in
                let halfW = geo.size.width * 0.5
                let contentOffsetX: CGFloat = (draggingVideoID != nil)
                    ? 16
                    : (halfW - CGFloat(vm.currentTime) * vm.pixelsPerSecond)

                ZStack(alignment: .topLeading) {
                    // Lớp nền riêng để vuốt tua Timeline (KHÔNG gắn gesture đè lên các thanh item con)
                    Color.black.opacity(0.001)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .contentShape(Rectangle())
                        .gesture(timelineScrubGesture)

                    // 5 hàng nội dung trượt ngang qua vạch trắng ở giữa
                    VStack(alignment: .leading, spacing: 6) {
                        // Thước thời gian (cao 26pt, vuốt tua trực tiếp cực nhạy)
                        timeRulerView
                            .contentShape(Rectangle())
                            .gesture(timelineScrubGesture)

                        // Track 1: Video / Ảnh (Filmstrip + Trim 2 đầu + Nhấn giữ để nắm thả đổi thứ tự)
                        videoTrackRow

                        // Track 2: Âm thanh (chạm chọn / kéo thân di chuyển / kéo 2 đầu co giãn)
                        audioTrackRow

                        // Track 3: Hiệu ứng (chạm chọn / kéo thân di chuyển / kéo 2 đầu co giãn)
                        effectTrackRow

                        // Track 4: Văn bản / Chữ (chạm chọn / kéo thân di chuyển / kéo 2 đầu co giãn)
                        textTrackRow
                    }
                    .frame(width: max(trackWidth + 140, geo.size.width), alignment: .leading)
                    .offset(x: contentOffsetX)

                    // Vạch trắng Playhead CỐ ĐỊNH chính giữa màn hình
                    VStack(spacing: 0) {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 8, height: 8)
                        Rectangle()
                            .fill(Color.white)
                            .frame(width: 2)
                    }
                    .shadow(color: .black.opacity(0.8), radius: 2)
                    .position(x: halfW, y: geo.size.height * 0.5)
                    .allowsHitTesting(false)
                }
                .coordinateSpace(name: coordSpaceName)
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
        DragGesture(minimumDistance: 2, coordinateSpace: .named(coordSpaceName))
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

    // MARK: - Thanh công cụ nhanh phía trên Timeline

    private var topQuickBar: some View {
        HStack(spacing: 6) {
            // Tắt âm gốc
            Button {
                vm.commitMutation { $0.muteAllOriginalAudio.toggle() }
                vm.showBanner(vm.project.muteAllOriginalAudio ? "Đã tắt âm thanh gốc của video" : "Đã bật lại âm thanh gốc")
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: vm.project.muteAllOriginalAudio ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    Text(vm.project.muteAllOriginalAudio ? "Âm gốc: Tắt" : "Tắt âm gốc")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundColor(vm.project.muteAllOriginalAudio ? .black : .white)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(vm.project.muteAllOriginalAudio ? Color.yellow : Color.white.opacity(0.14))
                .clipShape(Capsule())
            }

            // Nút Cắt nhanh tại vạch trắng (cắt Video hoặc Âm thanh tùy mục đang chọn)
            Button {
                vm.pause()
                if let audioID = vm.selectedAudioClipID {
                    vm.splitAudioClipAtPlayhead(id: audioID)
                } else {
                    vm.splitSelectedVideoClipAtPlayhead()
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "scissors")
                    Text(vm.selectedAudioClipID != nil ? "Cắt nhạc" : "Cắt video")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.pink.opacity(0.9))
                .clipShape(Capsule())
            }

            // Nút mở chỉnh chi tiết nhanh cho mục Âm thanh / Hiệu ứng / Chữ đang chọn
            if let audio = vm.selectedAudioClip, vm.selectedAudioClipID != nil {
                Button {
                    vm.pause()
                    onTapAudioClip(audio)
                } label: {
                    Text("Sửa nhạc")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(red: 0.57, green: 0.65, blue: 0.98))
                        .clipShape(Capsule())
                }
            } else if let eff = vm.selectedEffectClip, vm.selectedEffectClipID != nil {
                Button {
                    vm.pause()
                    onTapEffectClip(eff)
                } label: {
                    Text("Sửa hiệu ứng")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(red: 0.96, green: 0.77, blue: 0.60))
                        .clipShape(Capsule())
                }
            } else if let txt = vm.selectedTextClip, vm.selectedTextClipID != nil {
                Button {
                    vm.pause()
                    onTapTextClip(txt)
                } label: {
                    Text("Sửa chữ")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(red: 0.35, green: 0.85, blue: 0.78))
                        .clipShape(Capsule())
                }
            }

            Spacer()

            // Zoom Timeline
            HStack(spacing: 5) {
                Button {
                    vm.pixelsPerSecond = max(24, vm.pixelsPerSecond - 12)
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.8))
                }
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
        .frame(height: 28)
    }

    // MARK: - Thước thời gian chia theo giây

    private var timeRulerView: some View {
        let stepSec = vm.pixelsPerSecond >= 50 ? 2 : 4
        let count = Int(ceil(totalSeconds / Double(stepSec)))

        return ZStack(alignment: .leading) {
            Color.white.opacity(0.03)
                .frame(width: max(trackWidth + 80, 320), height: 26)

            ForEach(0...count, id: \.self) { idx in
                let sec = idx * stepSec
                let x = CGFloat(sec) * vm.pixelsPerSecond
                VStack(alignment: .leading, spacing: 2) {
                    Text(vm.formatTime(Double(sec)))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(.white.opacity(0.65))
                    Rectangle()
                        .fill(Color.white.opacity(0.4))
                        .frame(width: 1, height: 6)
                }
                .offset(x: x)
            }
        }
        .frame(height: 26)
    }

    // MARK: - TRACK 1: Video / Ảnh (Filmstrip + Trim 2 đầu + Nhấn giữ kéo đổi thứ tự Video 2 trước Video 1)

    private var videoTrackRow: some View {
        let placements = vm.project.computedVideoClipRanges()

        return ZStack(alignment: .leading) {
            // Nền trống của Track 1 cho phép vuốt tua
            Color.white.opacity(0.05)
                .frame(width: max(trackWidth + 80, 320), height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .gesture(timelineScrubGesture)

            let isCompactReorder = (draggingVideoID != nil)
            let compactW: CGFloat = 62
            let compactStride: CGFloat = 68

            ForEach(Array(placements.enumerated()), id: \.element.clip.id) { idx, item in
                let isBeingDragged = (draggingVideoID == item.clip.id)
                let baseX: CGFloat = isCompactReorder
                    ? CGFloat(idx) * compactStride
                    : CGFloat(item.start) * vm.pixelsPerSecond
                let w: CGFloat = isCompactReorder
                    ? compactW
                    : max(46, CGFloat(item.clip.effectiveDuration) * vm.pixelsPerSecond)
                let isSelected = (vm.selectedVideoClipID == item.clip.id)

                TimelineVideoClipCell(
                    vm: vm,
                    clip: item.clip,
                    width: w,
                    pps: vm.pixelsPerSecond,
                    coordSpaceName: coordSpaceName,
                    isSelected: isSelected,
                    isDraggingReorder: isBeingDragged,
                    onSelect: {
                        vm.selectedVideoClipID = item.clip.id
                        vm.selectedAudioClipID = nil
                        vm.selectedEffectClipID = nil
                        vm.selectedTextClipID = nil
                    },
                    onScrubDragChanged: { deltaW in
                        if scrubStartTime == nil {
                            if vm.isPlaying { vm.pause() }
                            scrubStartTime = vm.currentTime
                        }
                        let startT = scrubStartTime ?? vm.currentTime
                        vm.seek(to: startT - Double(deltaW / max(1, vm.pixelsPerSecond)))
                    },
                    onScrubDragEnded: {
                        scrubStartTime = nil
                    },
                    onReorderStarted: {
                        if vm.isPlaying { vm.pause() }
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        draggingVideoSnapshot = vm.project
                        withAnimation(.easeInOut(duration: 0.18)) {
                            draggingVideoID = item.clip.id
                            draggingVideoDeltaX = 0
                        }
                        vm.selectedVideoClipID = item.clip.id
                        vm.showBanner("Đã thu gọn các đoạn — kéo trái/phải để đổi thứ tự")
                    },
                    onReorderChanged: { deltaX in
                        draggingVideoDeltaX = deltaX
                        let draggedCenterX = baseX + compactW * 0.5 + deltaX
                        // Hoán đổi mượt dựa trên vị trí thu gọn đồng đều (dù video gốc dài bao nhiêu cũng thả cực dễ!)
                        if let curIdx = vm.project.videoClips.firstIndex(where: { $0.id == item.clip.id }) {
                            if curIdx > 0 {
                                let prevMidX = CGFloat(curIdx - 1) * compactStride + compactW * 0.5
                                if draggedCenterX < prevMidX {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        vm.project.videoClips.swapAt(curIdx, curIdx - 1)
                                    }
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    draggingVideoDeltaX = 0
                                }
                            }
                            if curIdx < placements.count - 1 {
                                let nextMidX = CGFloat(curIdx + 1) * compactStride + compactW * 0.5
                                if draggedCenterX > nextMidX {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        vm.project.videoClips.swapAt(curIdx, curIdx + 1)
                                    }
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    draggingVideoDeltaX = 0
                                }
                            }
                        }
                    },
                    onReorderEnded: {
                        if let snap = draggingVideoSnapshot {
                            vm.finishLiveMutation(previousSnapshot: snap)
                        }
                        withAnimation(.easeInOut(duration: 0.2)) {
                            draggingVideoID = nil
                            draggingVideoDeltaX = 0
                        }
                        draggingVideoSnapshot = nil
                    }
                )
                .offset(x: baseX + (isBeingDragged ? draggingVideoDeltaX : 0))
                .zIndex(isBeingDragged ? 20 : (isSelected ? 5 : 1))
            }

            // Các nút Chuyển cảnh `><` nằm CHÍNH GIỮA khoảng nối giữa 2 đoạn clip (tính đúng trung điểm vùng giao nhau)
            if draggingVideoID == nil {
                ForEach(0..<max(0, placements.count - 1), id: \.self) { idx in
                    let p = placements[idx]
                    let nextP = placements[idx + 1]
                    let hasTransition = (p.clip.transitionAfter != nil)
                    let joinMidSec = (p.end + nextP.start) * 0.5
                    let joinX = CGFloat(joinMidSec) * vm.pixelsPerSecond - 13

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
                    .zIndex(12)
                }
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
            .zIndex(12)
        }
        .frame(height: 54)
    }

    // MARK: - TRACK 2: Âm thanh (chạm chọn ngay + nắm kéo di chuyển trực tiếp + kéo 2 đầu co giãn)

    private var audioTrackRow: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.white.opacity(0.04))
                .frame(width: max(trackWidth + 80, 320), height: 38)
                .gesture(timelineScrubGesture)

            if vm.project.audioClips.isEmpty {
                Text("♪ Track Âm thanh (nhấn nút Âm thanh bên dưới để thêm nhạc)")
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.4))
                    .padding(.leading, 10)
                    .allowsHitTesting(false)
            } else {
                ForEach(vm.project.audioClips) { audio in
                    let x = CGFloat(audio.startTime) * vm.pixelsPerSecond
                    let w = max(68, CGFloat(audio.effectiveDuration) * vm.pixelsPerSecond)
                    let isSelected = (vm.selectedAudioClipID == audio.id)

                    TimelineAudioClipCell(
                        vm: vm,
                        clip: audio,
                        width: w,
                        pps: vm.pixelsPerSecond,
                        coordSpaceName: coordSpaceName,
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
                    .zIndex(isSelected ? 10 : 2)
                }
            }
        }
        .frame(height: 38)
    }

    // MARK: - TRACK 3: Hiệu ứng (chạm chọn ngay + nắm kéo di chuyển trực tiếp + kéo 2 đầu co giãn)

    private var effectTrackRow: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.white.opacity(0.04))
                .frame(width: max(trackWidth + 80, 320), height: 34)
                .gesture(timelineScrubGesture)

            if vm.project.effectClips.isEmpty {
                Text("✦ Track Hiệu ứng (Tuyết, Mưa, Cánh hoa, Bokeh...)")
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.4))
                    .padding(.leading, 10)
                    .allowsHitTesting(false)
            } else {
                ForEach(vm.project.effectClips) { eff in
                    let x = CGFloat(eff.startTime) * vm.pixelsPerSecond
                    let w = max(64, CGFloat(eff.duration) * vm.pixelsPerSecond)
                    let isSelected = (vm.selectedEffectClipID == eff.id)

                    DraggableRangeBarCell(
                        vm: vm,
                        startTime: eff.startTime,
                        duration: eff.duration,
                        width: w,
                        height: 32,
                        pps: vm.pixelsPerSecond,
                        coordSpaceName: coordSpaceName,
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
                    .zIndex(isSelected ? 10 : 2)
                }
            }
        }
        .frame(height: 34)
    }

    // MARK: - TRACK 4: Văn bản / Chữ (chạm chọn ngay + nắm kéo di chuyển trực tiếp + kéo 2 đầu co giãn)

    private var textTrackRow: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.white.opacity(0.04))
                .frame(width: max(trackWidth + 80, 320), height: 32)
                .gesture(timelineScrubGesture)

            if vm.project.textClips.isEmpty {
                Text("Aa Track Văn bản (nhấn nút Văn bản để thêm chữ)")
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.4))
                    .padding(.leading, 10)
                    .allowsHitTesting(false)
            } else {
                ForEach(vm.project.textClips) { txt in
                    let x = CGFloat(txt.startTime) * vm.pixelsPerSecond
                    let w = max(64, CGFloat(txt.duration) * vm.pixelsPerSecond)
                    let isSelected = (vm.selectedTextClipID == txt.id)

                    DraggableRangeBarCell(
                        vm: vm,
                        startTime: txt.startTime,
                        duration: txt.duration,
                        width: w,
                        height: 30,
                        pps: vm.pixelsPerSecond,
                        coordSpaceName: coordSpaceName,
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
                    .zIndex(isSelected ? 10 : 2)
                }
            }
        }
        .frame(height: 32)
    }
}

// MARK: - Cell Video/Ảnh: Filmstrip nhiều khung hình + Trim 2 đầu + Nhấn giữ 0.25s để nắm thả đổi thứ tự

private struct TimelineVideoClipCell: View {
    @ObservedObject var vm: VideoEditorViewModel
    let clip: VideoTimelineClip
    let width: CGFloat
    let pps: CGFloat
    let coordSpaceName: String
    let isSelected: Bool
    let isDraggingReorder: Bool

    let onSelect: () -> Void
    let onScrubDragChanged: (CGFloat) -> Void
    let onScrubDragEnded: () -> Void
    let onReorderStarted: () -> Void
    let onReorderChanged: (CGFloat) -> Void
    let onReorderEnded: () -> Void

    @State private var filmstrip: [UIImage] = []
    @State private var trimSnapshot: VideoProject? = nil
    @State private var initTrimStart: Double = 0
    @State private var initTrimEnd: Double = 0
    @State private var didStartReorder: Bool = false

    private let tileWidth: CGFloat = 46

    private var tileCount: Int {
        max(1, Int(ceil(width / tileWidth)))
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            // Dải Filmstrip nhiều khung hình nối tiếp
            if !filmstrip.isEmpty {
                HStack(spacing: 0) {
                    ForEach(0..<tileCount, id: \.self) { idx in
                        let imgIndex = min(filmstrip.count - 1, Int(Double(idx) / Double(max(1, tileCount)) * Double(filmstrip.count)))
                        Image(uiImage: filmstrip[imgIndex])
                            .resizable()
                            .scaledToFill()
                            .frame(width: tileWidth, height: 52)
                            .clipped()
                    }
                }
                .frame(width: width, height: 52, alignment: .leading)
                .clipped()
            } else {
                Color.gray.opacity(0.32)
                    .frame(width: width, height: 52)
            }

            // Nhãn thông số ngắn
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
            .background(Color.black.opacity(0.65))
            .clipShape(Capsule())
            .padding(.leading, isSelected ? 20 : 5)
            .padding(.bottom, 4)

            // 2 Tay cầm Trim trái / phải khi đang chọn (dùng TIMELINE_SPACE nên kéo siêu mượt)
            if isSelected && !isDraggingReorder {
                HStack {
                    trimHandleView
                        .highPriorityGesture(leftTrimGesture)
                    Spacer()
                    trimHandleView
                        .highPriorityGesture(rightTrimGesture)
                }
                .frame(width: width, height: 52)
            }
        }
        .frame(width: width, height: 52)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(
                    isDraggingReorder ? Color.yellow : (isSelected ? Color.white : Color.white.opacity(0.22)),
                    lineWidth: (isDraggingReorder || isSelected) ? 2.5 : 1
                )
        )
        .scaleEffect(isDraggingReorder ? 1.06 : 1.0)
        .shadow(color: isDraggingReorder ? Color.black.opacity(0.6) : .clear, radius: 6)
        .contentShape(Rectangle())
        .onTapGesture {
            onSelect()
        }
        // Nhấn giữ 0.25s rồi kéo để nắm thả đổi thứ tự Video 2 ra trước Video 1; vuốt nhanh bình thường để tua Timeline
        .gesture(
            LongPressGesture(minimumDuration: 0.25)
                .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(coordSpaceName)))
                .onChanged { value in
                    switch value {
                    case .first(true):
                        break
                    case .second(true, let drag):
                        if !didStartReorder {
                            didStartReorder = true
                            onReorderStarted()
                        }
                        if let drag = drag {
                            onReorderChanged(drag.translation.width)
                        }
                    default:
                        break
                    }
                }
                .onEnded { _ in
                    if didStartReorder {
                        didStartReorder = false
                        onReorderEnded()
                    }
                }
        )
        .simultaneousGesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .named(coordSpaceName))
                .onChanged { val in
                    guard !didStartReorder else { return }
                    onScrubDragChanged(val.translation.width)
                }
                .onEnded { _ in
                    guard !didStartReorder else { return }
                    onScrubDragEnded()
                }
        )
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

    private var trimHandleView: some View {
        ZStack {
            Rectangle()
                .fill(Color.white)
                .frame(width: 18, height: 52)
            Capsule()
                .fill(Color.black.opacity(0.75))
                .frame(width: 3, height: 22)
        }
        .contentShape(Rectangle().inset(by: -8))
    }

    private var leftTrimGesture: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(coordSpaceName))
            .onChanged { val in
                if trimSnapshot == nil {
                    trimSnapshot = vm.project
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
                if let snap = trimSnapshot {
                    vm.finishLiveMutation(previousSnapshot: snap)
                }
                trimSnapshot = nil
            }
    }

    private var rightTrimGesture: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(coordSpaceName))
            .onChanged { val in
                if trimSnapshot == nil {
                    trimSnapshot = vm.project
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
                if let snap = trimSnapshot {
                    vm.finishLiveMutation(previousSnapshot: snap)
                }
                trimSnapshot = nil
            }
    }
}

// MARK: - Cell Âm thanh: Chạm chọn ngay + Nắm kéo di chuyển ngay + Kéo 2 đầu co giãn mượt bằng TIMELINE_SPACE

private struct TimelineAudioClipCell: View {
    @ObservedObject var vm: VideoEditorViewModel
    let clip: AudioTimelineClip
    let width: CGFloat
    let pps: CGFloat
    let coordSpaceName: String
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
                            .frame(width: 2, height: max(4, CGFloat(amp) * 24))
                    }
                }
                .padding(.horizontal, 6)
                .frame(width: width, height: 36, alignment: .leading)
                .clipped()
                .allowsHitTesting(false)
            }

            HStack(spacing: 5) {
                Image(systemName: "music.note")
                    .font(.caption2.weight(.bold))
                Text(clip.displayName)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
            }
            .foregroundColor(.black.opacity(0.88))
            .padding(.leading, isSelected ? 22 : 8)
            .padding(.trailing, isSelected ? 22 : 8)
            .allowsHitTesting(false)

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
                .stroke(isSelected ? Color.white : Color.clear, lineWidth: 2.5)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if isSelected {
                onOpenEdit()
            } else {
                onSelect()
            }
        }
        // Luôn cho phép nắm kéo di chuyển trực tiếp (tự chọn luôn nếu chưa chọn)
        .gesture(moveBodyGesture)
        .task(id: clip.relativePath) {
            let url = VideoProjectStore.resolveURL(for: clip.relativePath)
            let barCount = max(20, Int(width / 5))
            waveform = await WaveformGenerator.shared.waveform(for: url, sampleCount: min(140, barCount))
        }
    }

    private func edgeHandle(height: CGFloat) -> some View {
        ZStack {
            Rectangle().fill(Color.white).frame(width: 18, height: height)
            Capsule().fill(Color.black.opacity(0.75)).frame(width: 3, height: 16)
        }
        .contentShape(Rectangle().inset(by: -8))
    }

    private var moveBodyGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(coordSpaceName))
            .onChanged { val in
                if dragSnapshot == nil {
                    onSelect()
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
        DragGesture(minimumDistance: 1, coordinateSpace: .named(coordSpaceName))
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
        DragGesture(minimumDistance: 1, coordinateSpace: .named(coordSpaceName))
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

// MARK: - Cell chung cho Track 3 (Hiệu ứng) & Track 4 (Văn bản): Chạm chọn ngay + Nắm kéo di chuyển ngay + Kéo 2 đầu co giãn

private struct DraggableRangeBarCell: View {
    @ObservedObject var vm: VideoEditorViewModel
    let startTime: Double
    let duration: Double
    let width: CGFloat
    let height: CGFloat
    let pps: CGFloat
    let coordSpaceName: String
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
            }
            .foregroundColor(.black.opacity(0.88))
            .padding(.leading, isSelected ? 22 : 8)
            .padding(.trailing, isSelected ? 22 : 8)
            .allowsHitTesting(false)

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
                .stroke(isSelected ? Color.white : Color.clear, lineWidth: 2.5)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if isSelected {
                onOpenEdit()
            } else {
                onSelect()
            }
        }
        // Luôn cho phép nắm kéo di chuyển trực tiếp (tự chọn luôn nếu chưa chọn)
        .gesture(moveBodyGesture)
    }

    private var edgeHandle: some View {
        ZStack {
            Rectangle().fill(Color.white).frame(width: 18, height: height)
            Capsule().fill(Color.black.opacity(0.75)).frame(width: 3, height: height * 0.48)
        }
        .contentShape(Rectangle().inset(by: -8))
    }

    private var moveBodyGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(coordSpaceName))
            .onChanged { val in
                if dragSnapshot == nil {
                    onSelect()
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
        DragGesture(minimumDistance: 1, coordinateSpace: .named(coordSpaceName))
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
        DragGesture(minimumDistance: 1, coordinateSpace: .named(coordSpaceName))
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
