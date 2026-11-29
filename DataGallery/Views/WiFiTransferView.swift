import SwiftUI

/// Màn hình bật/tắt Wi-Fi Server (giống AirDroid) để nhận ảnh & video từ máy tính trong mạng local
struct WiFiTransferView: View {
    @EnvironmentObject private var dataManager: DataManager
    @Environment(\.dismiss) private var dismiss

    @StateObject private var server = WiFiTransferServer()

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
                    Text("Giữ màn hình này mở trong lúc chuyển ảnh/video từ máy tính. Bạn có thể chọn Album đích hoặc tạo Album mới ngay trên trình duyệt máy tính.")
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
                    Text("Tệp vừa nhận (\(server.receivedLog.count))")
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
            .onAppear {
                UIApplication.shared.isIdleTimerDisabled = true
                server.start()
            }
            .onDisappear {
                UIApplication.shared.isIdleTimerDisabled = false
                server.stop()
            }
        }
    }
}
