import SwiftUI

/// Multi-track Timeline kiểu CapCut:
/// - Thước thời gian chia theo giây
/// - Vạch trắng phát hiện tại (playhead)
/// - Track 1: Video / Ảnh (kèm thumbnail, nút Chuyển cảnh `><` giữa các đoạn, nút `+` thêm media)
/// - Track 2: Âm thanh (màu xanh tím kèm Waveform dạng sóng âm thanh thật + nút Tắt âm thanh gốc)
/// - Track 3: Hiệu ứng (màu cam đào)
/// - Track 4: Văn bản / Chữ (màu xanh ngọc)
struct VideoTimelineView: View {
    @ObservedObject var vm: VideoEditorViewModel

    var onTapAddMedia: () -> Void
    var onTapTransitionAfterClipIndex: (Int) -> Void
    var onTapAudioClip: (AudioTimelineClip) -> Void
    var onTapEffectClip: (EffectTimelineClip) -> Void
    var onTapTextClip: (TextTimelineClip) -> Void

    @State private var baseZoomPPS: CGFloat? = nil

    private var totalSeconds: Double {
        max(6.0, vm.project.totalDuration + 2.0)
    }

    private var trackWidth: CGFloat {
        CGFloat(totalSeconds) * vm.pixelsPerSecond
    }

    var body: some View {
        VStack(spacing: 4) {
            // Thanh công cụ phụ nhỏ phía trên Timeline (Tắt âm gốc + Zoom Timeline)
            HStack(spacing: 10) {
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
                        .foregroundColor(.white.opacity(0.6))
                    Button {
                        vm.pixelsPerSecond = min(140, vm.pixelsPerSecond + 12)
                    } label: {
                        Image(systemName: "plus.magnifyingglass")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.8))
                    }
                }
            }
            .padding(.horizontal, 12)

            // Khu vực cuộn ngang các Track + Vạch trắng playhead
            ScrollView(.horizontal, showsIndicators: true) {
                ZStack(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 8) {
                        // 1. Thước thời gian chia theo giây
                        timeRulerView

                        // 2. TRACK 1 - VIDEO / ẢNH
                        videoTrackRow

                        // 3. TRACK 2 - ÂM THANH (có Waveform)
                        audioTrackRow

                        // 4. TRACK 3 - HIỆU ỨNG
                        effectTrackRow

                        // 5. TRACK 4 - VĂN BẢN / CHỮ
                        textTrackRow
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)

                    // Vạch trắng playhead chạy dọc xuyên qua toàn bộ các track
                    Rectangle()
                        .fill(Color.white)
                        .frame(width: 2)
                        .shadow(color: .black.opacity(0.7), radius: 2)
                        .offset(x: 16 + CGFloat(vm.currentTime) * vm.pixelsPerSecond)
                        .allowsHitTesting(false)
                }
                .frame(minWidth: trackWidth + 80, alignment: .leading)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    MagnificationGesture()
                        .onChanged { scale in
                            if baseZoomPPS == nil { baseZoomPPS = vm.pixelsPerSecond }
                            if let base = baseZoomPPS {
                                vm.pixelsPerSecond = min(140, max(24, base * scale))
                            }
                        }
                        .onEnded { _ in
                            baseZoomPPS = nil
                        }
                )
            }
        }
    }

    // MARK: - Thước thời gian (chạm/kéo để tua)

    private var timeRulerView: some View {
        let stepSec = vm.pixelsPerSecond >= 50 ? 2 : 4
        let count = Int(ceil(totalSeconds / Double(stepSec)))

        return ZStack(alignment: .leading) {
            Color.clear.frame(width: trackWidth, height: 22)

            ForEach(0...count, id: \.self) { idx in
                let sec = idx * stepSec
                let x = CGFloat(sec) * vm.pixelsPerSecond
                VStack(alignment: .leading, spacing: 2) {
                    Text(vm.formatTime(Double(sec)))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(.white.opacity(0.6))
                    Rectangle()
                        .fill(Color.white.opacity(0.35))
                        .frame(width: 1, height: 5)
                }
                .offset(x: x)
            }
        }
        .contentShape(Rectangle())
        .highPriorityGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let sec = Double(value.location.x / max(1, vm.pixelsPerSecond))
                    vm.seek(to: sec)
                }
        )
    }

    // MARK: - TRACK 1: Video / Ảnh

    private var videoTrackRow: some View {
        let placements = vm.project.computedVideoClipRanges()

        return ZStack(alignment: .leading) {
            Color.white.opacity(0.05)
                .frame(width: max(trackWidth, 260), height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 8))

            ForEach(placements, id: \.clip.id) { item in
                let x = CGFloat(item.start) * vm.pixelsPerSecond
                let w = max(36, CGFloat(item.clip.effectiveDuration) * vm.pixelsPerSecond)
                let isSelected = (vm.selectedVideoClipID == item.clip.id)

                TimelineVideoClipCell(clip: item.clip, width: w, isSelected: isSelected)
                    .offset(x: x)
                    .onTapGesture {
                        vm.selectedVideoClipID = item.clip.id
                        vm.selectedAudioClipID = nil
                        vm.selectedEffectClipID = nil
                        vm.selectedTextClipID = nil
                    }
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

            // Nút `+` trắng ở cuối Track 1 để thêm ảnh/video từ Album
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
        .frame(height: 58)
    }

    // MARK: - TRACK 2: Âm thanh (có Waveform thật)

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
                    let w = max(56, CGFloat(audio.effectiveDuration) * vm.pixelsPerSecond)
                    let isSelected = (vm.selectedAudioClipID == audio.id)

                    TimelineAudioClipCell(clip: audio, width: w, isSelected: isSelected)
                        .offset(x: x)
                        .onTapGesture {
                            vm.selectedAudioClipID = audio.id
                            vm.selectedVideoClipID = nil
                            vm.selectedEffectClipID = nil
                            vm.selectedTextClipID = nil
                            onTapAudioClip(audio)
                        }
                }
            }
        }
        .frame(height: 40)
    }

    // MARK: - TRACK 3: Hiệu ứng (màu cam đào)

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
                    let w = max(54, CGFloat(eff.duration) * vm.pixelsPerSecond)
                    let isSelected = (vm.selectedEffectClipID == eff.id)

                    HStack(spacing: 5) {
                        Image(systemName: eff.effectType.iconName)
                            .font(.caption2)
                        Text(eff.effectType.displayName)
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundColor(.black.opacity(0.88))
                    .padding(.horizontal, 8)
                    .frame(width: w, height: 34, alignment: .leading)
                    .background(Color(red: 0.96, green: 0.77, blue: 0.60))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(isSelected ? Color.white : Color.clear, lineWidth: 2)
                    )
                    .offset(x: x)
                    .onTapGesture {
                        vm.selectedEffectClipID = eff.id
                        vm.selectedVideoClipID = nil
                        vm.selectedAudioClipID = nil
                        vm.selectedTextClipID = nil
                        onTapEffectClip(eff)
                    }
                }
            }
        }
        .frame(height: 36)
    }

    // MARK: - TRACK 4: Văn bản / Chữ (màu xanh ngọc)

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
                    let w = max(54, CGFloat(txt.duration) * vm.pixelsPerSecond)
                    let isSelected = (vm.selectedTextClipID == txt.id)

                    HStack(spacing: 5) {
                        Text("Aa")
                            .font(.caption2.weight(.bold))
                        Text(txt.text)
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundColor(.black.opacity(0.88))
                    .padding(.horizontal, 8)
                    .frame(width: w, height: 30, alignment: .leading)
                    .background(Color(red: 0.35, green: 0.85, blue: 0.78))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(isSelected ? Color.white : Color.clear, lineWidth: 2)
                    )
                    .offset(x: x)
                    .onTapGesture {
                        vm.selectedTextClipID = txt.id
                        vm.selectedVideoClipID = nil
                        vm.selectedAudioClipID = nil
                        vm.selectedEffectClipID = nil
                        onTapTextClip(txt)
                    }
                }
            }
        }
        .frame(height: 32)
    }
}

