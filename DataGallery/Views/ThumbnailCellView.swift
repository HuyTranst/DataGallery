import SwiftUI

/// Ô hiển thị ảnh/video thu nhỏ trong lưới giống bộ sưu tập ảnh iOS
struct ThumbnailCellView: View {
    let item: MediaItem
    let isSelecting: Bool
    let isSelected: Bool

    @State private var thumbnail: UIImage?
    @State private var duration: TimeInterval?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottomTrailing) {
                if let thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                } else {
                    Rectangle()
                        .fill(Color(.secondarySystemBackground))
                        .overlay {
                            ProgressView()
                                .scaleEffect(0.7)
                        }
                }

                // Hiển thị thời lượng nếu là video
                if item.type == .video {
                    HStack(spacing: 3) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9, weight: .bold))
                        if let duration {
                            Text(ThumbnailCache.formatDuration(duration))
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                        }
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.65))
                    .clipShape(Capsule())
                    .padding(5)
                }

                // Lớp phủ khi đang ở chế độ chọn nhiều
                if isSelecting {
                    Color.black.opacity(isSelected ? 0.25 : 0.0)

                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundStyle(isSelected ? .white : .white.opacity(0.85), isSelected ? .blue : .clear)
                        .shadow(color: .black.opacity(0.4), radius: 2, x: 0, y: 1)
                        .padding(6)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .aspectRatio(1, contentMode: .fit)
        .task(id: item.url) {
            let result = await ThumbnailCache.shared.loadThumbnail(for: item)
            thumbnail = result.0
            duration = result.1
        }
    }
}
