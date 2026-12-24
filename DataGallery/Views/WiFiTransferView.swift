import SwiftUI
import UniformTypeIdentifiers

/// Bộ chọn thư mục từ ứng dụng Tệp (Files) trên iOS để quản lý toàn bộ file qua AirWiFi Web
private struct IOSFolderPicker: UIViewControllerRepresentable {
    var onPickFolder: (URL) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPickFolder: onPickFolder)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPickFolder: (URL) -> Void
        init(onPickFolder: @escaping (URL) -> Void) { self.onPickFolder = onPickFolder }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let first = urls.first {
                onPickFolder(first)
            }
        }
    }
}

/// Màn hình bật/tắt Wi-Fi Server (giống AirDroid) để nhận ảnh, video và file .ipa cài đặt qua TrollStore
struct WiFiTransferView: View {
    @EnvironmentObject private var dataManager: DataManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @StateObject private var server = WiFiTransferServer()
    @State private var shareIPAURL: URL?
    @State private var showingFolderPicker: Bool = false
    @State private var selectedFolderLabel: String = WiFiTransferServer.selectedIOSFilesFolderDisplayName
    @State private var hasCustomFolder: Bool = WiFiTransferServer.hasCustomIOSFilesFolder
    @State private var customFolders: [IOSFilesBookmarkEntry] = WiFiTransferServer.loadCustomIOSFilesFolders()

    // Quản lý chọn nhiều / xóa / clear danh sách .IPA
    @State private var isSelectingIPA: Bool = false
    @State private var selectedIPAs: Set<URL> = []
    @State private var showingClearAllIPAConfirm: Bool = false

