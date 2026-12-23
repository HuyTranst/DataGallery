import SwiftUI

/// Bảng thông tin chi tiết của một Album gồm: Tên Album, TikTok, Facebook và nút Edit
struct AlbumInfoSheet: View {
    @EnvironmentObject private var dataManager: DataManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    let album: AlbumItem

    @State private var info = AlbumProfileInfo()
    @State private var isEditing: Bool = false
    @State private var tiktokDraft: String = ""
    @State private var facebookDraft: String = ""
    @State private var instagramDraft: String = ""

    private var tiktokURL: URL? {
        buildSocialURL(raw: info.tiktok, defaultPrefix: "https://www.tiktok.com/@")
    }

    private var facebookURL: URL? {
        buildSocialURL(raw: info.facebook, defaultPrefix: "https://www.facebook.com/")
    }

    private var instagramURL: URL? {
        buildSocialURL(raw: info.instagram, defaultPrefix: "https://www.instagram.com/")
    }

    var body: some View {
        NavigationView {
            Form {
                if !isEditing {
                    Section {
                        // Dòng 1: Tên album
                        HStack {
                            Label("Tên album", systemImage: "folder.fill")
                                .foregroundColor(.secondary)
                            Spacer()
                            Text(album.name)
                                .fontWeight(.semibold)
                                .multilineTextAlignment(.trailing)
                        }

                        // Dòng 2: TikTok
                        Button {
                            if let url = tiktokURL {
                                openURL(url)
                            }
                        } label: {
                            HStack {
                                Label("TikTok", systemImage: "music.note")
                                    .foregroundColor(tiktokURL != nil ? .primary : .secondary)
                                Spacer()
                                Text(info.tiktok.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Chưa có thông tin" : info.tiktok)
                                    .foregroundColor(tiktokURL != nil ? .blue : .secondary)
                                    .lineLimit(1)
                                if tiktokURL != nil {
                                    Image(systemName: "arrow.up.right.square")
                                        .font(.caption)
                                        .foregroundColor(.blue)
                                }
                            }
                        }
                        .disabled(tiktokURL == nil)
                        .opacity(tiktokURL == nil ? 0.45 : 1.0)

                        // Dòng 3: Facebook
                        Button {
                            if let url = facebookURL {
                                openURL(url)
                            }
                        } label: {
                            HStack {
                                Label("Facebook", systemImage: "person.crop.circle")
                                    .foregroundColor(facebookURL != nil ? .primary : .secondary)
                                Spacer()
                                Text(info.facebook.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Chưa có thông tin" : info.facebook)
                                    .foregroundColor(facebookURL != nil ? .blue : .secondary)
                                    .lineLimit(1)
                                if facebookURL != nil {
                                    Image(systemName: "arrow.up.right.square")
                                        .font(.caption)
                                        .foregroundColor(.blue)
                                }
                            }
                        }
                        .disabled(facebookURL == nil)
                        .opacity(facebookURL == nil ? 0.45 : 1.0)

                        // Dòng 4: Instagram
                        Button {
                            if let url = instagramURL {
                                openURL(url)
                            }
                        } label: {
                            HStack {
                                Label("Instagram", systemImage: "camera.circle")
                                    .foregroundColor(instagramURL != nil ? .primary : .secondary)
                                Spacer()
                                Text(info.instagram.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Chưa có thông tin" : info.instagram)
                                    .foregroundColor(instagramURL != nil ? .pink : .secondary)
                                    .lineLimit(1)
                                if instagramURL != nil {
                                    Image(systemName: "arrow.up.right.square")
                                        .font(.caption)
                                        .foregroundColor(.pink)
                                }
                            }
                        }
                        .disabled(instagramURL == nil)
                        .opacity(instagramURL == nil ? 0.45 : 1.0)
                    } header: {
                        Text("Thông tin chi tiết")
                    }

                    Section {
                        Button {
                            tiktokDraft = info.tiktok
                            facebookDraft = info.facebook
                            instagramDraft = info.instagram
                            isEditing = true
                        } label: {
                            HStack {
                                Spacer()
                                Label("Edit thông tin", systemImage: "pencil")
                                    .font(.headline)
                                Spacer()
                            }
                        }
                    }
                } else {
                    Section {
                        HStack {
                            Text("Tên album")
                                .foregroundColor(.secondary)
                            Spacer()
                            Text(album.name)
                                .fontWeight(.semibold)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("TikTok (ID hoặc đường dẫn)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            TextField("VD: @username hoặc https://tiktok.com/@...", text: $tiktokDraft)
                                .autocapitalization(.none)
                                .autocorrectionDisabled()
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Facebook (ID hoặc đường dẫn)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            TextField("VD: username hoặc https://facebook.com/...", text: $facebookDraft)
                                .autocapitalization(.none)
                                .autocorrectionDisabled()
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Instagram (ID hoặc đường dẫn)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            TextField("VD: username hoặc https://instagram.com/...", text: $instagramDraft)
                                .autocapitalization(.none)
                                .autocorrectionDisabled()
                        }
                    } header: {
                        Text("Chỉnh sửa thông tin")
                    }

                    Section {
                        Button {
                            let updated = AlbumProfileInfo(
                                tiktok: tiktokDraft.trimmingCharacters(in: .whitespacesAndNewlines),
                                facebook: facebookDraft.trimmingCharacters(in: .whitespacesAndNewlines),
                                instagram: instagramDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            )
                            info = updated
                            dataManager.saveAlbumInfo(updated, for: album)
                            isEditing = false
                        } label: {
                            HStack {
                                Spacer()
                                Text("Lưu thông tin")
                                    .font(.headline)
                                Spacer()
                            }
                        }

                        Button("Hủy chỉnh sửa", role: .cancel) {
                            isEditing = false
                        }
                    }
                }
            }
            .navigationTitle("Thông tin Album")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Đóng") { dismiss() }
                }
            }
            .onAppear {
                info = dataManager.loadAlbumInfo(for: album)
            }
        }
    }

    private func buildSocialURL(raw: String, defaultPrefix: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            return URL(string: trimmed)
        }
        let cleanedHandle = trimmed.hasPrefix("@") ? String(trimmed.dropFirst()) : trimmed
        let encoded = cleanedHandle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? cleanedHandle
        return URL(string: defaultPrefix + encoded)
    }
}
