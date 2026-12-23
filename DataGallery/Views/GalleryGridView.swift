import SwiftUI
import PhotosUI

/// Màn hình duyệt ảnh nhỏ dạng lưới giống Bộ sưu tập iOS
struct GalleryGridView: View {
    @EnvironmentObject private var dataManager: DataManager

    /// Album đang xem (`nil` = Tất cả trong thư mục `data`, hoặc truyền cụ thể một Album)
    let album: AlbumItem?
    /// Nếu true, chỉ hiển thị các file chưa phân loại nằm trực tiếp ở `data/`
    var onlyUncategorized: Bool = false

    @AppStorage("gridColumnCount") private var columnCount: Int = 3
    @State private var isSelecting: Bool = false
    @State private var selectedURLs: Set<URL> = []

    @State private var showingPicker: Bool = false
    @State private var showingMoveSheet: Bool = false
    @State private var showingDeleteConfirm: Bool = false
    @State private var showingSettings: Bool = false
    @State private var showingAlbumInfo: Bool = false
    @State private var showingVideoEditorHub: Bool = false
    @State private var videoEditorPreselectedItems: [MediaItem] = []

    @State private var importedAssetIDsToConfirmDelete: [String] = []
    @State private var showingDeleteOriginalAlert: Bool = false
    @State private var exportedZipURL: URL?
    @State private var itemToExport: MediaItem?
    @State private var shareFileURL: URL?
    @State private var showingSavedSuccessAlert: Bool = false
    @State private var showingConvertPNGConfirm: Bool = false
    @State private var isConvertingPNG: Bool = false
    @State private var convertPNGResultMessage: String?

    @State private var viewerContext: ViewerContext?

    private var displayedItems: [MediaItem] {
        if onlyUncategorized {
            return dataManager.uncategorizedItems
        }
        return dataManager.items(for: album)
    }