    var body: some View {
        NavigationView {
            Form {
                Section {
                    HStack {
                        Label(
                            server.isRunning ? "Server đang chạy" : "Server đã tắt",
                            systemImage: server.isRunning ? "wifi" : "wifi.slash"
                        )
                        .foregroundColor(server.isRunning ? .green : .secondary)
                        .font(.headline)

                        Spacer()

                        Button(server.isRunning ? "Dừng" : "Bật lại") {
                            if server.isRunning {
                                server.stop()
                            } else {
                                server.start()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(server.isRunning ? .red : .blue)
                    }

                    if server.isRunning && !server.serverURLString.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Mở trình duyệt trên máy tính (cùng Wi-Fi) và truy cập:")
                                .font(.caption)
                                .foregroundColor(.secondary)

                            HStack {
                                Text(server.serverURLString)
                                    .font(.title3.monospaced().weight(.bold))
                                    .foregroundColor(.blue)
                                    .textSelection(.enabled)

                                Spacer()

                                Button {
                                    UIPasteboard.general.string = server.serverURLString
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    if let err = server.errorMessage {
                        Text(err)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                } header: {
                    Text("Kết nối Wi-Fi Local")
                } footer: {
                    Text("Giữ màn hình này mở trong lúc chuyển ảnh/video hoặc .ipa từ máy tính.")
                }

                // Danh sách nhiều thư mục iOS Files cho mục "Quản lý File" trên Web
                Section {
                    if customFolders.isEmpty {
                        Text("Chưa gắn thư mục nào. Web hiện chỉ quét được data/ipa.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(customFolders) { entry in
                            HStack {
                                Image(systemName: "folder.fill")
                                    .foregroundColor(.blue)
                                Text(entry.name)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Spacer()
                                Button(role: .destructive) {
                                    WiFiTransferServer.removeCustomIOSFilesFolder(id: entry.id)
                                    refreshFolders()
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundColor(.red)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }

                    Button {
                        showingFolderPicker = true
                    } label: {
                        Label("Thêm thư mục từ ứng dụng Tệp (Files)...", systemImage: "folder.badge.plus")
                    }

                    Button {
                        if let url = URL(string: "shareddocuments://") {
                            openURL(url)
                        }
                    } label: {
                        Label("Mở ứng dụng Tệp (dọn \"Đã xóa gần đây\")", systemImage: "trash.circle")
                    }

                    if hasCustomFolder {
                        Button(role: .destructive) {
                            WiFiTransferServer.clearCustomIOSFilesFolder()
                            refreshFolders()
                        } label: {
                            Text("Gỡ tất cả thư mục đã gắn")
                        }
                    }
                } header: {
                    Text("Quản lý File iOS trên Web (\(customFolders.count) thư mục)")
                } footer: {
                    Text("Thêm nhiều thư mục: Trên iPhone của tôi, Tải về, iCloud Drive... (chọn thư mục gốc để quét toàn bộ thư mục con). Web sẽ hiện đường dẫn thật, xóa nhiều tệp, dọn .Trash và tệp lỗi/không tồn tại. Riêng mục \"Đã xóa gần đây\" và \"Gần đây\" của hệ thống iOS bị khóa bảo mật, chỉ dọn được trong ứng dụng Tệp.")
                }

                // Danh sách file .IPA đã lưu trong Documents/data/ipa để cài bằng TrollStore
                Section {
                    if dataManager.ipaFiles.isEmpty {
                        Text("Chưa có file .ipa nào. Bạn có thể tải file .ipa lên từ mục Upload .IPA ở cuối trang web.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        // Thanh công cụ Chọn / Chọn tất cả / Xóa / Clear danh sách
                        HStack(spacing: 10) {
                            Button(isSelectingIPA ? "Xong" : "Chọn") {
                                isSelectingIPA.toggle()
                                if !isSelectingIPA { selectedIPAs.removeAll() }
                            }
                            .font(.caption.weight(.semibold))

                            if isSelectingIPA {
                                Button("Chọn tất cả") {
                                    selectedIPAs = Set(dataManager.ipaFiles)
                                }
                                .font(.caption)
                                .disabled(selectedIPAs.count == dataManager.ipaFiles.count)

                                Button("Bỏ chọn") {
                                    selectedIPAs.removeAll()
                                }
                                .font(.caption)
                                .disabled(selectedIPAs.isEmpty)

                                Spacer()

                                Button(role: .destructive) {
                                    dataManager.deleteIPAFiles(at: Array(selectedIPAs))
                                    selectedIPAs.removeAll()
                                    isSelectingIPA = false
                                } label: {
                                    Text("Xóa (\(selectedIPAs.count))")
                                        .font(.caption.weight(.semibold))
                                }
                                .disabled(selectedIPAs.isEmpty)
                            } else {
                                Spacer()
                                Button(role: .destructive) {
                                    showingClearAllIPAConfirm = true
                                } label: {
                                    Text("Clear danh sách")
                                        .font(.caption.weight(.semibold))
                                }
                            }
                        }
                        .buttonStyle(.borderless)

                        ForEach(dataManager.ipaFiles, id: \.self) { ipaURL in
                            HStack(spacing: 10) {
                                if isSelectingIPA {
                                    Image(systemName: selectedIPAs.contains(ipaURL) ? "checkmark.circle.fill" : "circle")
                                        .foregroundColor(selectedIPAs.contains(ipaURL) ? .blue : .secondary)
                                        .font(.title3)
                                        .onTapGesture {
                                            toggleIPASelection(ipaURL)
                                        }
                                }

                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Image(systemName: "app.badge.fill")
                                            .foregroundColor(.indigo)
                                        Text(ipaURL.lastPathComponent)
                                            .font(.subheadline.weight(.semibold))
                                            .lineLimit(1)
                                    }

                                    if !isSelectingIPA {
                                        HStack(spacing: 10) {
                                            Button {
                                                installWithTrollStore(ipaURL: ipaURL)
                                            } label: {
                                                Label("Cài bằng TrollStore", systemImage: "arrow.down.app.fill")
                                                    .font(.caption.weight(.semibold))
                                            }
                                            .buttonStyle(.borderedProminent)

                                            Button {
                                                shareIPAURL = ipaURL
                                            } label: {
                                                Label("Chia sẻ / Tệp", systemImage: "square.and.arrow.up")
                                                    .font(.caption.weight(.semibold))
                                            }
                                            .buttonStyle(.bordered)
                                        }
                                    }
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if isSelectingIPA {
                                    toggleIPASelection(ipaURL)
                                }
                            }
                            .padding(.vertical, 4)
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    dataManager.deleteIPAFile(at: ipaURL)
                                } label: {
                                    Label("Xóa", systemImage: "trash")
                                }
                            }
                        }
                    }
                } header: {
                    Text("File .IPA đã lưu (\(dataManager.ipaFiles.count))")
                } footer: {
                    Text("Nhấn \"Cài bằng TrollStore\" để mở trực tiếp TrollStore cài đặt, hoặc dùng \"Chia sẻ / Tệp\" để lưu ra Files.")
                }

                // Nhật ký truyền tệp kèm nút Clear nhật ký
                Section {
                    if server.receivedLog.isEmpty {
                        Text("Chưa có tệp nào được gửi trong phiên này.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(server.receivedLog, id: \.self) { logLine in
                            Text(logLine)
                                .font(.caption)
                                .foregroundColor(.green)
                        }
                    }
                } header: {
                    HStack {
                        Text("Nhật ký truyền tệp (\(server.receivedLog.count))")
                        Spacer()
                        if !server.receivedLog.isEmpty {
                            Button("Clear nhật ký") {
                                server.clearLog()
                            }
                            .font(.caption.weight(.semibold))
                            .textCase(nil)
                        }
                    }
                }
            }
            .navigationTitle("Chuyển qua Wi-Fi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Đóng") {
                        server.stop()
                        dismiss()
                    }
                }
            }
            .confirmationDialog(
                "Xóa toàn bộ \(dataManager.ipaFiles.count) file .ipa?",
                isPresented: $showingClearAllIPAConfirm,
                titleVisibility: .visible
            ) {
                Button("Xóa tất cả file .ipa", role: .destructive) {
                    dataManager.deleteIPAFiles(at: dataManager.ipaFiles)
                    selectedIPAs.removeAll()
                    isSelectingIPA = false
                }
                Button("Hủy", role: .cancel) {}
            }
            .sheet(isPresented: Binding(
                get: { shareIPAURL != nil },
                set: { if !$0 { shareIPAURL = nil } }
            )) {
                if let url = shareIPAURL {
                    ShareSheet(items: [url])
                }
            }
            .sheet(isPresented: $showingFolderPicker) {
                IOSFolderPicker { folderURL in
                    if WiFiTransferServer.saveCustomIOSFilesFolder(url: folderURL) {
                        refreshFolders()
                    }
                }
            }
            .onAppear {
                refreshFolders()
                UIApplication.shared.isIdleTimerDisabled = true
                dataManager.reloadData()
                server.start()
            }
            .onDisappear {
                UIApplication.shared.isIdleTimerDisabled = false
                server.stop()
            }
        }
    }

    private func refreshFolders() {
        customFolders = WiFiTransferServer.loadCustomIOSFilesFolders()
        selectedFolderLabel = WiFiTransferServer.selectedIOSFilesFolderDisplayName
        hasCustomFolder = !customFolders.isEmpty
    }

    private func toggleIPASelection(_ url: URL) {
        if selectedIPAs.contains(url) {
            selectedIPAs.remove(url)
        } else {
            selectedIPAs.insert(url)
        }
    }

    private func installWithTrollStore(ipaURL: URL) {
        if !server.isRunning {
            server.start()
        }
        let encodedName = ipaURL.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ipaURL.lastPathComponent
        let localHTTPURL = "http://127.0.0.1:8080/ipa?name=\(encodedName)"
        let encodedHTTP = localHTTPURL.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? localHTTPURL
        if let trollURL = URL(string: "apple-magnifier://install?url=\(encodedHTTP)") {
            openURL(trollURL) { accepted in
                if !accepted {
                    shareIPAURL = ipaURL
                }
            }
        } else {
            shareIPAURL = ipaURL
        }
    }
}
