import SwiftUI

enum AlbumSortOption: String, CaseIterable, Identifiable {
    case custom = "custom"
    case nameAsc = "name_asc"
    case nameDesc = "name_desc"
    case countDesc = "count_desc"
    case countAsc = "count_asc"
    case newest = "newest"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .custom: return "Tự sắp xếp (Thủ công)"
        case .nameAsc: return "Tên (A → Z)"
        case .nameDesc: return "Tên (Z → A)"
        case .countDesc: return "Nhiều mục nhất"
        case .countAsc: return "Ít mục nhất"
        case .newest: return "Mới cập nhật gần đây"
        }
    }
}

/// Màn hình quản lý danh sách Album trong thư mục `data`, canh đều lưới 2 cột x 3 hàng vuông gọn
/// Hỗ trợ Ghim album lên đầu và Sắp xếp album theo nhiều chế độ hoặc kéo thả thủ công.
struct AlbumsView: View {
    @EnvironmentObject private var dataManager: DataManager

    @AppStorage("albumSortOption") private var sortOptionRaw: String = AlbumSortOption.nameAsc.rawValue
    @AppStorage("pinnedAlbumNamesData") private var pinnedAlbumNamesData: Data = Data()
    @AppStorage("customAlbumOrderData") private var customAlbumOrderData: Data = Data()

    @State private var showingCreateAlert = false
    @State private var newAlbumName = ""
    @State private var showingSettings = false
    @State private var showingWiFiTransfer = false
    @State private var showingVideoEditor = false
    @State private var showingReorderSheet = false

    @State private var albumToRename: AlbumItem?
    @State private var renameText = ""

    @State private var albumToDelete: AlbumItem?
    @State private var albumToConvertPNG: AlbumItem?
    @State private var exportedZipURL: URL?
    @State private var isExporting: Bool = false
    @State private var isConvertingPNG: Bool = false
    @State private var convertResultMessage: String?

    private let horizontalPadding: CGFloat = 16
    private let columnSpacing: CGFloat = 14
    private let rowSpacing: CGFloat = 14

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    private var sortOption: AlbumSortOption {
        AlbumSortOption(rawValue: sortOptionRaw) ?? .nameAsc
    }

    private var pinnedNames: [String] {
        (try? JSONDecoder().decode([String].self, from: pinnedAlbumNamesData)) ?? []
    }

    private var customOrderNames: [String] {
        (try? JSONDecoder().decode([String].self, from: customAlbumOrderData)) ?? []
    }

    private var sortedAlbums: [AlbumItem] {
        let pinnedSet = Set(pinnedNames)
        let option = sortOption
        let customOrder = customOrderNames

        let baseSorted: [AlbumItem]
        switch option {
        case .nameAsc:
            baseSorted = dataManager.albums.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        case .nameDesc:
            baseSorted = dataManager.albums.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedDescending
            }
        case .countDesc:
            baseSorted = dataManager.albums.sorted { $0.itemCount > $1.itemCount }
        case .countAsc:
            baseSorted = dataManager.albums.sorted { $0.itemCount < $1.itemCount }
        case .newest:
            baseSorted = dataManager.albums.sorted {
                ($0.coverItem?.createdAt ?? .distantPast) > ($1.coverItem?.createdAt ?? .distantPast)
            }
        case .custom:
            baseSorted = dataManager.albums.sorted { a, b in
                let ia = customOrder.firstIndex(of: a.name) ?? Int.max
                let ib = customOrder.firstIndex(of: b.name) ?? Int.max
                if ia != ib { return ia < ib }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
        }

        // Album đã ghim luôn nằm phía trên
        let pinnedAlbums = baseSorted.filter { pinnedSet.contains($0.name) }
        let unpinnedAlbums = baseSorted.filter { !pinnedSet.contains($0.name) }
        return pinnedAlbums + unpinnedAlbums
    }

