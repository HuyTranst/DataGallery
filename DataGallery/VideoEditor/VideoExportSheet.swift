import SwiftUI

/// Màn hình cài đặt và thực thi xuất video MP4 (H.264 + AAC) không watermark, lưu trực tiếp vào Album
struct VideoExportSheet: View {
    @ObservedObject var vm: VideoEditorViewModel
    @EnvironmentObject private var dataManager: DataManager
    @Environment(\.dismiss) private var dismiss

    @StateObject private var exporter = VideoExporter()
    @State private var settings = ExportSettings()
    @State private var previewExportedItem: MediaItem? = nil

    private let fpsOptions = [24, 25, 30, 60]

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Thiết lập xuất video MP4 (H.264 / AAC)")) {
                    HStack {
                        Text("Định dạng")
                        Spacer()
                        Text("MP4 (H.264 + AAC)")
                            .foregroundColor(.secondary)
                    }

                    Picker("Độ phân giải", selection: $settings.resolution) {
                        ForEach(ExportResolution.allCases) { res in
                            Text(res.rawValue).tag(res)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("Khung hình (FPS)", selection: $settings.fps) {
                        ForEach(fpsOptions, id: \.self) { f in
                            Text("\(f) FPS").tag(f)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("Chất lượng", selection: $settings.quality) {
                        ForEach(ExportQuality.allCases) { q in
                            Text(q.rawValue).tag(q)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("Tỷ lệ khung hình", selection: $settings.aspectRatio) {
                        ForEach(VideoAspectRatio.allCases) { ratio in
                            Text(ratio.rawValue).tag(ratio)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section(header: Text("Nơi lưu & Tên tệp")) {
                    Picker("Lưu vào Album", selection: $settings.targetAlbumName) {
                        Text("Chưa phân loại (Gốc data/)").tag("")
                        ForEach(dataManager.albums) { album in
                            Text(album.name).tag(album.name)
                        }
                    }

                    TextField("Tên file xuất (không cần .mp4)", text: $settings.outputFileName)
                }

                // Tiến trình xuất video
                if exporter.isExporting {
                    Section(header: Text("Đang xuất video...")) {
                        VStack(alignment: .leading, spacing: 10) {
                            ProgressView(value: exporter.progress, total: 1.0)
                                .tint(.pink)
                            HStack {
                                Text("\(Int((exporter.progress * 100).rounded()))%")
                                    .font(.headline.monospacedDigit())
                                    .foregroundColor(.pink)
                                Spacer()
                                if let eta = exporter.estimatedSecondsRemaining {
                                    Text("Còn khoảng \(formatETA(eta))")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                            Text(exporter.statusText)
                                .font(.caption)
                                .foregroundColor(.secondary)

                            Button("Hủy xuất video", role: .destructive) {
                                exporter.cancel()
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 4)
                        }
                        .padding(.vertical, 4)
                    }
                }

                // Kết quả thành công
                if let url = exporter.exportedFileURL, !exporter.isExporting {
                    Section(header: Text("Xuất video thành công")) {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Đã lưu: \(url.lastPathComponent)", systemImage: "checkmark.circle.fill")
                                .foregroundColor(.green)
                                .font(.subheadline.weight(.semibold))

                            Button {
                                previewExportedItem = MediaItem(
                                    url: url,
                                    name: url.lastPathComponent,
                                    type: .video,
                                    createdAt: Date(),
                                    albumName: settings.targetAlbumName.isEmpty ? nil : settings.targetAlbumName
                                )
                            } label: {
                                Label("Mở xem ngay", systemImage: "play.circle.fill")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.pink)
                        }
                        .padding(.vertical, 4)
                    }
                }

                // Lỗi nếu có
                if let err = exporter.errorMessage {
                    Section {
                        Text("Lỗi xuất video: \(err)")
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                }

                // Nút bắt đầu xuất
                if !exporter.isExporting {
                    Section {
                        Button {
                            vm.pause()
                            var projectToExport = vm.project
                            projectToExport.aspectRatio = settings.aspectRatio
                            exporter.startExport(project: projectToExport, settings: settings)
                        } label: {
                            HStack {
                                Spacer()
                                Image(systemName: "square.and.arrow.up.fill")
                                Text("XUẤT VIDEO MP4")
                                    .fontWeight(.bold)
                                Spacer()
                            }
                            .padding(.vertical, 6)
                        }
                        .disabled(vm.project.videoClips.isEmpty)
                    }
                }
            }
            .navigationTitle("Xuất Video MP4")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") {
                        if exporter.isExporting {
                            exporter.cancel()
                        }
                        dismiss()
                    }
                }
            }
            .onAppear {
                settings.aspectRatio = vm.project.aspectRatio
                if settings.targetAlbumName.isEmpty, let defAlbum = vm.project.defaultAlbumName, !defAlbum.isEmpty {
                    settings.targetAlbumName = defAlbum
                }
                if settings.outputFileName.isEmpty {
                    let df = DateFormatter()
                    df.dateFormat = "yyyyMMdd_HHmm"
                    settings.outputFileName = "\(vm.project.name)_\(df.string(from: Date()))"
                }
            }
            .fullScreenCover(item: $previewExportedItem) { item in
                MediaViewerView(items: [item], initialIndex: 0)
                    .environmentObject(dataManager)
            }
        }
        .navigationViewStyle(.stack)
    }

    private func formatETA(_ seconds: Double) -> String {
        let s = max(1, Int(seconds.rounded()))
        if s < 60 { return "\(s) giây" }
        return "\(s / 60) phút \(s % 60) giây"
    }
}
