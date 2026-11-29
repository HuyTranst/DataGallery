import SwiftUI

/// Màn hình bật/tắt Wi-Fi Server (giống AirDroid) để nhận ảnh, video và file .ipa cài đặt qua TrollStore
struct WiFiTransferView: View {
    @EnvironmentObject private var dataManager: DataManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @StateObject private var server = WiFiTransferServer()
    @State private var shareIPAURL: URL?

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

                // Danh sách file .IPA đã lưu trong Documents/data/ipa để cài bằng TrollStore
                Section {
                    if dataManager.ipaFiles.isEmpty {
                        Text("Chưa có file .ipa nào. Bạn có thể tải file .ipa lên từ mục Upload .IPA ở cuối trang web.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(dataManager.ipaFiles, id: \.self) { ipaURL in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Image(systemName: "app.badge.fill")
                                        .foregroundColor(.indigo)
                                    Text(ipaURL.lastPathComponent)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                }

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
                    Text("File .IPA đã lưu (data/ipa)")
                } footer: {
                    Text("Nhấn \"Cài bằng TrollStore\" để mở trực tiếp TrollStore cài đặt, hoặc dùng \"Chia sẻ / Tệp\" để lưu ra Files.")
                }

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
                    Text("Nhật ký truyền tệp (\(server.receivedLog.count))")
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
            .sheet(isPresented: Binding(
                get: { shareIPAURL != nil },
                set: { if !$0 { shareIPAURL = nil } }
            )) {
                if let url = shareIPAURL {
                    ShareSheet(items: [url])
                }
            }
            .onAppear {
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
