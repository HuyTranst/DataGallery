import SwiftUI

// MARK: - 1. Thư viện Âm thanh & Chỉnh sửa Track 2 (Nhạc nền, Fade In/Out, Loop, Split, Nhiều track)

struct AudioLibrarySheet: View {
    @ObservedObject var vm: VideoEditorViewModel
    @EnvironmentObject private var dataManager: DataManager
    @Environment(\.dismiss) private var dismiss

    @State private var showingAudioPicker = false

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("Âm thanh gốc của Video")) {
                    Toggle("Tắt âm thanh gốc (chỉ giữ nhạc nền)", isOn: Binding(
                        get: { vm.project.muteAllOriginalAudio },
                        set: { v in vm.commitMutation { $0.muteAllOriginalAudio = v } }
                    ))
                }

                Section(header: Text("Thêm nhạc từ thiết bị (MP3, WAV, AAC, M4A)")) {
                    Button {
                        showingAudioPicker = true
                    } label: {
                        Label("Chọn tệp nhạc từ ứng dụng Tệp (Files)", systemImage: "folder.badge.plus")
                            .foregroundColor(.blue)
                    }
                }

                Section(header: Text("Kho nhạc trong thư mục data/music (\(dataManager.musicFiles.count))")) {
                    if dataManager.musicFiles.isEmpty {
                        Text("Chưa có file nhạc nào. Nhấn nút trên để chọn nhạc từ thiết bị.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(dataManager.musicFiles, id: \.self) { url in
                            Button {
                                vm.addAudioFile(url: url)
                                dismiss()
                            } label: {
                                HStack {
                                    Image(systemName: "music.note")
                                        .foregroundColor(.indigo)
                                    Text(url.lastPathComponent)
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text("+ Chèn")
                                        .font(.caption.bold())
                                        .foregroundColor(.pink)
                                }
                            }
                        }
                    }
                }

                if !dataManager.voiceFiles.isEmpty {
                    Section(header: Text("Giọng nói AI đã lưu (\(dataManager.voiceFiles.count))")) {
                        ForEach(dataManager.voiceFiles, id: \.self) { url in
                            Button {
                                vm.addAudioFile(url: url)
                                dismiss()
                            } label: {
                                HStack {
                                    Image(systemName: "waveform")
                                        .foregroundColor(.purple)
                                    Text(url.lastPathComponent)
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text("+ Chèn")
                                        .font(.caption.bold())
                                        .foregroundColor(.pink)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Thêm Âm thanh")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Đóng") { dismiss() }
                }
            }
            .sheet(isPresented: $showingAudioPicker) {
                AudioPicker { urls in
                    guard !urls.isEmpty else { return }
                    let before = Set(dataManager.musicFiles)
                    _ = dataManager.importMusicFiles(from: urls)
                    let added = dataManager.musicFiles.filter { !before.contains($0) }
                    if let first = added.first {
                        vm.addAudioFile(url: first)
                        dismiss()
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

struct AudioEditSheet: View {
    @ObservedObject var vm: VideoEditorViewModel
    let audioClipID: UUID
    @Environment(\.dismiss) private var dismiss

    private var audio: AudioTimelineClip? {
        vm.project.audioClips.first(where: { $0.id == audioClipID })
    }

    var body: some View {
        NavigationView {
            Form {
                if let audio = audio {
                    Section(header: Text("Đoạn nhạc: \(audio.displayName)")) {
                        Button {
                            vm.splitAudioClipAtPlayhead(id: audio.id)
                            dismiss()
                        } label: {
                            Label("Chia nhỏ âm thanh tại vạch trắng (\(vm.formatTime(vm.currentTime)))", systemImage: "scissors")
                        }

                        Stepper("Track âm thanh số: \(audio.trackIndex + 1)", value: Binding(
                            get: { audio.trackIndex },
                            set: { v in vm.updateAudioClip(id: audio.id) { $0.trackIndex = max(0, min(3, v)) } }
                        ), in: 0...3)
                    }

                    Section(header: Text("Vị trí & Cắt đoạn âm thanh")) {
                        sliderRow("Vị trí bắt đầu trên Timeline", String(format: "%.1fs", audio.startTime), Binding(
                            get: { audio.startTime },
                            set: { v in vm.updateAudioClip(id: audio.id) { $0.startTime = max(0, v) } }
                        ), 0...max(1.0, vm.project.totalDuration))

                        sliderRow("Cắt đầu (Trim Start)", String(format: "%.1fs", audio.trimStart), Binding(
                            get: { audio.trimStart },
                            set: { v in vm.updateAudioClip(id: audio.id) { $0.trimStart = min(v, max(0, $0.trimEnd - 0.2)) } }
                        ), 0...max(0.2, audio.sourceDuration - 0.2))

                        sliderRow("Cắt cuối (Trim End)", String(format: "%.1fs", audio.trimEnd), Binding(
                            get: { audio.trimEnd },
                            set: { v in vm.updateAudioClip(id: audio.id) { $0.trimEnd = max(v, min($0.sourceDuration, $0.trimStart + 0.2)) } }
                        ), 0.2...max(0.3, audio.sourceDuration))
                    }

                    Section(header: Text("Âm lượng, Fade In / Out & Lặp lại")) {
                        sliderRow("Âm lượng", "\(Int(audio.volume * 100))%", Binding(
                            get: { audio.volume },
                            set: { v in vm.updateAudioClip(id: audio.id) { $0.volume = v } }
                        ), 0...1.5)

                        sliderRow("Tăng dần (Fade In)", String(format: "%.1fs", audio.fadeIn), Binding(
                            get: { audio.fadeIn },
                            set: { v in vm.updateAudioClip(id: audio.id) { $0.fadeIn = v } }
                        ), 0...5.0)

                        sliderRow("Giảm dần (Fade Out)", String(format: "%.1fs", audio.fadeOut), Binding(
                            get: { audio.fadeOut },
                            set: { v in vm.updateAudioClip(id: audio.id) { $0.fadeOut = v } }
                        ), 0...5.0)

                        Toggle("Lặp lại âm thanh (Loop)", isOn: Binding(
                            get: { audio.isLooping },
                            set: { v in
                                vm.updateAudioClip(id: audio.id) { c in
                                    c.isLooping = v
                                    if v && c.loopTotalDuration == nil {
                                        c.loopTotalDuration = max(c.effectiveDuration, vm.project.totalDuration - c.startTime)
                                    }
                                }
                            }
                        ))

                        if audio.isLooping {
                            sliderRow("Tổng thời lượng lặp", String(format: "%.1fs", audio.effectiveDuration), Binding(
                                get: { audio.loopTotalDuration ?? max(5.0, vm.project.totalDuration) },
                                set: { v in vm.updateAudioClip(id: audio.id) { $0.loopTotalDuration = max(1.0, v) } }
                            ), 1.0...max(15.0, vm.project.totalDuration + 10.0))
                        }
                    }

                    Section {
                        Button("Xóa đoạn âm thanh này", role: .destructive) {
                            vm.deleteAudioClip(id: audio.id)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Chỉnh âm thanh")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Xong") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func sliderRow(_ title: String, _ text: String, _ binding: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(text).font(.caption.monospacedDigit()).foregroundColor(.secondary)
            }
            Slider(value: binding, in: range)
        }
    }
}

// MARK: - 2. Thư viện Hiệu ứng phủ Track 3 (23 hiệu ứng có Thumbnail xem trước) & Chỉnh sửa Hiệu ứng

struct EffectsLibrarySheet: View {
    @ObservedObject var vm: VideoEditorViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var selectedCategory: EffectCategory = .weather
    @State private var applyToWholeVideo: Bool = true

    private let cols = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    private var effectsInCategory: [VideoEffectType] {
        VideoEffectType.allCases.filter { $0.category == selectedCategory }
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                Picker("Nhóm hiệu ứng", selection: $selectedCategory) {
                    ForEach(EffectCategory.allCases) { cat in
                        Text(cat.rawValue).tag(cat)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                Toggle("Áp dụng toàn bộ thời lượng video", isOn: $applyToWholeVideo)
                    .font(.subheadline)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)

                ScrollView {
                    LazyVGrid(columns: cols, spacing: 12) {
                        ForEach(effectsInCategory) { eff in
                            Button {
                                vm.addEffect(eff, applyToWholeVideo: applyToWholeVideo)
                                dismiss()
                            } label: {
                                VStack(spacing: 6) {
                                    AnimatedEffectDemoView(effect: eff)
                                        .frame(height: 82)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                        .overlay(
                                            Image(systemName: eff.iconName)
                                                .font(.caption)
                                                .foregroundColor(.white)
                                                .padding(5)
                                                .background(Color.black.opacity(0.45))
                                                .clipShape(Circle()),
                                            alignment: .topTrailing
                                        )
                                    Text(eff.displayName)
                                        .font(.caption.weight(.medium))
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(12)
                }
            }
            .navigationTitle("Thư viện Hiệu ứng (23)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Đóng") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

struct EffectEditSheet: View {
    @ObservedObject var vm: VideoEditorViewModel
    let effectClipID: UUID
    @Environment(\.dismiss) private var dismiss

    private var eff: EffectTimelineClip? {
        vm.project.effectClips.first(where: { $0.id == effectClipID })
    }

    var body: some View {
        NavigationView {
            Form {
                if let eff = eff {
                    Section(header: Text("Hiệu ứng: \(eff.effectType.displayName)")) {
                        sliderRow("Bắt đầu", String(format: "%.1fs", eff.startTime), Binding(
                            get: { eff.startTime },
                            set: { v in vm.updateEffectClip(id: eff.id) { $0.startTime = max(0, v) } }
                        ), 0...max(1.0, vm.project.totalDuration))

                        sliderRow("Thời lượng", String(format: "%.1fs", eff.duration), Binding(
                            get: { eff.duration },
                            set: { v in vm.updateEffectClip(id: eff.id) { $0.duration = max(0.3, v) } }
                        ), 0.3...max(3.0, vm.project.totalDuration))

                        Button("Kéo dài hết toàn bộ video") {
                            vm.updateEffectClip(id: eff.id) { c in
                                c.startTime = 0
                                c.duration = max(1.0, vm.project.totalDuration)
                            }
                        }
                    }

                    Section(header: Text("Thông số hiệu ứng")) {
                        sliderRow("Cường độ", "\(Int(eff.intensity * 100))%", Binding(
                            get: { eff.intensity },
                            set: { v in vm.updateEffectClip(id: eff.id) { $0.intensity = v } }
                        ), 0.1...1.0)

                        sliderRow("Tốc độ chuyển động", String(format: "%.2fx", eff.speed), Binding(
                            get: { eff.speed },
                            set: { v in vm.updateEffectClip(id: eff.id) { $0.speed = v } }
                        ), 0.25...2.5)

                        sliderRow("Độ trong suốt (Opacity)", "\(Int(eff.opacity * 100))%", Binding(
                            get: { eff.opacity },
                            set: { v in vm.updateEffectClip(id: eff.id) { $0.opacity = v } }
                        ), 0.1...1.0)
                    }

                    Section {
                        Button("Xóa hiệu ứng này", role: .destructive) {
                            vm.deleteEffectClip(id: eff.id)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Chỉnh Hiệu ứng")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Xong") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func sliderRow(_ title: String, _ text: String, _ binding: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(text).font(.caption.monospacedDigit()).foregroundColor(.secondary)
            }
            Slider(value: binding, in: range)
        }
    }
}

// MARK: - 3. Thư viện Chuyển cảnh (26 Transitions chia 4 nhóm + xem thử trực tiếp)

struct TransitionLibrarySheet: View {
    @ObservedObject var vm: VideoEditorViewModel
    let clipIndex: Int
    @Environment(\.dismiss) private var dismiss

    @State private var selectedCategory: TransitionCategory = .basic
    @State private var selectedType: TransitionType = .crossfade
    @State private var duration: Double = 0.8
    @State private var intensity: Double = 1.0

    private let cols = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    private var transitionsInCategory: [TransitionType] {
        TransitionType.allCases.filter { $0.category == selectedCategory }
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                Picker("Nhóm chuyển cảnh", selection: $selectedCategory) {
                    ForEach(TransitionCategory.allCases) { cat in
                        Text(cat.rawValue).tag(cat)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                ScrollView {
                    LazyVGrid(columns: cols, spacing: 10) {
                        ForEach(transitionsInCategory) { trans in
                            let isSelected = (selectedType == trans)
                            Button {
                                selectedType = trans
                            } label: {
                                VStack(spacing: 5) {
                                    AnimatedTransitionDemoView(type: trans)
                                        .frame(height: 62)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10)
                                                .stroke(isSelected ? Color.pink : Color.white.opacity(0.15), lineWidth: isSelected ? 2.5 : 1)
                                        )
                                    Text(trans.displayName)
                                        .font(.caption2.weight(isSelected ? .bold : .medium))
                                        .foregroundColor(isSelected ? .pink : .primary)
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(12)

                    VStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text("Thời lượng chuyển cảnh")
                                Spacer()
                                Text(String(format: "%.2f giây", duration)).foregroundColor(.secondary)
                            }
                            Slider(value: $duration, in: 0.2...2.5, step: 0.05)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text("Cường độ chuyển cảnh")
                                Spacer()
                                Text("\(Int(intensity * 100))%").foregroundColor(.secondary)
                            }
                            Slider(value: $intensity, in: 0.2...1.0, step: 0.05)
                        }

                        HStack(spacing: 12) {
                            Button {
                                applyTransition(andPreview: true)
                            } label: {
                                Label("Xem thử", systemImage: "play.circle.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)

                            Button {
                                applyTransition(andPreview: false)
                                dismiss()
                            } label: {
                                Text("Áp dụng")
                                    .fontWeight(.semibold)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.pink)
                        }

                        Button("Xóa chuyển cảnh tại vị trí này", role: .destructive) {
                            guard clipIndex >= 0 && clipIndex < vm.project.videoClips.count else { return }
                            vm.commitMutation { $0.videoClips[clipIndex].transitionAfter = nil }
                            dismiss()
                        }
                        .font(.subheadline)
                        .padding(.top, 4)
                    }
                    .padding(16)
                    .background(Color(.secondarySystemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 16)
                }
            }
            .navigationTitle("Chuyển cảnh (26)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Đóng") { dismiss() }
                }
            }
            .onAppear {
                if clipIndex >= 0 && clipIndex < vm.project.videoClips.count,
                   let existing = vm.project.videoClips[clipIndex].transitionAfter {
                    selectedType = existing.type
                    selectedCategory = existing.type.category
                    duration = existing.duration
                    intensity = existing.intensity
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func applyTransition(andPreview: Bool) {
        guard clipIndex >= 0 && clipIndex < vm.project.videoClips.count else { return }
        let trans = ClipTransition(type: selectedType, duration: duration, intensity: intensity)
        vm.commitMutation { $0.videoClips[clipIndex].transitionAfter = trans }
        if andPreview {
            let placements = vm.project.computedVideoClipRanges()
            if clipIndex < placements.count {
                let targetTime = max(0, placements[clipIndex].end - duration * 1.1)
                dismiss()
                vm.seek(to: targetTime)
                vm.play()
            }
        }
    }
}

// MARK: - 4. Trình chỉnh sửa Văn bản / Chữ (Track 4 - Hỗ trợ đầy đủ Tiếng Việt)

struct TextEditorSheet: View {
    @ObservedObject var vm: VideoEditorViewModel
    let textClipID: UUID
    @Environment(\.dismiss) private var dismiss

    private let availableFonts: [(id: String, label: String)] = [
        ("System Bold", "Đậm chuẩn"),
        ("System Heavy", "Siêu đậm"),
        ("System Regular", "Thanh mảnh"),
        ("Rounded Bold", "Bo tròn"),
        ("Serif Bold", "Cổ điển"),
        ("HelveticaNeue-Bold", "Hiện đại"),
        ("AvenirNext-Bold", "Sang trọng"),
        ("Courier-Bold", "Máy chữ")
    ]

    private let colorSwatches: [(String, String)] = [
        ("Trắng", "#FFFFFF"),
        ("Đen", "#000000"),
        ("Vàng", "#FFD60A"),
        ("Đỏ", "#FF3B30"),
        ("Hồng", "#FF2D55"),
        ("Xanh dương", "#0A84FF"),
        ("Xanh lá", "#30D158"),
        ("Tím", "#BF5AF2")
    ]

    private let bgSwatches: [(String, String)] = [
        ("Không nền", "#00000000"),
        ("Đen mờ", "#000000AA"),
        ("Trắng mờ", "#FFFFFFCC"),
        ("Hồng", "#FF2D55CC"),
        ("Xanh", "#0A84FFCC"),
        ("Vàng", "#FFD60ACC")
    ]

    private var clip: TextTimelineClip? {
        vm.project.textClips.first(where: { $0.id == textClipID })
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                // Khung Xem Trước Trực Tiếp cố định ở trên cùng để quan sát mọi thay đổi tức thì
                if let clip = clip {
                    LiveTextPreviewBanner(clip: clip)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color(.systemGroupedBackground))
                }

                Form {
                    if let clip = clip {
                        Section(header: Text("Nội dung chữ (Hỗ trợ đầy đủ dấu Tiếng Việt)")) {
                            TextField("Nhập nội dung chữ...", text: Binding(
                                get: { clip.text },
                                set: { v in vm.updateTextClip(id: clip.id) { $0.text = v } }
                            ))
                        }

                        // Kiểu chữ demo: Thường, Bo viền, Chữ nổi, Chữ 3D, Neon, Khung nhãn
                        Section(header: Text("Kiểu chữ mẫu (Bo viền, Chữ nổi, Chữ 3D, Neon)")) {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 10) {
                                    ForEach(TextVisualStyle.allCases) { style in
                                        let active = (clip.visualStyle == style)
                                        Button {
                                            vm.updateTextClip(id: clip.id) { c in
                                                c.visualStyle = style
                                                if style == .outlined { c.hasStroke = true }
                                                if style == .embossed || style == .extruded3D { c.hasShadow = true }
                                            }
                                        } label: {
                                            VStack(spacing: 4) {
                                                styleDemoBadge(for: style)
                                                    .frame(width: 78, height: 42)
                                                    .background(Color(red: 0.12, green: 0.14, blue: 0.22))
                                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 8)
                                                            .stroke(active ? Color.pink : Color.gray.opacity(0.3), lineWidth: active ? 2.5 : 1)
                                                    )
                                                Text(style.rawValue)
                                                    .font(.caption2.weight(active ? .bold : .medium))
                                                    .foregroundColor(active ? .pink : .primary)
                                            }
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        }

                        // Chọn Font có hình Font Demo trực quan
                        Section(header: Text("Chọn Font chữ (Xem mẫu trực tiếp)")) {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 10) {
                                    ForEach(availableFonts, id: \.id) { item in
                                        let active = (clip.fontName == item.id)
                                        Button {
                                            vm.updateTextClip(id: clip.id) { $0.fontName = item.id }
                                        } label: {
                                            VStack(spacing: 4) {
                                                Text("Aa Việt")
                                                    .font(Font(VideoEffectRenderer.shared.resolveFont(name: item.id, size: 17)))
                                                    .foregroundColor(active ? .white : .primary)
                                                    .frame(width: 84, height: 40)
                                                    .background(active ? Color.pink : Color(.secondarySystemBackground))
                                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 8)
                                                            .stroke(active ? Color.pink : Color.gray.opacity(0.3), lineWidth: 1)
                                                    )
                                                Text(item.label)
                                                    .font(.caption2)
                                                    .foregroundColor(active ? .pink : .secondary)
                                            }
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.vertical, 4)
                            }

                            sliderRow("Kích thước chữ", "\(Int(clip.fontSize))pt", Binding(
                                get: { clip.fontSize },
                                set: { v in vm.updateTextClip(id: clip.id) { $0.fontSize = v } }
                            ), 18...110)

                            Picker("Căn lề", selection: Binding(
                                get: { clip.alignment },
                                set: { v in vm.updateTextClip(id: clip.id) { $0.alignment = v } }
                            )) {
                                ForEach(TextAlignOption.allCases) { opt in
                                    Text(opt.rawValue).tag(opt)
                                }
                            }
                            .pickerStyle(.segmented)
                        }

                        // Hiệu ứng chữ động nhanh: Chữ chạy, Chữ gợn sóng...
                        Section(header: Text("Hiệu ứng động (Chữ chạy, Chữ gợn sóng...)")) {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(TextAnimationType.allCases) { anim in
                                        let active = (clip.animationIn == anim)
                                        Button {
                                            vm.updateTextClip(id: clip.id) { c in
                                                c.animationIn = anim
                                                if anim == .marquee || anim == .wave {
                                                    c.animationOut = anim
                                                }
                                            }
                                        } label: {
                                            Text(anim.rawValue)
                                                .font(.caption.weight(.semibold))
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 7)
                                                .background(active ? Color.pink : Color(.tertiarySystemFill))
                                                .foregroundColor(active ? .white : .primary)
                                                .clipShape(Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        }

                        Section(header: Text("Màu sắc, Viền & Bóng đổ")) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Màu chữ").font(.caption).foregroundColor(.secondary)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 10) {
                                        ForEach(colorSwatches, id: \.1) { _, hex in
                                            Circle()
                                                .fill(Color(hexString: hex))
                                                .frame(width: 28, height: 28)
                                                .overlay(
                                                    Circle().stroke(clip.textColorHex == hex ? Color.pink : Color.gray.opacity(0.4), lineWidth: clip.textColorHex == hex ? 3 : 1)
                                                )
                                                .onTapGesture {
                                                    vm.updateTextClip(id: clip.id) { $0.textColorHex = hex }
                                                }
                                        }
                                    }
                                }
                            }

                            VStack(alignment: .leading, spacing: 6) {
                                Text("Màu nền chữ").font(.caption).foregroundColor(.secondary)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(bgSwatches, id: \.1) { name, hex in
                                            let active = clip.backgroundColorHex == hex
                                            Button(name) {
                                                vm.updateTextClip(id: clip.id) { $0.backgroundColorHex = hex }
                                            }
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(active ? Color.pink : Color(.tertiarySystemFill))
                                            .foregroundColor(active ? .white : .primary)
                                            .clipShape(Capsule())
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }

                            Toggle("Viền chữ (Stroke)", isOn: Binding(
                                get: { clip.hasStroke },
                                set: { v in vm.updateTextClip(id: clip.id) { $0.hasStroke = v } }
                            ))

                            Toggle("Bóng đổ (Shadow)", isOn: Binding(
                                get: { clip.hasShadow },
                                set: { v in vm.updateTextClip(id: clip.id) { $0.hasShadow = v } }
                            ))
                        }

                        Section(header: Text("Vị trí, Phóng to & Xoay")) {
                            sliderRow("Vị trí ngang (X)", "\(Int(clip.posX * 100))%", Binding(
                                get: { clip.posX },
                                set: { v in vm.updateTextClip(id: clip.id) { $0.posX = v } }
                            ), 0.05...0.95)

                            sliderRow("Vị trí dọc (Y)", "\(Int(clip.posY * 100))%", Binding(
                                get: { clip.posY },
                                set: { v in vm.updateTextClip(id: clip.id) { $0.posY = v } }
                            ), 0.08...0.92)

                            sliderRow("Tỷ lệ phóng to", String(format: "%.2fx", clip.scale), Binding(
                                get: { clip.scale },
                                set: { v in vm.updateTextClip(id: clip.id) { $0.scale = v } }
                            ), 0.5...2.5)

                            sliderRow("Xoay chữ", "\(Int(clip.rotationDegrees))°", Binding(
                                get: { clip.rotationDegrees },
                                set: { v in vm.updateTextClip(id: clip.id) { $0.rotationDegrees = v } }
                            ), -180...180)
                        }

                        Section(header: Text("Thời gian & Hiệu ứng xuất hiện / biến mất")) {
                            sliderRow("Thời điểm xuất hiện", String(format: "%.1fs", clip.startTime), Binding(
                                get: { clip.startTime },
                                set: { v in vm.updateTextClip(id: clip.id) { $0.startTime = max(0, v) } }
                            ), 0...max(1.0, vm.project.totalDuration))

                            sliderRow("Thời lượng hiển thị", String(format: "%.1fs", clip.duration), Binding(
                                get: { clip.duration },
                                set: { v in vm.updateTextClip(id: clip.id) { $0.duration = max(0.3, v) } }
                            ), 0.3...max(4.0, vm.project.totalDuration))

                            Picker("Hiệu ứng xuất hiện", selection: Binding(
                                get: { clip.animationIn },
                                set: { v in vm.updateTextClip(id: clip.id) { $0.animationIn = v } }
                            )) {
                                ForEach(TextAnimationType.allCases) { a in
                                    Text(a.rawValue).tag(a)
                                }
                            }

                            Picker("Hiệu ứng biến mất", selection: Binding(
                                get: { clip.animationOut },
                                set: { v in vm.updateTextClip(id: clip.id) { $0.animationOut = v } }
                            )) {
                                ForEach(TextAnimationType.allCases) { a in
                                    Text(a.rawValue).tag(a)
                                }
                            }
                        }

                        Section {
                            Button("Xóa lớp chữ này", role: .destructive) {
                                vm.deleteTextClip(id: clip.id)
                                dismiss()
                            }
                        }
                    }
                }
            }
            .navigationTitle("Chỉnh Văn bản")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Xong") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    @ViewBuilder
    private func styleDemoBadge(for style: TextVisualStyle) -> some View {
        switch style {
        case .normal:
            Text("Aa").font(.headline.bold()).foregroundColor(.white)
        case .outlined:
            Text("Aa").font(.headline.bold()).foregroundColor(.yellow)
                .shadow(color: .black, radius: 0, x: 1, y: 1)
                .shadow(color: .black, radius: 0, x: -1, y: -1)
                .shadow(color: .black, radius: 0, x: 1, y: -1)
                .shadow(color: .black, radius: 0, x: -1, y: 1)
        case .embossed:
            Text("Aa").font(.headline.bold()).foregroundColor(.white)
                .shadow(color: .black, radius: 1, x: 2.5, y: 2.5)
        case .extruded3D:
            ZStack {
                Text("Aa").font(.headline.bold()).foregroundColor(.black.opacity(0.75)).offset(x: 3, y: 3)
                Text("Aa").font(.headline.bold()).foregroundColor(.black.opacity(0.75)).offset(x: 2, y: 2)
                Text("Aa").font(.headline.bold()).foregroundColor(.cyan)
            }
        case .neon:
            Text("Aa").font(.headline.bold()).foregroundColor(.pink)
                .shadow(color: .pink, radius: 6)
                .shadow(color: .pink, radius: 10)
        case .badge:
            Text("Aa").font(.subheadline.bold()).foregroundColor(.white)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Color.pink)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    private func sliderRow(_ title: String, _ text: String, _ binding: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(text).font(.caption.monospacedDigit()).foregroundColor(.secondary)
            }
            Slider(value: binding, in: range)
        }
    }
}
