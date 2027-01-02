# Hướng dẫn sử dụng & Khắc phục lỗi DataGallery (iOS & Android)

**DataGallery** là ứng dụng quản lý Album Ảnh & Video riêng tư đa nền tảng (**iOS - TrollStore** và **Android 8.0+**), ngụy trang dưới giao diện **Máy tính (Calculator)**, tích hợp trình chỉnh sửa ảnh AI cục bộ, **Photo Motion Studio (OpenGL/Metal 60 FPS + VFX)**, **Video Editor đa track**, **Wi-Fi Transfer** và **Quét file trùng lặp**.

---

## 1. Cấu trúc thư mục dự án

- **Thư mục gốc**: `DataGallery/`
- **iOS (Swift / SwiftUI / Metal)**: `DataGallery/DataGallery/`
- **Android (Kotlin / Jetpack Compose / OpenGL ES 3.0 / Media3)**: `DataGallery/android/`
- **CI/CD Tự động Build IPA & APK**: `.github/workflows/build-ipa.yml` và `.github/workflows/build-apk.yml`

---

## 2. Mặt nạ Máy tính & Bảo mật

1. **Biểu tượng & Màn hình khởi động**: Hiển thị giống hệt ứng dụng **Máy tính** (có thể cộng, trừ, nhân, chia bình thường).
2. **Mở khóa mặc định cứng** (không hiển thị trong Cài đặt):
   - Nhấn `365024991` → `×` → `36` → `=` để mở khóa vào ứng dụng chính.
3. **Mã bảo vệ tùy chỉnh**:
   - Vào **Cài đặt → Mã bảo vệ**, nhập số bất kỳ. Trên màn hình Máy tính, nếu phép tính (`+`, `-`, `×`, `%`) ra kết quả trùng với mã bảo vệ thì cũng tự động mở app chính.
4. **Tự động khóa khi thu nhỏ / chuyển app**:
   - Khi ẩn app hoặc chuyển sang app khác, ứng dụng tự phủ lại mặt nạ Máy tính (tùy chọn khóa ngay lập tức hoặc sau `5s`, `10s`, `30s`, ..., `5 phút` trong Cài đặt) nhưng **vẫn giữ nguyên trạng thái màn hình đang mở** khi nhập lại đúng mật khẩu.
5. **Lưu trữ bảo mật**:
   - Dữ liệu ảnh/video được lưu trong kho riêng tư ẩn (kèm `.nomedia` trên Android, kho riêng trong container trên iOS), không lộ ra ngoài ứng dụng Tệp (Files) hay Thư viện hệ thống.

---

## 3. Các tính năng chính

### A. Album & Thư viện
- Mặc định mở tab **Album** trước.
- Hỗ trợ **ghim (Pin)** album lên đầu, **sắp xếp** album, tạo/đổi tên/xóa album.
- **Thông tin Album (Info)**: Lưu tên người, link **TikTok**, **Facebook**, **Instagram**; tự hiển thị nút nổi (ưu tiên TikTok → Facebook → Instagram) có thể kéo thả mượt mà khi xem album hoặc xem ảnh.
- **Chọn nhiều & Thao tác nhanh**: Chọn tất cả / Bỏ chọn, Di chuyển album (có ô tìm kiếm tên album), Xuất ZIP nguyên album, Lưu về Bộ sưu tập thiết bị, Chuyển hàng loạt PNG → JPG (và xóa PNG gốc), hỏi xóa file gốc sau khi thêm vào kho.

### B. Trình xem Ảnh & Video
- **Xem ảnh**: Zoom 2 ngón tay, Slideshow tự chuyển ảnh kèm nhạc nền cài sẵn trong Cài đặt, tự động phát **Motion** khi vuốt qua ảnh có lưu preset Motion (có nút On/Off).
- **Xem video**:
  - Tốc độ phát (`0.25x` – `3x`), Lặp lại (Loop), phát tiếp video kế tiếp khi tắt Loop.
  - Phóng to/thu nhỏ 2 ngón tay và **giữ nguyên vị trí zoom** khi tua video.
  - **Extract Picture**: Nút tải frame hiện tại thành file `.jpg` (`tenfile_extract_00xx.jpg`) lưu vào album.
  - **Extract Music**: Tách âm thanh từ video thành file nhạc lưu vào kho.
  - **Chèn giọng nói / Nhạc nền**: Nút Loa có **2 thanh trượt độc lập** (Âm lượng gốc video mặc định 60% khi có giọng nói/nhạc kèm, tự về 100% khi tắt; Âm lượng giọng nói/nhạc 100%).