private struct TimelineVideoClipCell: View {
    let clip: VideoTimelineClip
    let width: CGFloat
    let isSelected: Bool

    @State private var thumb: UIImage?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let thumb {
                Image(uiImage: thumb)
                    .resizable()
                    .scaledToFill()
                    .frame(width: width, height: 54)
                    .clipped()
            } else {
                Color.gray.opacity(0.35)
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
            .padding(4)
        }
        .frame(width: width, height: 54)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isSelected ? Color.white : Color.white.opacity(0.2), lineWidth: isSelected ? 2.5 : 1)
        )
        .task(id: clip.relativePath) {
            let url = VideoProjectStore.resolveURL(for: clip.relativePath)
            let mediaItem = MediaItem(
                url: url,
                name: clip.displayName,
                type: clip.mediaKind == .video ? .video : .image,
                createdAt: Date(),
                albumName: nil
            )
            let res = await ThumbnailCache.shared.loadThumbnail(for: mediaItem, targetSize: 200)
            thumb = res.0
        }
    }
}

private struct TimelineAudioClipCell: View {
    let clip: AudioTimelineClip
    let width: CGFloat
    let isSelected: Bool

    @State private var waveform: [Float] = []

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(red: 0.57, green: 0.65, blue: 0.98))

            // Vẽ dạng sóng âm thanh (Waveform) thật
            if !waveform.isEmpty {
                HStack(alignment: .center, spacing: 2) {
                    ForEach(Array(waveform.enumerated()), id: \.offset) { _, amp in
                        Capsule()
                            .fill(Color(red: 0.30, green: 0.38, blue: 0.80).opacity(0.55))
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
            }
            .foregroundColor(.black.opacity(0.88))
            .padding(.horizontal, 8)
        }
        .frame(width: width, height: 36)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isSelected ? Color.white : Color.clear, lineWidth: 2)
        )
        .task(id: clip.relativePath) {
            let url = VideoProjectStore.resolveURL(for: clip.relativePath)
            let barCount = max(18, Int(width / 5))
            waveform = await WaveformGenerator.shared.waveform(for: url, sampleCount: min(120, barCount))
        }
    }
}
