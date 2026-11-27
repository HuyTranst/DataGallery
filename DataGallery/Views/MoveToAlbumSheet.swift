import SwiftUI

/// Sheet chọn Album đích để di chuyển ảnh/video
struct MoveToAlbumSheet: View {
    @EnvironmentObject private var dataManager: DataManager
    @Environment(\.dismiss) private var dismiss

    let itemsToMove: [MediaItem]
    var onCompleted: (() -> Void)?

    @State private var showingNewAlbumAlert = false
    @State private var newAlbumName = ""

    var body: some View {
        NavigationView {
            List {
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

                Section {
                    if dataManager.albums.isEmpty {
                        Text("Chưa có album nào. Nhấn \"Tạo album mới\" bên dưới.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(dataManager.albums) { album in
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
                    Text("Album của bạn")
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
