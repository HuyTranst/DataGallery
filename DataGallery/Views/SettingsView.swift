import SwiftUI

/// Màn hình Cài đặt lưu các thông số hiệu chỉnh và chọn file nhạc cho chế độ tua ngược video
struct SettingsView: View {
    @EnvironmentObject private var dataManager: DataManager
    @Environment(\.dismiss) private var dismiss

    @AppStorage("slideshowIntervalSeconds") private var slideshowInterval: Double = 3.0
    @AppStorage("defaultImageFullMode") private var defaultImageFullMode: Bool = false
    @AppStorage("defaultVideoSpeed") private var defaultVideoSpeed: Double = 1.0
    @AppStorage("defaultVideoLoop") private var defaultVideoLoop: Bool = true
    @AppStorage("defaultVideoReverseLoop") private var defaultVideoReverseLoop: Bool = false
    @AppStorage("defaultAutoPlayNextVideo") private var defaultAutoPlayNextVideo: Bool = false
    @AppStorage("gridColumnCount") private var gridColumnCount: Int = 3
    @AppStorage("selectedReverseMusicFilename") private var selectedReverseMusicFilename: String = ""
    @AppStorage("customPasscodeResult") private var customPasscodeResult: String = ""

    @State private var showingAudioPicker = false

    private let availableSpeeds: [Double] = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0]

    var body: some View {
        NavigationView {
            Form {
                // 1. Cài đặt xem ảnh
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Thời gian chuyển ảnh (Slideshow)")
                            Spacer()
                            Text("\(Int(slideshowInterval)) giây")
                                .foregroundColor(.blue)
                                .fontWeight(.semibold)
                        }
                        Slider(value: $slideshowInterval, in: 1...60, step: 1)
                    }

                    Toggle("Mặc định bật Full vừa khít màn hình", isOn: $defaultImageFullMode)

                    Picker("Số cột lưới ảnh", selection: $gridColumnCount) {
                        Text("3 cột (Lớn)").tag(3)
                        Text("4 cột (Vừa)").tag(4)
                        Text("5 cột (Nhỏ)").tag(5)
                    }
                } header: {
                    Text("Trình xem Ảnh & Lưới")
                }

                // 2. Cài đặt xem video
                Section {
                    Picker("Tốc độ phát mặc định", selection: $defaultVideoSpeed) {
                        ForEach(availableSpeeds, id: \.self) { speed in
                            Text(formatSpeed(speed)).tag(speed)
                        }
                    }

                    Toggle("Mặc định bật Vòng lặp", isOn: $defaultVideoLoop)

                    Toggle("Mặc định bật Tua ngược", isOn: $defaultVideoReverseLoop)
                        .onChange(of: defaultVideoReverseLoop) { enabled in
                            if enabled {
                                defaultVideoLoop = true
                                defaultAutoPlayNextVideo = false
                            }
                        }

                    Toggle("Mặc định bật Phát tiếp video kế tiếp", isOn: $defaultAutoPlayNextVideo)
                        .onChange(of: defaultAutoPlayNextVideo) { enabled in
                            if enabled {
                                defaultVideoReverseLoop = false
                                defaultVideoLoop = false
                            }
                        }
                } header: {
                    Text("Trình phát Video")
                }

                // 3. Nhạc nền từ Documents/data/music khi bật Tua ngược
                Section {
                    Button {
                        showingAudioPicker = true
                    } label: {
                        Label("Thêm file nhạc vào data/music", systemImage: "music.note.list")
                    }

                    Button {
                        selectedReverseMusicFilename = ""
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Không dùng nhạc riêng")
                                    .foregroundColor(.primary)
                                Text("Khi tua ngược sẽ phát âm thanh xuôi từ video gốc")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            if selectedReverseMusicFilename.isEmpty {
                                Image(systemName: "checkmark")
                                    .foregroundColor(.blue)
                            }
                        }
                    }

                    if dataManager.musicFiles.isEmpty {
                        Text("Chưa có file nhạc nào trong thư mục data/music.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(dataManager.musicFiles, id: \.self) { fileURL in
                            let filename = fileURL.lastPathComponent
                            Button {
                                selectedReverseMusicFilename = filename
                            } label: {
                                HStack {
                                    Image(systemName: "music.note")
                                        .foregroundColor(.pink)
                                    Text(filename)
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                    Spacer()
                                    if selectedReverseMusicFilename == filename {
                                        Image(systemName: "checkmark")
                                            .foregroundColor(.blue)
                                    }
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    if selectedReverseMusicFilename == filename {
                                        selectedReverseMusicFilename = ""
                                    }
                                    dataManager.deleteMusicFile(at: fileURL)
                                } label: {
                                    Label("Xóa", systemImage: "trash")
                                }
                            }
                        }
                    }
                } header: {
                    Text("Âm thanh khi bật Tua ngược Video")
                } footer: {
                    Text("Nếu chọn một file nhạc tại đây, khi video bật Tua ngược toàn bộ âm thanh gốc của video sẽ tắt và chỉ phát bài nhạc đã chọn.")
                }

                // 4. Bảo vệ ứng dụng bằng mã kết quả trên Máy tính
                Section {
                    HStack {
                        Text("Mã bảo vệ")
                        Spacer()
                        TextField("Nhập số (VD: 8888)", text: $customPasscodeResult)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .foregroundColor(.blue)
                    }

                    if !customPasscodeResult.isEmpty {
                        Button(role: .destructive) {
                            customPasscodeResult = ""
                        } label: {
                            Text("Xóa mã bảo vệ tùy chỉnh")
                        }
                    }
                } header: {
                    Text("Bảo vệ ứng dụng")
                } footer: {
                    Text("Khi thực hiện phép tính (+, −, ×, ÷, %) trên màn hình Máy tính mà kết quả bằng đúng Mã bảo vệ này, ứng dụng sẽ tự động mở khóa.")
                }
            }
            .navigationTitle("Cài đặt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Xong") {
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showingAudioPicker) {
                AudioPicker { urls in
                    dataManager.importMusicFiles(from: urls)
                }
            }
            .onAppear {
                dataManager.reloadData()
            }
        }
    }

    private func formatSpeed(_ speed: Double) -> String {
        if speed == floor(speed) {
            return String(format: "%.0fx", speed)
        } else if speed * 10 == floor(speed * 10) {
            return String(format: "%.1fx", speed)
        }
        return String(format: "%.2fx", speed)
    }
}