### C. Chỉnh sửa Ảnh (Image Editor)
- **Local AI (Không gửi ảnh ra ngoài, không kiểm duyệt)**:
  - Làm mịn da theo vùng da (Skin-aware smoothing, không làm mờ cả ảnh).
  - Làm nét HD, Tăng độ sáng / Tương phản / Bão hòa.
  - **Tăng sáng riêng người (Person-only Brighten)** bằng tách nền AI cục bộ.
  - **Bung rộng ảnh (Local Outpaint)** lên trên hoặc xuống dưới.
  - **Kéo dài chân (Leg Stretch)** điều chỉnh khung linh hoạt.
  - **Tô hồng da / Chỉnh màu vùng chọn** (vẽ tay hoặc hình tròn, hòa màu mịn không lộ viền).
  - **Làm liền lạc vùng cổ & thân (Seamless Neck Blend)**.
  - **Crop ảnh** thủ công hoặc theo tỷ lệ màn hình điện thoại; tự động nạp lại ảnh mới ngay sau khi lưu.
- **Gemini / OpenAI (Tùy chọn)**: Vào **Cài đặt**, dán API Key và nhấn **Lưu**.

### D. Photo Motion Studio (60 FPS)
- Thêm nhiều vùng tròn hoặc vẽ tay đàn hồi (có thể xoay, kéo 4 chiều, chỉnh độ đàn hồi mặc định `45`, độ mượt `60`, rung mặc định `1.2`), hỗ trợ rung theo cảm biến gia tốc điện thoại hoặc chế độ tự động (chạy bộ / kết hợp).
- **Khuôn mặt & Tóc (AI Face Detection)**: Chớp mắt (có phóng to để chỉnh đúng tâm 2 mắt), mỉm cười tự nhiên theo chu kỳ, nhịp thở cổ-ngực (di chuyển & resize 4 chiều được), quay đầu nhẹ, nhép miệng theo file TTS, thêm cụm tóc bay theo gió (tới 200 sợi, gom chân tóc, 4 nút dịch chuyển chính xác).
- **Hiệu ứng VFX**: Khói sương mù sân khấu cuộn 3D (25% dưới hoặc Full), Tuyết rơi, Mưa rơi, Lá rơi (chỉnh số lượng & độ sáng), Nắng & mây, Flash phóng viên, Pháo giấy 3D đa màu sắc (thêm nhiều ống pháo, chỉnh vị trí & góc bắn).
- Lưu preset Motion để tự động chạy khi xem ảnh, phát ngẫu nhiên tối đa 10 bản nhạc Motion chọn trong Cài đặt, xuất video MP4.

### E. Biên tập Video (Video Editor) & Công cụ khác
- **Video Editor**: Khung Preview (`16:9`, `9:16`, `1:1`, Toàn màn hình), Timeline đa track (Video/Ảnh, Âm thanh, Hiệu ứng, Văn bản), Split/Trim/Ripple Delete, Tốc độ (`0.25x`–`8x`), Đảo ngược (Reverse), Chuyển cảnh (Crossfade, Blur, Zoom, Slide...), Lưu dự án và Xuất MP4 (`720p`/`1080p`, H.264 + AAC).
- **Wi-Fi Transfer (`:8080`)**: Truyền ảnh/video/IPA qua trình duyệt web máy tính trong cùng mạng Wi-Fi, xem thumbnail, tải từng file hoặc tải nhiều file cùng lúc, di chuyển album, quản lý file.
- **Quét file trùng lặp**: So sánh mã băm SHA-256 toàn bộ kho để xóa bớt file trùng và giải phóng dung lượng.

---

## 4. Hướng dẫn Build ứng dụng (IPA & APK)

### Tự động trên GitHub Actions
Mỗi lần push code lên nhánh `main`:
- Workflow **Build Unsigned IPA for TrollStore** (`.github/workflows/build-ipa.yml`) tự động build `DataGallery-TrollStore.ipa` và tạo GitHub Release.
- Workflow **Build Android APK** (`.github/workflows/build-apk.yml`) tự động build `DataGallery.apk` (release) và tạo GitHub Release `v1.0.<run>-android`.