    var body: some View {
        GeometryReader { geo in
            let maxCellWidth = (geo.size.width - horizontalPadding * 2 - columnSpacing) / 2
            let textAreaHeight: CGFloat = 42
            let maxImageHeight = (geo.size.height - horizontalPadding * 2 - rowSpacing * 2) / 3 - textAreaHeight
            let squareSize = max(90, floor(min(maxCellWidth, maxImageHeight)))
            let pinnedSet = Set(pinnedNames)

            ScrollView {
                LazyVGrid(columns: columns, spacing: rowSpacing) {
                    // Các Album đã ghim và các Album của người dùng nằm lên trên hoặc ngay sau 2 mục mặc định
                    // Nếu có album được ghim, đưa các album ghim lên đầu tiên luôn theo đúng yêu cầu "ghim album lên phía trên"
                    let allSorted = sortedAlbums
                    let pinnedTop = allSorted.filter { pinnedSet.contains($0.name) }
                    let normalAlbums = allSorted.filter { !pinnedSet.contains($0.name) }

                    ForEach(pinnedTop) { album in
                        albumNavigationCard(album: album, squareSize: squareSize, isPinned: true)
                    }

                    // Mục Tất cả
                    NavigationLink {
                        GalleryGridView(album: nil)
                    } label: {
                        AlbumCardView(
                            title: "Tất cả",
                            count: dataManager.allItems.count,
                            coverItem: dataManager.allItems.first,
                            systemIcon: "photo.stack",
                            squareSize: squareSize,
                            isPinned: false
                        )
                    }
                    .buttonStyle(.plain)

                    // Mục Chưa phân loại (nằm ở gốc data/)
                    NavigationLink {
                        GalleryGridView(album: nil, onlyUncategorized: true)
                    } label: {
                        AlbumCardView(
                            title: "Chưa phân loại",
                            count: dataManager.uncategorizedItems.count,
                            coverItem: dataManager.uncategorizedItems.first,
                            systemIcon: "tray",
                            squareSize: squareSize,
                            isPinned: false
                        )
                    }
                    .buttonStyle(.plain)

                    // Các Album còn lại
                    ForEach(normalAlbums) { album in
                        albumNavigationCard(album: album, squareSize: squareSize, isPinned: false)
                    }
                }
                .padding(horizontalPadding)
            }
        }
        .navigationTitle("Album")
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Menu {
                    Picker("Sắp xếp Album", selection: $sortOptionRaw) {
                        ForEach(AlbumSortOption.allCases) { opt in
                            Text(opt.title).tag(opt.rawValue)
                        }
                    }

                    if !dataManager.albums.isEmpty {
                        Divider()
                        Button {
                            showingReorderSheet = true
                        } label: {
                            Label("Kéo thả sắp xếp thứ tự...", systemImage: "arrow.up.arrow.down.circle")
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }

                Button {
                    newAlbumName = ""
                    showingCreateAlert = true
                } label: {
                    Image(systemName: "plus")
                }

                Button {
                    showingVideoEditor = true
                } label: {
                    Image(systemName: "film.stack")
                }

                Button {
                    showingWiFiTransfer = true
                } label: {
                    Image(systemName: "wifi")
                }

                Button {
                    showingSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
            }
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView()
                .environmentObject(dataManager)
        }
        .sheet(isPresented: $showingWiFiTransfer) {
            WiFiTransferView()
                .environmentObject(dataManager)
        }
        .fullScreenCover(isPresented: $showingVideoEditor) {
            VideoEditorHubView()
                .environmentObject(dataManager)
        }
        .sheet(isPresented: $showingReorderSheet) {
            ReorderAlbumsSheet(
                albums: sortedAlbums,
                onSaveOrder: { orderedNames in
                    if let encoded = try? JSONEncoder().encode(orderedNames) {
                        customAlbumOrderData = encoded
                        sortOptionRaw = AlbumSortOption.custom.rawValue
                    }
                }
            )
        }
        .sheet(isPresented: Binding(
            get: { exportedZipURL != nil },
            set: { if !$0 { exportedZipURL = nil } }
        )) {
            if let zipURL = exportedZipURL {
                ShareSheet(items: [zipURL])
            }
        }
        .overlay {
            if isExporting || isConvertingPNG {
                ZStack {
                    Color.black.opacity(0.35).ignoresSafeArea()
                    VStack(spacing: 10) {
                        ProgressView()
                        Text(isConvertingPNG ? "Đang chuyển PNG sang JPG..." : "Đang nén Album thành .zip...")
                            .font(.subheadline.weight(.medium))
                    }
                    .padding(20)
                    .background(.ultraThickMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }
            }
        }
        .alert("Tạo Album mới", isPresented: $showingCreateAlert) {
            TextField("Tên album", text: $newAlbumName)
            Button("Hủy", role: .cancel) {}
            Button("Tạo") {
                dataManager.createAlbum(name: newAlbumName)
            }
        } message: {
            Text("Album sẽ được tạo thành thư mục con trong Documents/data.")
        }
        .alert("Đổi tên Album", isPresented: Binding(
            get: { albumToRename != nil },
            set: { if !$0 { albumToRename = nil } }
        )) {
            TextField("Tên album mới", text: $renameText)
            Button("Hủy", role: .cancel) { albumToRename = nil }
            Button("Lưu") {
                if let album = albumToRename {
                    let oldName = album.name
                    dataManager.renameAlbum(album, to: renameText)
                    updatePinnedAndOrderOnRename(oldName: oldName, newName: renameText.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                albumToRename = nil
            }
        }
        .confirmationDialog(
            "Xóa Album \"\(albumToDelete?.name ?? "")\"?",
            isPresented: Binding(
                get: { albumToDelete != nil },
                set: { if !$0 { albumToDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Xóa Album và toàn bộ tệp bên trong", role: .destructive) {
                if let album = albumToDelete {
                    removeAlbumFromPinnedAndOrder(name: album.name)
                    dataManager.deleteAlbum(album)
                }
                albumToDelete = nil
            }
            Button("Hủy", role: .cancel) { albumToDelete = nil }
        } message: {
            Text("Mọi ảnh và video nằm trong album này sẽ bị xóa khỏi thư mục data.")
        }
        .confirmationDialog(
            "Chuyển tất cả PNG sang JPG?",
            isPresented: Binding(
                get: { albumToConvertPNG != nil },
                set: { if !$0 { albumToConvertPNG = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Chuyển sang JPG và xóa file PNG gốc", role: .destructive) {
                if let album = albumToConvertPNG {
                    isConvertingPNG = true
                    Task {
                        let count = await dataManager.convertAllPNGToJPG(in: album)
                        isConvertingPNG = false
                        convertResultMessage = count > 0
                            ? "Đã chuyển \(count) ảnh PNG sang JPG và xóa file PNG gốc."
                            : "Không có ảnh PNG nào trong album \"\(album.name)\"."
                    }
                }
                albumToConvertPNG = nil
            }
            Button("Hủy", role: .cancel) { albumToConvertPNG = nil }
        } message: {
            Text("Tất cả tệp .png trong album \"\(albumToConvertPNG?.name ?? "")\" sẽ được chuyển thành .jpg và xóa tệp .png gốc.")
        }
        .alert("Chuyển đổi hoàn tất", isPresented: Binding(
            get: { convertResultMessage != nil },
            set: { if !$0 { convertResultMessage = nil } }
        )) {
            Button("OK", role: .cancel) { convertResultMessage = nil }
        } message: {
            Text(convertResultMessage ?? "")
        }
    }

    @ViewBuilder
    private func albumNavigationCard(album: AlbumItem, squareSize: CGFloat, isPinned: Bool) -> some View {
        NavigationLink {
            GalleryGridView(album: album)
        } label: {
            AlbumCardView(
                title: album.name,
                count: album.itemCount,
                coverItem: album.coverItem,
                systemIcon: "folder.fill",
                squareSize: squareSize,
                isPinned: isPinned
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                togglePin(albumName: album.name)
            } label: {
                Label(
                    isPinned ? "Bỏ ghim khỏi đầu" : "Ghim lên phía trên",
                    systemImage: isPinned ? "pin.slash" : "pin.fill"
                )
            }

            Button {
                isExporting = true
                Task {
                    let zipURL = await dataManager.exportAlbumAsZip(album)
                    isExporting = false
                    if let zipURL {
                        exportedZipURL = zipURL
                    }
                }
            } label: {
                Label("Export (.zip)", systemImage: "square.and.arrow.up")
            }

            Button {
                albumToConvertPNG = album
            } label: {
                Label("Chuyển PNG → JPG (Xóa PNG)", systemImage: "photo.on.rectangle")
            }

            Button {
                albumToRename = album
                renameText = album.name
            } label: {
                Label("Đổi tên Album", systemImage: "pencil")
            }

            Button(role: .destructive) {
                albumToDelete = album
            } label: {
                Label("Xóa Album", systemImage: "trash")
            }
        }
    }

    private func togglePin(albumName: String) {
        var current = pinnedNames
        if let idx = current.firstIndex(of: albumName) {
            current.remove(at: idx)
        } else {
            current.insert(albumName, at: 0)
        }
        if let encoded = try? JSONEncoder().encode(current) {
            pinnedAlbumNamesData = encoded
        }
    }

    private func updatePinnedAndOrderOnRename(oldName: String, newName: String) {
        guard !newName.isEmpty else { return }
        var pinned = pinnedNames
        if let idx = pinned.firstIndex(of: oldName) {
            pinned[idx] = newName
            if let encoded = try? JSONEncoder().encode(pinned) {
                pinnedAlbumNamesData = encoded
            }
        }
        var order = customOrderNames
        if let idx = order.firstIndex(of: oldName) {
            order[idx] = newName
            if let encoded = try? JSONEncoder().encode(order) {
                customAlbumOrderData = encoded
            }
        }
    }

    private func removeAlbumFromPinnedAndOrder(name: String) {
        var pinned = pinnedNames
        pinned.removeAll { $0 == name }
        if let encoded = try? JSONEncoder().encode(pinned) {
            pinnedAlbumNamesData = encoded
        }
        var order = customOrderNames
        order.removeAll { $0 == name }
        if let encoded = try? JSONEncoder().encode(order) {
            customAlbumOrderData = encoded
        }
    }
}

private struct ReorderAlbumsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var editableAlbums: [AlbumItem]
    var onSaveOrder: ([String]) -> Void

    init(albums: [AlbumItem], onSaveOrder: @escaping ([String]) -> Void) {
        _editableAlbums = State(initialValue: albums)
        self.onSaveOrder = onSaveOrder
    }

    var body: some View {
        NavigationView {
            List {
                ForEach(editableAlbums) { album in
                    HStack(spacing: 12) {
                        Image(systemName: "folder.fill")
                            .foregroundColor(.blue)
                        Text(album.name)
                        Spacer()
                        Text("\(album.itemCount)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .onMove { source, destination in
                    editableAlbums.move(fromOffsets: source, toOffset: destination)
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Sắp xếp thứ tự Album")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Hủy") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lưu") {
                        onSaveOrder(editableAlbums.map(\.name))
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct AlbumCardView: View {
    let title: String
    let count: Int
    let coverItem: MediaItem?
    let systemIcon: String
    let squareSize: CGFloat
    let isPinned: Bool

    @State private var coverImage: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .topTrailing) {
                ZStack {
                    if let coverImage {
                        Image(uiImage: coverImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: squareSize, height: squareSize)
                            .clipped()
                    } else {
                        Color(.secondarySystemBackground)
                        Image(systemName: systemIcon)
                            .font(.system(size: 34))
                            .foregroundColor(.secondary)
                    }
                }
                .frame(width: squareSize, height: squareSize)

                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                        .padding(6)
                        .background(Color.orange.opacity(0.9))
                        .clipShape(Circle())
                        .padding(6)
                }
            }
            .frame(width: squareSize, height: squareSize)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isPinned ? Color.orange.opacity(0.6) : Color.primary.opacity(0.08), lineWidth: isPinned ? 1.5 : 1)
            )

            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .foregroundColor(.primary)

            Text("\(count) mục")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .frame(width: squareSize, alignment: .leading)
        .task(id: coverItem?.url) {
            if let coverItem {
                let result = await ThumbnailCache.shared.loadThumbnail(for: coverItem, targetSize: 400)
                coverImage = result.0
            } else {
                coverImage = nil
            }
        }
    }
}
