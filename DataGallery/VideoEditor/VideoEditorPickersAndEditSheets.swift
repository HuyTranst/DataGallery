import SwiftUI
import PhotosUI

// MARK: - 1. Bộ chọn nhiều Ảnh & Video trực tiếp từ Album (có sắp xếp thứ tự + thêm từ Bộ sưu tập iPhone)

struct AlbumMediaMultiPickerSheet: View {
    @EnvironmentObject private var dataManager: DataManager
    @Environment(\.dismiss) private var dismiss

    var title: String = "Chọn Ảnh & Video"
    var singleSelect: Bool = false
    var initialAlbumFilter: String? = nil
    var onConfirm: ([MediaItem]) -> Void

    @State private var selectedAlbumFilter: String = "__ALL__"
    @State private var selectedItems: [MediaItem] = []
    @State private var previewMediaItem: MediaItem? = nil
    @State private var showingDevicePicker: Bool = false
    @State private var isImportingDevice: Bool = false

    private let gridColumns = [
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4)
    ]

    private var filteredItems: [MediaItem] {
        if selectedAlbumFilter == "__ALL__" {
            return dataManager.allItems
        } else if selectedAlbumFilter == "__UNCATEGORIZED__" {
            return dataManager.uncategorizedItems
        } else if let album = dataManager.albums.first(where: { $0.name == selectedAlbumFilter }) {
            return dataManager.items(for: album)
        }
        return dataManager.allItems
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                // Bộ lọc Album ngang
                albumFilterBar

                // Lưới ảnh & video trong Album
                if filteredItems.isEmpty {
                    VStack(spacing: 12) {
                        Spacer()
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 44))
                            .foregroundColor(.secondary)
                        Text("Không có ảnh hoặc video trong mục này")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        Button {
                            showingDevicePicker = true
                        } label: {
                            Label("Nhập từ Bộ sưu tập iPhone", systemImage: "plus.circle.fill")
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(.borderedProminent)
                        Spacer()
                    }
                } else {
                    ScrollView {
                        LazyVGrid(columns: gridColumns, spacing: 4) {
                            ForEach(filteredItems) { item in
                                let selIndex = selectedItems.firstIndex(where: { $0.url == item.url })
                                ZStack(alignment: .topTrailing) {
                                    ThumbnailCellView(
                                        item: item,
                                        isSelecting: false,
                                        isSelected: false
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 4)
                                            .stroke(selIndex != nil ? Color.pink : Color.clear, lineWidth: 3)
                                    )

                                    if let idx = selIndex {
                                        Text("\(idx + 1)")
                                            .font(.caption.bold())
                                            .foregroundColor(.white)
                                            .frame(width: 24, height: 24)
                                            .background(Color.pink)
                                            .clipShape(Circle())
                                            .padding(6)
                                    } else {
                                        Circle()
                                            .stroke(Color.white.opacity(0.85), lineWidth: 1.5)
                                            .background(Circle().fill(Color.black.opacity(0.25)))
                                            .frame(width: 22, height: 22)
                                            .padding(6)
                                    }
                                }
                                .overlay(alignment: .bottomLeading) {
                                    if item.type == .video {
                                        Button {
                                            previewMediaItem = item
                                        } label: {
                                            Image(systemName: "play.circle.fill")
                                                .font(.title3)
                                                .foregroundColor(.white)
                                                .background(Color.black.opacity(0.45).clipShape(Circle()))
                                                .padding(6)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    toggleSelection(item)
                                }
                            }
                        }
                        .padding(6)
                    }
                }

                // Dải Thumbnail đã chọn ở dưới cùng (cho phép đổi thứ tự trái/phải và xóa nhanh)
                if !selectedItems.isEmpty {
                    selectedStripBar
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Hủy") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 12) {
                        Button {
                            showingDevicePicker = true
                        } label: {
                            Image(systemName: "photo.badge.plus")
                        }

                        Button {
                            onConfirm(selectedItems)
                            dismiss()
                        } label: {
                            Text(singleSelect ? "Chọn" : "Thêm (\(selectedItems.count))")
                                .fontWeight(.semibold)
                        }
                        .disabled(selectedItems.isEmpty)
                    }
                }
            }
            .overlay {
                if isImportingDevice {
                    ZStack {
                        Color.black.opacity(0.4).ignoresSafeArea()
                        VStack(spacing: 10) {
                            ProgressView()
                            Text("Đang nhập từ Bộ sưu tập iPhone...")
                                .font(.subheadline)
                        }
                        .padding(20)
                        .background(.ultraThickMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
            .sheet(isPresented: $showingDevicePicker) {
                MediaPicker { results in
                    guard !results.isEmpty else { return }
                    isImportingDevice = true
                    Task {
                        let beforeSet = Set(dataManager.allItems.map(\.url))
                        let targetAlbum = dataManager.albums.first(where: { $0.name == selectedAlbumFilter })
                        _ = await dataManager.importFromPickerResults(results, into: targetAlbum)
                        let newlyAdded = dataManager.allItems.filter { !beforeSet.contains($0.url) }
                        if singleSelect, let first = newlyAdded.first {
                            selectedItems = [first]
                        } else {
                            selectedItems.append(contentsOf: newlyAdded)
                        }
                        isImportingDevice = false
                    }
                }
            }
            .fullScreenCover(item: $previewMediaItem) { item in
                MediaViewerView(items: [item], initialIndex: 0)
                    .environmentObject(dataManager)
            }
            .onAppear {
                if let initFilter = initialAlbumFilter, !initFilter.isEmpty {
                    selectedAlbumFilter = initFilter
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var albumFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip(title: "Tất cả (\(dataManager.allItems.count))", tag: "__ALL__")
                filterChip(title: "Chưa phân loại (\(dataManager.uncategorizedItems.count))", tag: "__UNCATEGORIZED__")
                ForEach(dataManager.albums) { album in
                    filterChip(title: "\(album.name) (\(album.itemCount))", tag: album.name)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(Color(.secondarySystemBackground))
    }

    private func filterChip(title: String, tag: String) -> some View {
        let active = selectedAlbumFilter == tag
        return Button {
            selectedAlbumFilter = tag
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundColor(active ? .white : .primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(active ? Color.pink : Color(.tertiarySystemBackground))
                .clipShape(Capsule())
        }
    }

    private var selectedStripBar: some View {
        VStack(spacing: 6) {
            Divider()
            HStack {
                Text("Thứ tự ghép (\(selectedItems.count) mục) — chạm ◀ ▶ để đổi vị trí")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                if !singleSelect {
                    Button("Bỏ hết") { selectedItems.removeAll() }
                        .font(.caption)
                        .foregroundColor(.red)
                }
            }
            .padding(.horizontal, 12)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(selectedItems.enumerated()), id: \.element.id) { idx, item in
                        VStack(spacing: 4) {
                            ZStack(alignment: .topTrailing) {
                                SmallMediaThumb(url: item.url, isVideo: item.type == .video)
                                    .frame(width: 58, height: 58)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))

                                Button {
                                    selectedItems.remove(at: idx)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption)
                                        .foregroundColor(.white)
                                        .background(Color.black.opacity(0.6).clipShape(Circle()))
                                }
                                .offset(x: 4, y: -4)
                            }

                            if !singleSelect {
                                HStack(spacing: 8) {
                                    Button {
                                        if idx > 0 { selectedItems.swapAt(idx, idx - 1) }
                                    } label: {
                                        Image(systemName: "chevron.left.circle.fill")
                                            .font(.caption2)
                                    }
                                    .disabled(idx == 0)

                                    Text("\(idx + 1)")
                                        .font(.caption2.bold())

                                    Button {
                                        if idx < selectedItems.count - 1 { selectedItems.swapAt(idx, idx + 1) }
                                    } label: {
                                        Image(systemName: "chevron.right.circle.fill")
                                            .font(.caption2)
                                    }
                                    .disabled(idx == selectedItems.count - 1)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }
        }
        .background(Color(.systemBackground))
    }

    private func toggleSelection(_ item: MediaItem) {
        if singleSelect {
            selectedItems = [item]
            return
        }
        if let idx = selectedItems.firstIndex(where: { $0.url == item.url }) {
            selectedItems.remove(at: idx)
        } else {
            selectedItems.append(item)
        }
    }
}

private struct SmallMediaThumb: View {
    let url: URL
    let isVideo: Bool
    @State private var img: UIImage?

    var body: some View {
        ZStack {
            if let img = img {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.gray.opacity(0.3)
                Image(systemName: isVideo ? "video.fill" : "photo")
                    .foregroundColor(.white.opacity(0.6))
            }
        }
        .onAppear {
            if img == nil {
                Task {
                    let media = MediaItem(url: url, name: url.lastPathComponent, type: isVideo ? .video : .image, createdAt: Date(), albumName: nil)
                    img = await ThumbnailCache.shared.loadThumbnail(for: media, targetSize: 120).0
                }
            }
        }
    }
}

// MARK: - 2. Sheet Sửa đoạn Video/Ảnh (Split, Trim, Ripple Delete, Reverse, Copy/Paste, Duplicate, Thay tệp, Zoom/Vị trí, Sắp xếp)

struct ClipEditToolSheet: View {
    @ObservedObject var vm: VideoEditorViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var showingReplacePicker = false
    @State private var showingReorderClips = false

    private var clip: VideoTimelineClip? { vm.selectedVideoClip }

    var body: some View {
        NavigationView {
            Form {
                if let clip = clip {
                    Section(header: Text("Đoạn đang chọn: \(clip.displayName)")) {
                        // Hàng nút thao tác nhanh
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                quickActionButton("Cắt (Split)", icon: "scissors", color: .pink) {
                                    vm.splitSelectedVideoClipAtPlayhead()
                                }
                                quickActionButton("Nhân bản", icon: "plus.square.on.square", color: .blue) {
                                    vm.duplicateSelectedVideoClip()
                                }
                                quickActionButton("Sao chép", icon: "doc.on.doc", color: .indigo) {
                                    vm.copySelectedVideoClip()
                                }
                                quickActionButton("Dán đoạn", icon: "doc.on.clipboard", color: .teal) {
                                    vm.pasteVideoClip()
                                }
                                quickActionButton("Thay tệp", icon: "arrow.triangle.2.circlepath", color: .orange) {
                                    showingReplacePicker = true
                                }
                                quickActionButton("Xóa đoạn", icon: "trash", color: .red) {
                                    vm.deleteSelectedVideoClip()
                                    dismiss()
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }

                    // Cắt đầu & cuối (Trim) hoặc Thời lượng ảnh
                    Section(header: Text(clip.mediaKind == .image ? "Thời lượng hiển thị ảnh" : "Cắt đầu & cuối (Trim)")) {
                        if clip.mediaKind == .image {
                            VStack(alignment: .leading) {
                                HStack {
                                    Text("Thời lượng ảnh")
                                    Spacer()
                                    Text(String(format: "%.1f giây", clip.trimEnd))
                                        .foregroundColor(.secondary)
                                }
                                Slider(
                                    value: Binding(
                                        get: { clip.trimEnd },
                                        set: { val in
                                            vm.updateSelectedVideoClip { c in
                                                c.trimStart = 0
                                                c.trimEnd = max(0.5, val)
                                            }
                                        }
                                    ),
                                    in: 0.5...15.0,
                                    step: 0.1
                                )
                            }
                        } else {
                            VStack(alignment: .leading) {
                                HStack {
                                    Text("Điểm bắt đầu")
                                    Spacer()
                                    Text(String(format: "%.2fs", clip.trimStart))
                                        .foregroundColor(.secondary)
                                }
                                Slider(
                                    value: Binding(
                                        get: { clip.trimStart },
                                        set: { val in
                                            vm.updateSelectedVideoClip { c in
                                                c.trimStart = min(val, max(0, c.trimEnd - 0.2))
                                            }
                                        }
                                    ),
                                    in: 0...max(0.2, clip.sourceDuration - 0.2),
                                    step: 0.05
                                )
                            }

                            VStack(alignment: .leading) {
                                HStack {
                                    Text("Điểm kết thúc")
                                    Spacer()
                                    Text(String(format: "%.2fs / %.2fs", clip.trimEnd, clip.sourceDuration))
                                        .foregroundColor(.secondary)
                                }
                                Slider(
                                    value: Binding(
                                        get: { clip.trimEnd },
                                        set: { val in
                                            vm.updateSelectedVideoClip { c in
                                                c.trimEnd = max(val, min(c.sourceDuration, c.trimStart + 0.2))
                                            }
                                        }
                                    ),
                                    in: 0.2...max(0.3, clip.sourceDuration),
                                    step: 0.05
                                )
                            }
                        }
                    }

                    // Đảo ngược (Reverse) cho Video
                    if clip.mediaKind == .video {
                        Section(header: Text("Đảo ngược video (Reverse)")) {
                            Button {
                                vm.toggleReverseSelectedVideoClip()
                            } label: {
                                HStack {
                                    Image(systemName: "backward.frame.fill")
                                        .foregroundColor(.purple)
                                    Text(clip.isReversed ? "Tắt đảo ngược đoạn này" : "Đảo ngược đoạn video này")
                                    Spacer()
                                    if vm.isProcessingReverse {
                                        ProgressView()
                                    } else if clip.isReversed {
                                        Text("Đang bật")
                                            .font(.caption.bold())
                                            .foregroundColor(.purple)
                                    }
                                }
                            }
                            .disabled(vm.isProcessingReverse)
                        }
                    }

                    // Biến đổi hình ảnh: Zoom, Vị trí, Xoay, Lật
                    Section(header: Text("Thu phóng, Vị trí & Xoay")) {
                        HStack(spacing: 12) {
                            Button {
                                vm.updateSelectedVideoClip { c in
                                    c.rotationDegrees = (c.rotationDegrees + 90) % 360
                                }
                            } label: {
                                Label("Xoay 90° (\(clip.rotationDegrees)°)", systemImage: "rotate.right")
                            }
                            .buttonStyle(.bordered)

                            Button {
                                vm.updateSelectedVideoClip { $0.flipHorizontal.toggle() }
                            } label: {
                                Label("Lật ngang", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                            }
                            .buttonStyle(.bordered)
                            .tint(clip.flipHorizontal ? .pink : .secondary)

                            Button {
                                vm.updateSelectedVideoClip { $0.flipVertical.toggle() }
                            } label: {
                                Label("Lật dọc", systemImage: "arrow.up.and.down.righttriangle.up.righttriangle.down")
                            }
                            .buttonStyle(.bordered)
                            .tint(clip.flipVertical ? .pink : .secondary)
                        }

                        sliderRow(title: "Phóng to / Thu nhỏ", valueText: String(format: "%.2fx", clip.zoom), value: Binding(
                            get: { clip.zoom },
                            set: { val in vm.updateSelectedVideoClip { $0.zoom = val } }
                        ), range: 0.5...3.0)

                        sliderRow(title: "Dịch ngang (X)", valueText: String(format: "%.0f%%", clip.offsetX * 100), value: Binding(
                            get: { clip.offsetX },
                            set: { val in vm.updateSelectedVideoClip { $0.offsetX = val } }
                        ), range: -0.5...0.5)

                        sliderRow(title: "Dịch dọc (Y)", valueText: String(format: "%.0f%%", clip.offsetY * 100), value: Binding(
                            get: { clip.offsetY },
                            set: { val in vm.updateSelectedVideoClip { $0.offsetY = val } }
                        ), range: -0.5...0.5)
                    }

                    // Sắp xếp lại thứ tự các đoạn trên Track 1
                    if vm.project.videoClips.count > 1 {
                        Section(header: Text("Sắp xếp thứ tự các đoạn")) {
                            Button {
                                showingReorderClips = true
                            } label: {
                                Label("Kéo thả đổi thứ tự \(vm.project.videoClips.count) đoạn", systemImage: "arrow.up.arrow.down")
                            }
                        }
                    }
                } else {
                    Text("Hãy thêm ảnh hoặc video vào Timeline trước.")
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("Sửa đoạn")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Xong") { dismiss() }
                }
            }
            .sheet(isPresented: $showingReplacePicker) {
                AlbumMediaMultiPickerSheet(title: "Chọn tệp thay thế", singleSelect: true) { items in
                    if let first = items.first {
                        vm.replaceSelectedVideoClip(with: first)
                    }
                }
                .environmentObject(DataManager.shared)
            }
            .sheet(isPresented: $showingReorderClips) {
                ReorderTimelineClipsSheet(vm: vm)
            }
        }
        .navigationViewStyle(.stack)
    }

    private func quickActionButton(_ title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
                    .background(color)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                Text(title)
                    .font(.caption2)
                    .foregroundColor(.primary)
            }
            .frame(width: 66)
        }
        .buttonStyle(.plain)
    }

    private func sliderRow(title: String, valueText: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(valueText).foregroundColor(.secondary).font(.caption.monospacedDigit())
            }
            Slider(value: value, in: range)
        }
    }
}

private struct ReorderTimelineClipsSheet: View {
    @ObservedObject var vm: VideoEditorViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            List {
                ForEach(vm.project.videoClips) { clip in
                    HStack(spacing: 12) {
                        Image(systemName: clip.mediaKind == .video ? "video.fill" : "photo.fill")
                            .foregroundColor(.pink)
                        VStack(alignment: .leading) {
                            Text(clip.displayName).font(.subheadline).lineLimit(1)
                            Text(String(format: "%.1fs • %.2gx", clip.effectiveDuration, clip.speed))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .onMove { source, destination in
                    vm.moveVideoClip(from: source, to: destination)
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Đổi thứ tự đoạn")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Xong") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

// MARK: - 3. Sheet Tốc độ Video (0.25x .. 8x + tùy chỉnh)

struct SpeedToolSheet: View {
    @ObservedObject var vm: VideoEditorViewModel
    @Environment(\.dismiss) private var dismiss

    private let presets: [Double] = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0, 4.0, 8.0]

    var body: some View {
        NavigationView {
            Form {
                if let clip = vm.selectedVideoClip {
                    if clip.mediaKind == .image {
                        Section {
                            Text("Đoạn đang chọn là Ảnh tĩnh. Bạn hãy chỉnh thời lượng hiển thị trong mục Sửa.")
                                .foregroundColor(.secondary)
                        }
                    } else {
                        Section(header: Text("Tốc độ hiện tại: \(String(format: "%.2gx", clip.speed))")) {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                                ForEach(presets, id: \.self) { sp in
                                    let active = abs(clip.speed - sp) < 0.01
                                    Button {
                                        vm.updateSelectedVideoClip { $0.speed = sp }
                                    } label: {
                                        Text("\(String(format: "%g", sp))x")
                                            .font(.caption.weight(.semibold))
                                            .foregroundColor(active ? .white : .primary)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 10)
                                            .background(active ? Color.pink : Color(.tertiarySystemFill))
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 6)

                            VStack(alignment: .leading) {
                                HStack {
                                    Text("Tốc độ tùy chỉnh")
                                    Spacer()
                                    Text(String(format: "%.2fx", clip.speed))
                                        .foregroundColor(.secondary)
                                }
                                Slider(
                                    value: Binding(
                                        get: { clip.speed },
                                        set: { val in vm.updateSelectedVideoClip { $0.speed = val } }
                                    ),
                                    in: 0.25...8.0,
                                    step: 0.05
                                )
                            }
                        }

                        Section {
                            Text("Thời lượng sau khi đổi tốc độ: \(String(format: "%.2f giây", clip.effectiveDuration))")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Tốc độ phát")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Xong") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

// MARK: - 4. Sheet Bộ lọc màu & Độ sáng / Tương phản / Bão hòa / Nhiệt độ / Độ nét / Opacity

struct ColorFilterToolSheet: View {
    @ObservedObject var vm: VideoEditorViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            Form {
                if let clip = vm.selectedVideoClip {
                    Section(header: Text("Chỉnh màu cho đoạn: \(clip.displayName)")) {
                        filterSlider("Độ sáng", valText: String(format: "%+.2f", clip.brightness), binding: Binding(
                            get: { clip.brightness },
                            set: { v in vm.updateSelectedVideoClip { $0.brightness = v } }
                        ), range: -0.5...0.5)

                        filterSlider("Tương phản", valText: String(format: "%.2f", clip.contrast), binding: Binding(
                            get: { clip.contrast },
                            set: { v in vm.updateSelectedVideoClip { $0.contrast = v } }
                        ), range: 0.5...1.8)

                        filterSlider("Độ bão hòa", valText: String(format: "%.2f", clip.saturation), binding: Binding(
                            get: { clip.saturation },
                            set: { v in vm.updateSelectedVideoClip { $0.saturation = v } }
                        ), range: 0.0...2.0)

                        filterSlider("Nhiệt độ màu", valText: String(format: "%+.2f", clip.temperature), binding: Binding(
                            get: { clip.temperature },
                            set: { v in vm.updateSelectedVideoClip { $0.temperature = v } }
                        ), range: -1.0...1.0)

                        filterSlider("Độ nét", valText: String(format: "%.2f", clip.sharpness), binding: Binding(
                            get: { clip.sharpness },
                            set: { v in vm.updateSelectedVideoClip { $0.sharpness = v } }
                        ), range: 0.0...2.0)

                        filterSlider("Độ mờ đục (Opacity)", valText: "\(Int(clip.opacity * 100))%", binding: Binding(
                            get: { clip.opacity },
                            set: { v in vm.updateSelectedVideoClip { $0.opacity = v } }
                        ), range: 0.05...1.0)
                    }

                    Section {
                        Button("Đặt lại bộ lọc về mặc định", role: .destructive) {
                            vm.updateSelectedVideoClip { c in
                                c.brightness = 0.0
                                c.contrast = 1.0
                                c.saturation = 1.0
                                c.temperature = 0.0
                                c.sharpness = 0.0
                                c.opacity = 1.0
                            }
                        }
                    }
                }
            }
            .navigationTitle("Bộ lọc màu")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Xong") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func filterSlider(_ title: String, valText: String, binding: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(valText).font(.caption.monospacedDigit()).foregroundColor(.secondary)
            }
            Slider(value: binding, in: range)
        }
    }
}

// MARK: - 5. Sheet Crop & Xoay / Lật

struct ClipCropToolSheet: View {
    @ObservedObject var vm: VideoEditorViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            Form {
                if let clip = vm.selectedVideoClip {
                    Section(header: Text("Cắt viền khung hình (Crop)")) {
                        cropSlider("Cắt cạnh trên", val: Binding(
                            get: { clip.cropTop },
                            set: { v in vm.updateSelectedVideoClip { $0.cropTop = min(v, 0.45) } }
                        ))
                        cropSlider("Cắt cạnh dưới", val: Binding(
                            get: { clip.cropBottom },
                            set: { v in vm.updateSelectedVideoClip { $0.cropBottom = min(v, 0.45) } }
                        ))
                        cropSlider("Cắt cạnh trái", val: Binding(
                            get: { clip.cropLeft },
                            set: { v in vm.updateSelectedVideoClip { $0.cropLeft = min(v, 0.45) } }
                        ))
                        cropSlider("Cắt cạnh phải", val: Binding(
                            get: { clip.cropRight },
                            set: { v in vm.updateSelectedVideoClip { $0.cropRight = min(v, 0.45) } }
                        ))
                    }

                    Section(header: Text("Xoay & Lật")) {
                        Button("Xoay 90° (Hiện tại: \(clip.rotationDegrees)°)") {
                            vm.updateSelectedVideoClip { $0.rotationDegrees = ($0.rotationDegrees + 90) % 360 }
                        }
                        Toggle("Lật ngang (Flip Horizontal)", isOn: Binding(
                            get: { clip.flipHorizontal },
                            set: { v in vm.updateSelectedVideoClip { $0.flipHorizontal = v } }
                        ))
                        Toggle("Lật dọc (Flip Vertical)", isOn: Binding(
                            get: { clip.flipVertical },
                            set: { v in vm.updateSelectedVideoClip { $0.flipVertical = v } }
                        ))
                    }

                    Section {
                        Button("Đặt lại Crop & Xoay", role: .destructive) {
                            vm.updateSelectedVideoClip { c in
                                c.cropTop = 0; c.cropBottom = 0; c.cropLeft = 0; c.cropRight = 0
                                c.rotationDegrees = 0; c.flipHorizontal = false; c.flipVertical = false
                            }
                        }
                    }
                }
            }
            .navigationTitle("Crop & Xoay")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Xong") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func cropSlider(_ title: String, val: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text("\(Int(val.wrappedValue * 100))%").font(.caption).foregroundColor(.secondary)
            }
            Slider(value: val, in: 0...0.45)
        }
    }
}

// MARK: - 6. Sheet Âm lượng Video gốc (toàn dự án & từng đoạn)

struct ClipVolumeToolSheet: View {
    @ObservedObject var vm: VideoEditorViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Âm thanh gốc toàn dự án")) {
                    Toggle("Tắt hoàn toàn âm thanh gốc của mọi video", isOn: Binding(
                        get: { vm.project.muteAllOriginalAudio },
                        set: { v in vm.commitMutation { $0.muteAllOriginalAudio = v } }
                    ))
                }

                if let clip = vm.selectedVideoClip, clip.mediaKind == .video {
                    Section(header: Text("Âm lượng riêng của đoạn: \(clip.displayName)")) {
                        Toggle("Tắt tiếng riêng đoạn này", isOn: Binding(
                            get: { clip.isMuted },
                            set: { v in vm.updateSelectedVideoClip { $0.isMuted = v } }
                        ))

                        VStack(alignment: .leading) {
                            HStack {
                                Text("Âm lượng đoạn")
                                Spacer()
                                Text("\(Int(clip.volume * 100))%").foregroundColor(.secondary)
                            }
                            Slider(
                                value: Binding(
                                    get: { clip.volume },
                                    set: { v in vm.updateSelectedVideoClip { $0.volume = v } }
                                ),
                                in: 0...1.5
                            )
                        }
                        .disabled(clip.isMuted || vm.project.muteAllOriginalAudio)
                    }
                }
            }
            .navigationTitle("Âm lượng")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Xong") { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}