### Build Android APK tại máy (Windows)
Yêu cầu **JDK 17**, **Android SDK (API 35)** và **Gradle 8.7**:
```powershell
$env:JAVA_HOME = "C:\Program Files\Microsoft\jdk-17.0.20.101-hotspot"
$env:ANDROID_HOME = "C:\Users\Windows\AppData\Local\Android\Sdk"
cd C:\Users\Windows\Documents\DataGallery\android
gradle assembleRelease --no-daemon
```
File APK xuất ra tại: `android/app/build/outputs/apk/release/app-release-unsigned.apk` (hoặc bản đã ký trong GitHub Releases).

---

## 5. Tổng hợp các lỗi đã gặp và cách đã khắc phục

| Nhóm | Lỗi đã gặp | Nguyên nhân & Cách khắc phục |
|---|---|---|
| **iOS Build (Swift)** | `The compiler is unable to type-check this expression in reasonable time` ở `PhotoMotionView` | Tách nhỏ các view phức tạp (`faceTab` → `faceHeadTurnSection`, `faceLipSyncSection`; tách `headMaskBanner` ra khỏi `GeometryReader`). |
| **iOS Build (Swift)** | Thiếu import `UniformTypeIdentifiers`, `CoreImage`; trùng tên `MotionVoicePickerSheet`; sai kiểu `Float + CGFloat`; `AVAudioFile.read(into:)` | Bổ sung đúng module import, xóa khai báo trùng, ép kiểu `CGFloat(...)` đồng nhất và dùng đúng overload `AVAudioFile.read(into: frameCount:)`. |
| **iOS Motion** | Album >100 ảnh có Motion bị lag nặng hoặc văng app khi mở ảnh | Chuyển sang dùng chung Metal pipeline (`shared Metal pipelines`), cache preset theo ảnh và chỉ khởi tạo engine lười (lazy) cho trang đang hiển thị. |
| **iOS Motion** | Vuốt qua ảnh khác trong `MediaViewerView` không tự chạy Motion; mắt chớp lệch hoặc dính chân mày; đầu xoay kéo theo nền | Gắn trigger `reloadToken`/index khi swipe; thêm chế độ zoom chỉnh tâm 2 mắt và loại bỏ vùng chân mày; trả về thuật toán ổn định trước đó khi mask cắt gây méo nền. |
| **iOS Editor** | Mịn da làm mờ cả ảnh; ảnh đen khi mở Tô hồng; Bung rộng ảnh bị đen do tràn `CGContext`; Crop lệch tọa độ; một số ảnh treo khi chạy AI | Áp dụng lọc mịn theo mặt nạ màu da (skin mask); sửa vòng đời `CGContext`/bitmap khi outpaint; chuẩn hóa hệ quy chiếu tọa độ hiển thị vs ảnh gốc khi crop. |
| **iOS Video & UI** | Kéo thanh trượt âm lượng không di chuyển; mất tiếng khi lướt video tiếp theo; thu nhỏ app rồi mở lại giao diện bị đẩy sát lên trên | Tách gesture vùng trượt khỏi gesture cuộn; reset/giữ session audio đúng vòng đời player; giữ nguyên root view bên dưới và chỉ phủ lớp mặt nạ Máy tính lên trên. |
| **AI Cloud** | Gemini API báo lỗi `404: models/gemini-2.0-flash is no longer available` | Cập nhật model endpoint sang model Gemini mới được API hỗ trợ hiện tại. |
| **GitHub Actions (IPA)** | Runner `macOS` báo `Internal server error` / timeout xếp hàng lâu; cảnh báo Node.js 20 deprecated | Chạy lại workflow khi runner macOS rảnh và cập nhật cấu hình runner ổn định. |
| **GitHub Actions (APK)** | `android-actions/setup-android@v3` lỗi khi chạy trên runner mới | Thay bằng bước chấp nhận trực tiếp bản quyền Android SDK: `yes \| "$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" --licenses \|\| true`. |
| **Android Kotlin** | Lỗi biên dịch `MainActivity.kt`, `AlbumsScreen.kt`, `GalleryGridScreen.kt`, `PhotoMotionScreen.kt`, `ImageEditorScreen.kt`, `VideoEditorScreen.kt` | Đổi `Icons.Default.MovieEdit` → `Icons.Default.MovieCreation`; đổi `LocalLifecycleOwner` sang `androidx.compose.ui.platform.LocalLifecycleOwner`; thêm `import androidx.compose.foundation.clickable` và `detectTapGestures`; dùng `this.regions`/`this.settings`/`this.face` trong `MotionGlRenderer.apply`; sửa visibility `EditorSlider` và biến trạng thái `drainEncoder`. |
