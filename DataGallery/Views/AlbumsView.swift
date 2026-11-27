import SwiftUI

/// Màn hình quản lý danh sách Album trong thư mục `data`, canh đều lưới 2 cột x 3 hàng vuông gọn
struct AlbumsView: View {
    @EnvironmentObject private var dataManager: DataManager

    @State private var showingCreateAlert = false
    @State private var newAlbumName = ""
    @State private var showingSettings = false

    @State private var albumToRename: AlbumItem?
    @State private var renameText = ""

    @State private var albumToDelete: AlbumItem?
    @State private var exportedZipURL: URL?
    @State private var isExporting: Bool = false

    private let horizontalPadding: CGFloat = 16
    private let columnSpacing: CGFloat = 14
    private let rowSpacing: CGFloat = 14

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    var body: some View {
        GeometryReader { geo in
            let maxCellWidth = (geo.size.width - horizontalPadding * 2 - columnSpacing) / 2
            let textAreaHeight: CGFloat = 42
            let maxImageHeight = (geo.size.height - horizontalPadding * 2 - rowSpacing * 2) / 3 - textAreaHeight
            let squareSize = max(90, floor(min(maxCellWidth, maxImageHeight)))

            ScrollView {
                LazyVGrid(columns: columns, spacing: rowSpacing) {
                    // Mục Tất cả
                    NavigationLink {
                        GalleryGridView(album: nil)
                    } label: {
                        AlbumCardView(
                            title: "Tất cả",
                            count: dataManager.allItems.count,
                            coverItem: dataManager.allItems.first,
                            systemIcon: "photo.stack",
                            squareSize: squareSize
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
                            squareSize: squareSize
                        )
                    }
                    .buttonStyle(.plain)

                    // Các Album do người dùng tạo
                    ForEach(dataManager.albums) { album in
                        NavigationLink {
                            GalleryGridView(album: album)
                        } label: {
                            AlbumCardView(
                                title: album.name,
                                count: album.itemCount,
                                coverItem: album.coverItem,
                                systemIcon: "folder.fill",
                                squareSize: squareSize
                            )
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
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
                }
                .padding(horizontalPadding)
            }
        }
        .navigationTitle("Album")
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button {
                    newAlbumName = ""
                    showingCreateAlert = true
                } label: {
                    Image(systemName: "plus")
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
        .sheet(isPresented: Binding(
            get: { exportedZipURL != nil },
            set: { if !$0 { exportedZipURL = nil } }
        )) {
            if let zipURL = exportedZipURL {
                ShareSheet(items: [zipURL])
            }
        }
        .overlay {
            if isExporting {
                ZStack {
                    Color.black.opacity(0.35).ignoresSafeArea()
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("Đang nén Album thành .zip...")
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
                    dataManager.renameAlbum(album, to: renameText)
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
                    dataManager.deleteAlbum(album)
                }
                albumToDelete = nil
            }
            Button("Hủy", role: .cancel) { albumToDelete = nil }
        } message: {
            Text("Mọi ảnh và video nằm trong album này sẽ bị xóa khỏi thư mục data.")
        }
    }
}

private struct AlbumCardView: View {
    let title: String
    let count: Int
    let coverItem: MediaItem?
    let systemIcon: String
    let squareSize: CGFloat

    @State private var coverImage: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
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
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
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
