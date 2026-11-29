import SwiftUI

/// Sheet chọn Album đích để di chuyển ảnh/video, có thanh tìm kiếm lọc nhanh tên Album
struct MoveToAlbumSheet: View {
    @EnvironmentObject private var dataManager: DataManager
    @Environment(\.dismiss) private var dismiss

    let itemsToMove: [MediaItem]
    var onCompleted: (() -> Void)?

    @State private var searchText: String = ""
    @State private var showingNewAlbumAlert = false
    @State private var newAlbumName = ""

    private var filteredAlbums: [AlbumItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return dataManager.albums }

        let normalizedQuery = query.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        return dataManager.albums.filter { album in
            let normalizedName = album.name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            return normalizedName.contains(normalizedQuery)
        }
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                // Khung tìm kiếm Album nhanh
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(.secondary)
                    TextField("Tìm tên album...", text: $searchText)
                        .autocorrectionDisabled()
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                List {
                    if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Section {
                            Button {
                                dataManager.moveItems(itemsToMove, to: nil)
                                onCompleted?()
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "folder")
                                        .font(.title3)
                                        .foregroundColor(.blue)
                                        .frame(width: 36, height: 36)
                                        .background(Color.blue.opacity(0.12))
                                        .clipShape(RoundedRectangle(cornerRadius: 8))

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Chưa phân loại (Thư mục gốc data)")
                                            .foregroundColor(.primary)
                                        Text("\(dataManager.uncategorizedItems.count) mục")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                }
                            }
                        } header: {
                            Text("Thư mục gốc")
                        }
                    }

                    Section {
                        if filteredAlbums.isEmpty {
                            Text(dataManager.albums.isEmpty
                                 ? "Chưa có album nào. Nhấn \"Tạo album mới\" bên dưới."
                                 : "Không tìm thấy album phù hợp với \"\(searchText)\".")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        } else {
                            ForEach(filteredAlbums) { album in
                                Button {
                                    dataManager.moveItems(itemsToMove, to: album)
                                    onCompleted?()
                                    dismiss()
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "rectangle.stack.fill")
                                            .font(.title3)
                                            .foregroundColor(.indigo)
                                            .frame(width: 36, height: 36)
                                            .background(Color.indigo.opacity(0.12))
                                            .clipShape(RoundedRectangle(cornerRadius: 8))

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(album.name)
                                                .foregroundColor(.primary)
                                            Text("\(album.itemCount) mục")
                                                .font(.caption)
                                                .foregroundColor(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                    } header: {
                        Text("Album của bạn (\(filteredAlbums.count))")
                    }

                    Section {
                        Button {
                            newAlbumName = ""
                            showingNewAlbumAlert = true
                        } label: {
                            Label("Tạo album mới", systemImage: "folder.badge.plus")
                        }
                    }
                }
            }
            .navigationTitle("Di chuyển \(itemsToMove.count) mục")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Hủy") { dismiss() }
                }
            }
            .alert("Tạo album mới", isPresented: $showingNewAlbumAlert) {
                TextField("Tên album", text: $newAlbumName)
                Button("Hủy", role: .cancel) {}
                Button("Tạo") {
                    dataManager.createAlbum(name: newAlbumName)
                }
            } message: {
                Text("Nhập tên album mới trong thư mục data.")
            }
        }
    }
}
