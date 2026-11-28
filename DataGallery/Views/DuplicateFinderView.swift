import SwiftUI

/// Màn hình quét, so sánh và xóa các tệp ảnh/video trùng lặp trong thư mục `Documents/data`
struct DuplicateFinderView: View {
    @EnvironmentObject private var dataManager: DataManager
    @Environment(\.dismiss) private var dismiss

    @State private var groups: [DuplicateGroup] = []
    @State private var isScanning: Bool = true
    @State private var showingQuickCleanConfirm: Bool = false
    @State private var previewContext: DuplicatePreviewContext?

    private var totalDuplicateFilesCount: Int {
        groups.reduce(0) { $0 + max(0, $1.items.count - 1) }
    }

    private var totalReclaimableBytes: Int64 {
        groups.reduce(0) { $0 + $1.fileSize * Int64(max(0, $1.items.count - 1)) }
    }

    var body: some View {
        NavigationView {
            Group {
                if isScanning {
                    VStack(spacing: 14) {
                        ProgressView()
                            .scaleEffect(1.2)
                        Text("Đang quét ảnh & video trùng lặp trong data...")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if groups.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 54))
                            .foregroundColor(.green)
                        Text("Không có tệp trùng lặp")
                            .font(.headline)
                        Text("Toàn bộ ảnh và video trong thư mục data đều là bản duy nhất.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        Section {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Tìm thấy \(groups.count) nhóm trùng lặp (\(totalDuplicateFilesCount) bản thừa)")
                                        .font(.subheadline.weight(.semibold))
                                    Text("Có thể giải phóng: \(formatBytes(totalReclaimableBytes))")
                                        .font(.caption)
                                        .foregroundColor(.blue)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    showingQuickCleanConfirm = true
                                } label: {
                                    Text("Dọn nhanh")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.red)
                            }
                            .padding(.vertical, 4)
                        }

                        ForEach(groups) { group in
                            Section {
                                // Hàng ảnh thumbnail so sánh ngang
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 10) {
                                        ForEach(Array(group.items.enumerated()), id: \.element.id) { index, item in
                                            DuplicateItemCard(
                                                item: item,
                                                fileSizeText: formatBytes(group.fileSize),
                                                onTapPreview: {
                                                    previewContext = DuplicatePreviewContext(items: group.items, initialIndex: index)
                                                },
                                                onDelete: {
                                                    deleteSingleItem(item, inGroupID: group.id)
                                                }
                                            )
                                        }
                                    }
                                    .padding(.vertical, 6)
                                }
                            } header: {
                                Text("\(group.items.count) bản giống nhau • \(formatBytes(group.fileSize)) / tệp")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Tìm file trùng lặp")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await runScan() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isScanning)
                }
            }
            .task {
                await runScan()
            }
            .confirmationDialog(
                "Xóa \(totalDuplicateFilesCount) bản trùng lặp?",
                isPresented: $showingQuickCleanConfirm,
                titleVisibility: .visible
            ) {
                Button("Giữ lại 1 bản mới nhất mỗi nhóm, xóa \(totalDuplicateFilesCount) bản thừa", role: .destructive) {
                    quickCleanDuplicates()
                }
                Button("Hủy", role: .cancel) {}
            } message: {
                Text("Giải phóng \(formatBytes(totalReclaimableBytes)) dung lượng trong thư mục data.")
            }
            .fullScreenCover(item: $previewContext) { ctx in
                MediaViewerView(items: ctx.items, initialIndex: ctx.initialIndex)
                    .environmentObject(dataManager)
            }
        }
    }

    private func runScan() async {
        isScanning = true
        let found = await dataManager.findDuplicateFiles()
        groups = found
        isScanning = false
    }

    private func deleteSingleItem(_ item: MediaItem, inGroupID groupID: String) {
        dataManager.deleteItems([item])
        if let idx = groups.firstIndex(where: { $0.id == groupID }) {
            groups[idx].items.removeAll { $0.url == item.url }
            if groups[idx].items.count < 2 {
                groups.remove(at: idx)
            }
        }
    }

    private func quickCleanDuplicates() {
        var itemsToDelete: [MediaItem] = []
        for group in groups {
            // group.items đã sắp xếp mới nhất lên đầu -> giữ index 0, xóa từ index 1 trở đi
            if group.items.count > 1 {
                itemsToDelete.append(contentsOf: group.items.dropFirst())
            }
        }
        dataManager.deleteItems(itemsToDelete)
        groups.removeAll()
    }

    private func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

private struct DuplicatePreviewContext: Identifiable {
    let id = UUID()
    let items: [MediaItem]
    let initialIndex: Int
}

private struct DuplicateItemCard: View {
    let item: MediaItem
    let fileSizeText: String
    var onTapPreview: () -> Void
    var onDelete: () -> Void

    @State private var thumb: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let thumb {
                        Image(uiImage: thumb)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Color(.secondarySystemBackground)
                        ProgressView().scaleEffect(0.7)
                    }
                }
                .frame(width: 120, height: 120)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .onTapGesture {
                    onTapPreview()
                }

                if item.type == .video {
                    Image(systemName: "video.fill")
                        .font(.caption2)
                        .foregroundColor(.white)
                        .padding(5)
                        .background(Color.black.opacity(0.65))
                        .clipShape(Circle())
                        .padding(6)
                }
            }

            Text(item.albumName ?? "Chưa phân loại")
                .font(.caption.weight(.semibold))
                .lineLimit(1)

            Text(item.name)
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(1)

            Button(role: .destructive) {
                onDelete()
            } label: {
                Label("Xóa bản này", systemImage: "trash")
                    .font(.caption2.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(.red)
        }
        .frame(width: 120)
        .task(id: item.url) {
            let result = await ThumbnailCache.shared.loadThumbnail(for: item, targetSize: 260)
            thumb = result.0
        }
    }
}