    private var navigationTitle: String {
        if onlyUncategorized {
            return "Chưa phân loại"
        }
        return album?.name ?? "Thư viện"
    }

    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 2), count: columnCount)
    }

    private var selectedItems: [MediaItem] {
        displayedItems.filter { selectedURLs.contains($0.url) }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                if displayedItems.isEmpty {
                    emptyStateView
                } else {
                    ScrollView {
                        LazyVGrid(columns: gridColumns, spacing: 2) {
                            ForEach(Array(displayedItems.enumerated()), id: \.element.id) { index, item in
                                ThumbnailCellView(
                                    item: item,
                                    isSelecting: isSelecting,
                                    isSelected: selectedURLs.contains(item.url)
                                )
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if isSelecting {
                                        toggleSelection(for: item)
                                    } else {
                                        viewerContext = ViewerContext(
                                            items: displayedItems,
                                            initialIndex: index
                                        )
                                    }
                                }
                                .contextMenu {
                                    if !isSelecting {
                                        Button {
                                            itemToExport = item
                                        } label: {
                                            Label("Export", systemImage: "square.and.arrow.up")
                                        }

                                        Button {
                                            selectedURLs = [item.url]
                                            showingMoveSheet = true
                                        } label: {
                                            Label("Di chuyển sang Album", systemImage: "folder")
                                        }

                                        Button(role: .destructive) {
                                            dataManager.deleteItems([item])
                                        } label: {
                                            Label("Xóa", systemImage: "trash")
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.bottom, isSelecting ? 76 : 16)
                    }
                }
            }

            // Thanh công cụ khi chọn nhiều mục
            if isSelecting {
                selectionBottomBar
            }

            // Biểu tượng nổi TikTok / Facebook / Instagram khi vào 1 Album có lưu thông tin
            if let currentAlbum = album {
                FloatingSocialButton(albumName: currentAlbum.name)
                    .environmentObject(dataManager)
            }
        }
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(album != nil ? .inline : .automatic)
        .toolbar {
            galleryToolbarContent
        }
        .sheet(isPresented: $showingPicker) {
            MediaPicker { results in
                guard !results.isEmpty else { return }
                Task {
                    let ids = await dataManager.importFromPickerResults(results, into: album)
                    if !ids.isEmpty {
                        importedAssetIDsToConfirmDelete = ids
                        showingDeleteOriginalAlert = true
                    }
                }
            }
        }
        .alert("Xóa file gốc trong Bộ sưu tập?", isPresented: $showingDeleteOriginalAlert) {
            Button("Giữ lại", role: .cancel) {
                importedAssetIDsToConfirmDelete.removeAll()
            }
            Button("Xóa file gốc", role: .destructive) {
                let ids = importedAssetIDsToConfirmDelete
                importedAssetIDsToConfirmDelete.removeAll()
                Task {
                    await dataManager.deleteOriginalPhotoAssets(identifiers: ids)
                }
            }
        } message: {
            Text("Đã chép \(importedAssetIDsToConfirmDelete.count) mục vào thư mục data. Bạn có muốn xóa ảnh/video gốc khỏi Bộ sưu tập iPhone không?")
        }
        .sheet(isPresented: Binding(
            get: { exportedZipURL != nil },
            set: { if !$0 { exportedZipURL = nil } }
        )) {
            if let zipURL = exportedZipURL {
                ShareSheet(items: [zipURL])
            }
        }
        .sheet(isPresented: Binding(
            get: { shareFileURL != nil },
            set: { if !$0 { shareFileURL = nil } }
        )) {
            if let fileURL = shareFileURL {
                ShareSheet(items: [fileURL])
            }
        }
        .confirmationDialog(
            "Export \(itemToExport?.type == .video ? "video" : "ảnh")",
            isPresented: Binding(
                get: { itemToExport != nil },
                set: { if !$0 { itemToExport = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Lưu vào Bộ sưu tập iOS") {
                if let item = itemToExport {
                    Task {
                        let ok = await dataManager.saveMediaToPhotosLibrary(item)
                        if ok {
                            showingSavedSuccessAlert = true
                        }
                    }
                }
                itemToExport = nil
            }
            Button("Chia sẻ / Lưu tệp...") {
                if let item = itemToExport {
                    shareFileURL = item.url
                }
                itemToExport = nil
            }
            Button("Hủy", role: .cancel) {
                itemToExport = nil
            }
        } message: {
            Text("Bạn có muốn lưu \(itemToExport?.type == .video ? "video" : "ảnh") này vào Bộ sưu tập của iPhone không?")
        }
        .alert("Thành công", isPresented: $showingSavedSuccessAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Đã lưu vào Bộ sưu tập của iPhone.")
        }
        .confirmationDialog(
            "Chuyển tất cả PNG sang JPG?",
            isPresented: $showingConvertPNGConfirm,
            titleVisibility: .visible
        ) {
            Button("Chuyển sang JPG và xóa file PNG gốc", role: .destructive) {
                if let currentAlbum = album {
                    isConvertingPNG = true
                    Task {
                        let count = await dataManager.convertAllPNGToJPG(in: currentAlbum)
                        isConvertingPNG = false
                        convertPNGResultMessage = count > 0
                            ? "Đã chuyển \(count) ảnh PNG sang JPG và xóa file PNG gốc."
                            : "Không có ảnh PNG nào trong album này."
                    }
                }
            }
            Button("Hủy", role: .cancel) {}
        } message: {
            Text("Mọi file .png trong album này sẽ được chuyển sang .jpg và xóa file .png gốc.")
        }
        .alert("Chuyển đổi hoàn tất", isPresented: Binding(
            get: { convertPNGResultMessage != nil },
            set: { if !$0 { convertPNGResultMessage = nil } }
        )) {
            Button("OK", role: .cancel) { convertPNGResultMessage = nil }
        } message: {
            Text(convertPNGResultMessage ?? "")
        }
        .overlay {
            if isConvertingPNG {
                ZStack {
                    Color.black.opacity(0.35).ignoresSafeArea()
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("Đang chuyển PNG sang JPG...")
                            .font(.subheadline.weight(.medium))
                    }
                    .padding(20)
                    .background(.ultraThickMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }
            }
        }
        .sheet(isPresented: $showingMoveSheet) {
            MoveToAlbumSheet(itemsToMove: selectedItems) {
                isSelecting = false
                selectedURLs.removeAll()
            }
            .environmentObject(dataManager)
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView()
                .environmentObject(dataManager)
        }
        .sheet(isPresented: $showingAlbumInfo) {
            if let currentAlbum = album {
                AlbumInfoSheet(album: currentAlbum)
                    .environmentObject(dataManager)
            }
        }
        .fullScreenCover(isPresented: $showingVideoEditorHub) {
            VideoEditorHubView(
                preselectedItems: videoEditorPreselectedItems,
                defaultAlbumName: album?.name
            )
            .environmentObject(dataManager)
        }
        .confirmationDialog(
            "Xóa \(selectedURLs.count) mục đã chọn?",
            isPresented: $showingDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Xóa vĩnh viễn khỏi data", role: .destructive) {
                dataManager.deleteItems(selectedItems)
                isSelecting = false
                selectedURLs.removeAll()
            }
            Button("Hủy", role: .cancel) {}
        } message: {
            Text("Thao tác này chỉ xóa tệp trong thư mục data của ứng dụng, không xóa ảnh gốc trong Bộ sưu tập iPhone.")
        }
        .fullScreenCover(item: $viewerContext) { context in
            MediaViewerView(
                items: context.items,
                initialIndex: min(context.initialIndex, max(0, context.items.count - 1))
            )
            .environmentObject(dataManager)
        }
    }

    @ToolbarContentBuilder
    private var galleryToolbarContent: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            if let currentAlbum = album {
                HStack(spacing: 6) {
                    Text(currentAlbum.name)
                        .font(.headline)
                        .lineLimit(1)
                    Button {
                        showingAlbumInfo = true
                    } label: {
                        Image(systemName: "info.circle")
                            .font(.subheadline)
                            .foregroundColor(.blue)
                    }
                }
            } else {
                Text(navigationTitle)
                    .font(.headline)
            }
        }

        ToolbarItemGroup(placement: .navigationBarTrailing) {
            if !isSelecting {
                trailingNormalButtons
            } else {
                trailingSelectionButtons
            }
        }
    }

    @ViewBuilder
    private var trailingNormalButtons: some View {
        Menu {
            Picker("Số cột", selection: $columnCount) {
                Label("3 cột (Lớn)", systemImage: "square.grid.3x3").tag(3)
                Label("4 cột (Vừa)", systemImage: "square.grid.4x3.fill").tag(4)
                Label("5 cột (Nhỏ)", systemImage: "rectangle.grid.3x2").tag(5)
            }

            Button {
                videoEditorPreselectedItems = []
                showingVideoEditorHub = true
            } label: {
                Label("Biên tập Video (Edit Video)", systemImage: "film.stack")
            }

            if let currentAlbum = album {
                Divider()
                Button {
                    showingConvertPNGConfirm = true
                } label: {
                    Label("Chuyển PNG → JPG (Xóa PNG)", systemImage: "photo.on.rectangle")
                }

                Button {
                    Task {
                        if let zipURL = await dataManager.exportAlbumAsZip(currentAlbum) {
                            exportedZipURL = zipURL
                        }
                    }
                } label: {
                    Label("Export Album (.zip)", systemImage: "square.and.arrow.up")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }

        if !displayedItems.isEmpty {
            Button("Chọn") {
                isSelecting = true
                selectedURLs.removeAll()
            }
        }

        Button {
            showingPicker = true
        } label: {
            Image(systemName: "plus")
        }

        Button {
            showingSettings = true
        } label: {
            Image(systemName: "gearshape")
        }
    }

    @ViewBuilder
    private var trailingSelectionButtons: some View {
        Button("Chọn tất cả") {
            selectedURLs = Set(displayedItems.map(\.url))
        }
        .disabled(selectedURLs.count == displayedItems.count)

        Button("Bỏ chọn") {
            selectedURLs.removeAll()
        }
        .disabled(selectedURLs.isEmpty)

        Button {
            isSelecting = false
            selectedURLs.removeAll()
        } label: {
            Text("Xong")
                .fontWeight(.semibold)
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 16) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 56))
                .foregroundColor(.secondary)
            Text("Chưa có ảnh hoặc video")
                .font(.headline)
            Text("Nhấn nút + để chép ảnh và video từ Bộ sưu tập vào thư mục data của ứng dụng.")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            Button {
                showingPicker = true
            } label: {
                Label("Thêm từ Bộ sưu tập", systemImage: "plus.circle.fill")
                    .font(.headline)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var selectionBottomBar: some View {
        HStack {
            Button {
                showingMoveSheet = true
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "folder")
                    Text("Di chuyển")
                        .font(.caption2)
                }
            }
            .disabled(selectedURLs.isEmpty)

            Spacer()

            Button {
                videoEditorPreselectedItems = selectedItems
                isSelecting = false
                selectedURLs.removeAll()
                showingVideoEditorHub = true
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "film.stack")
                    Text("Biên tập Video")
                        .font(.caption2)
                }
            }
            .disabled(selectedURLs.isEmpty)

            Spacer()

            Text(selectedURLs.isEmpty ? "Chọn mục" : "Đã chọn \(selectedURLs.count)")
                .font(.subheadline.weight(.medium))

            Spacer()

            Button(role: .destructive) {
                showingDeleteConfirm = true
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "trash")
                    Text("Xóa")
                        .font(.caption2)
                }
            }
            .disabled(selectedURLs.isEmpty)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
        .overlay(Divider(), alignment: .top)
    }

    private func toggleSelection(for item: MediaItem) {
        if selectedURLs.contains(item.url) {
            selectedURLs.remove(item.url)
        } else {
            selectedURLs.insert(item.url)
        }
    }
}

private struct ViewerContext: Identifiable {
    let id = UUID()
    let items: [MediaItem]
    let initialIndex: Int
}
