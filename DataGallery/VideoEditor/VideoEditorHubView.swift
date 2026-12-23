import SwiftUI

/// Trung tâm quản lý Dự án Biên tập Video: tạo dự án mới từ Album/Thiết bị, mở lại dự án đã lưu, đổi tên, xóa
struct VideoEditorHubView: View {
    @EnvironmentObject private var dataManager: DataManager
    @ObservedObject private var projectStore = VideoProjectStore.shared
    @Environment(\.dismiss) private var dismiss

    /// Nếu mở trực tiếp từ một nhóm ảnh/video đã chọn sẵn trong Album
    var preselectedItems: [MediaItem] = []
    /// Nếu mở từ bên trong 1 Album cụ thể -> mặc định lọc media và lưu video xuất ra vào đúng Album này
    var defaultAlbumName: String? = nil
    /// Nếu nhúng trực tiếp vào TabView dưới cùng thì không cần nút Đóng
    var isEmbeddedTab: Bool = false

    @State private var showingNewProjectPicker: Bool = false
    @State private var activeProject: VideoProject? = nil
    @State private var isCreatingProject: Bool = false
    @State private var projectToRename: VideoProject? = nil
    @State private var renameText: String = ""

    var body: some View {
        NavigationView {
            List {
                // Khu vực tạo dự án mới nổi bật
                Section {
                    Button {
                        showingNewProjectPicker = true
                    } label: {
                        HStack(spacing: 14) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(
                                        LinearGradient(
                                            colors: [Color(red: 0.96, green: 0.16, blue: 0.36), Color.purple],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: 52, height: 52)
                                Image(systemName: "plus")
                                    .font(.title2.bold())
                                    .foregroundColor(.white)
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Tạo dự án Biên tập Video mới")
                                    .font(.headline)
                                    .foregroundColor(.primary)
                                Text("Chọn nhiều ảnh & video trực tiếp từ Album hoặc iPhone")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 6)
                    }
                }

                // Danh sách các dự án đã lưu
                Section(header: Text("Dự án đã lưu (\(projectStore.projects.count))")) {
                    if projectStore.projects.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "film.stack")
                                .font(.largeTitle)
                                .foregroundColor(.secondary)
                            Text("Chưa có dự án nào")
                                .font(.subheadline.weight(.medium))
                            Text("Nhấn \"Tạo dự án Biên tập Video mới\" ở trên để bắt đầu ghép ảnh, video, chèn nhạc, hiệu ứng và xuất MP4.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                    } else {
                        ForEach(projectStore.projects) { proj in
                            Button {
                                activeProject = proj
                            } label: {
                                HStack(spacing: 12) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 8)
                                            .fill(Color.pink.opacity(0.18))
                                            .frame(width: 54, height: 54)
                                        Image(systemName: "film")
                                            .font(.title3)
                                            .foregroundColor(.pink)
                                    }

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(proj.name)
                                            .font(.headline)
                                            .foregroundColor(.primary)
                                            .lineLimit(1)
                                        Text("\(proj.videoClips.count) đoạn • \(formatDuration(proj.totalDuration)) • \(proj.aspectRatio.rawValue)")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                        Text("Cập nhật: \(formatDate(proj.updatedAt))")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }

                                    Spacer()
                                    Image(systemName: "play.circle.fill")
                                        .font(.title3)
                                        .foregroundColor(.pink)
                                }
                                .padding(.vertical, 4)
                            }
                            .contextMenu {
                                Button {
                                    activeProject = proj
                                } label: {
                                    Label("Mở chỉnh sửa", systemImage: "pencil")
                                }
                                Button {
                                    projectToRename = proj
                                    renameText = proj.name
                                } label: {
                                    Label("Đổi tên dự án", systemImage: "character.cursor.ibeam")
                                }
                                Button(role: .destructive) {
                                    projectStore.deleteProject(proj)
                                } label: {
                                    Label("Xóa dự án", systemImage: "trash")
                                }
                            }
                        }
                        .onDelete { offsets in
                            for idx in offsets {
                                let proj = projectStore.projects[idx]
                                projectStore.deleteProject(proj)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Biên tập Video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if !isEmbeddedTab {
                        Button("Đóng") { dismiss() }
                    }
                }
            }
            .overlay {
                if isCreatingProject {
                    ZStack {
                        Color.black.opacity(0.35).ignoresSafeArea()
                        VStack(spacing: 10) {
                            ProgressView()
                            Text("Đang khởi tạo dự án...")
                                .font(.subheadline)
                        }
                        .padding(20)
                        .background(.ultraThickMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                }
            }
            .sheet(isPresented: $showingNewProjectPicker) {
                AlbumMediaMultiPickerSheet(
                    title: defaultAlbumName != nil ? "Chọn từ Album \"\(defaultAlbumName!)\"" : "Chọn ảnh & video cho dự án mới",
                    initialAlbumFilter: defaultAlbumName
                ) { items in
                    createAndOpenProject(from: items)
                }
                .environmentObject(dataManager)
            }
            .fullScreenCover(item: $activeProject) { proj in
                VideoEditorView(project: proj)
                    .environmentObject(dataManager)
            }
            .alert("Đổi tên dự án", isPresented: Binding(
                get: { projectToRename != nil },
                set: { if !$0 { projectToRename = nil } }
            )) {
                TextField("Tên dự án mới", text: $renameText)
                Button("Hủy", role: .cancel) { projectToRename = nil }
                Button("Lưu") {
                    if var proj = projectToRename {
                        let cleaned = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !cleaned.isEmpty {
                            proj.name = cleaned
                            projectStore.saveProject(proj)
                        }
                    }
                    projectToRename = nil
                }
            }
            .onAppear {
                projectStore.loadAllProjects()
                if !preselectedItems.isEmpty && activeProject == nil {
                    createAndOpenProject(from: preselectedItems)
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func createAndOpenProject(from items: [MediaItem]) {
        guard !items.isEmpty else { return }
        isCreatingProject = true
        Task {
            var clips: [VideoTimelineClip] = []
            for item in items {
                let clip = await VideoProjectStore.makeVideoClip(from: item)
                clips.append(clip)
            }
            let df = DateFormatter()
            df.dateFormat = "dd/MM HH:mm"
            var newProj = VideoProject(name: "Dự án \(df.string(from: Date()))")
            newProj.defaultAlbumName = defaultAlbumName
            newProj.videoClips = clips
            projectStore.saveProject(newProj)
            isCreatingProject = false
            activeProject = newProj
        }
    }

    private func formatDuration(_ sec: Double) -> String {
        let s = max(0, Int(sec.rounded()))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    private func formatDate(_ date: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "dd/MM/yyyy HH:mm"
        return df.string(from: date)
    }
}
