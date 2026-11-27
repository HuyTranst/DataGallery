# DataGallery (iOS - TrollStore)

Ứng dụng xem ảnh và video riêng tư trên iOS, chỉ đọc và quản lý tệp nằm trong thư mục `Documents/data` của ứng dụng.

## Tính năng chính
- **Chỉ quản lý dữ liệu trong thư mục `data` của app**: Dễ dàng sao lưu hoặc chép thêm qua ứng dụng Tệp (Files).
- **Duyệt ảnh nhỏ dạng lưới**: Giao diện tương tự Bộ sưu tập ảnh của iOS (tùy chỉnh 3 / 4 / 5 cột, hiển thị thời lượng video).
- **Quản lý Album**: Tạo album mới (thư mục con trong `data/`), đổi tên album, xóa album.
- **Thêm từ Bộ sưu tập iPhone**: Chọn nhiều ảnh và video cùng lúc để sao chép vào thư mục `data` hoặc thẳng vào album đang mở.
- **Chọn nhiều để Xóa / Di chuyển**: Di chuyển ảnh và video giữa các album hoặc về thư mục gốc.
- **Trình xem Video nâng cao**:
  - Chỉnh tốc độ phát (`0.25x`, `0.5x`, `0.75x`, `1x`, `1.25x`, `1.5x`, `2x`, `3x`).
  - Bật/tắt chế độ **Vòng lặp (Loop)**.
- **Trình xem Ảnh & Tự động chuyển ảnh (Slideshow)**:
  - Phóng to/thu nhỏ mượt mà (pinch & double-tap).
  - Bật chế độ tự động chuyển ảnh và tùy chỉnh số giây (`1s` – `60s`) để qua ảnh kế tiếp.

## Build IPA cho TrollStore
Mỗi lần push lên nhánh `main` (hoặc chạy thủ công trong tab **Actions**), GitHub Actions sẽ tự động biên dịch file `DataGallery-TrollStore.ipa` (unsigned, không cần chữ ký nhà phát triển) và đăng lên mục **Releases** cũng như **Artifacts**.
