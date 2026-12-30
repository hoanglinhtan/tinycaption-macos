# TinyCaption (macOS Offline Bilingual Live Caption)

Ứng dụng macOS Native (`.app`, **Universal Binary cho cả Apple Silicon M1/M2/M3/M4 và Intel**) tạo phụ đề trực tiếp (Live Caption) **100% offline** cho các cuộc họp (Zoom, Google Meet, Microsoft Teams, Slack…) sử dụng nhân nhận dạng siêu nhẹ [`tinyasr`](https://github.com/dkaraush/tinyasr) (INT4 SIMD + Silero VAD + `tinylid`).

## Tải bản cài đặt sẵn (Release `.dmg`)
Vào mục **[Releases](../../releases)** để tải file `TinyCaption-1.0.0-macOS-Universal.dmg` (đã đóng gói sẵn toàn bộ model Tiếng Anh + Tiếng Việt offline bên trong):

1. Mở file `.dmg` và kéo **`TinyCaption.app`** vào thư mục **`Applications`**.
2. **Khi cài trên máy Mac khác** (tải qua trình duyệt), chạy lệnh sau trong Terminal một lần duy nhất để bỏ cờ kiểm dịch Gatekeeper trước khi mở:
   ```bash
   xattr -cr /Applications/TinyCaption.app
   ```
3. Mở **TinyCaption** và cấp 2 quyền trong **System Settings → Privacy & Security**:
   - **Screen & System Audio Recording**: Để bắt âm thanh cuộc họp (`Họp`). *(Thoát và mở lại app 1 lần sau khi bật quyền này).*
   - **Microphone**: Để bắt giọng nói của bạn (`Tôi`).

## Tính năng chính
- **100% Offline & Riêng tư**: Tích hợp sẵn bộ model Tiếng Anh (`en-ru-uk.tzf`) và Tiếng Việt (`vi.tzf`) ngay bên trong gói ứng dụng `TinyCaption.app`, không gửi âm thanh ra Internet.
- **Bắt đồng thời 2 nguồn âm thanh** (không cần cài driver ảo BlackHole):
  - **`HỌP` (System Audio)**: Bắt trực tiếp âm thanh cuộc họp phát trên máy qua `ScreenCaptureKit`.
  - **`TÔI` (Microphone)**: Bắt giọng nói từ Microphone của bạn qua `AVAudioEngine`.
  - Có thể bật / tắt độc lập từng nguồn ngay trên thanh phụ đề hoặc từ Menu Bar.
- **Song ngữ Anh – Việt (`AUTO (EN★)` / `EN` / `VI`)**:
  - Chế độ **`AUTO (EN★)`** mặc định ưu tiên Tiếng Anh (độ trễ 0 ms khi bắt đầu câu), tự động phát hiện khi có người nói Tiếng Việt qua `tinylid` và phát lại từ đầu câu bằng model Tiếng Việt để không mất chữ đầu câu, sau đó tự quay về Tiếng Anh.
  - Có nút khóa nhanh **`EN`** hoặc **`VI`** chỉ với 1 cú nhấp chuột, kèm ô nhập **Từ khoá cuộc họp (Context Biasing)** cho tên riêng / thuật ngữ chuyên ngành.
- **Cấu hình vị trí linh hoạt & Chế độ Click-through**:
  - Kéo-thả tự do tới bất kỳ vị trí nào trên màn hình (tự động nhớ tọa độ & kích thước).
  - 6 vị trí chọn nhanh: **Trên giữa (Gần Camera)**, **Dưới giữa (Phụ đề chuẩn)**, và **4 góc màn hình**.
  - **Click-through (`⌥⌘L`)**: Cho phép bấm chuột xuyên qua khung phụ đề vào cửa sổ họp bên dưới.
  - **Ẩn / Hiện nhanh (`⌥⌘C`)**: Phím tắt toàn cục ẩn hoặc hiện khung phụ đề mọi lúc.
- **Lưu & Xuất biên bản cuộc họp (Transcript)**:
  - Xem lại toàn bộ lịch sử cuộc họp theo thời gian thực, tìm kiếm, lọc theo người nói (`Họp` / `Tôi`), sao chép nhanh hoặc xuất ra `.md` / `.txt` (tự động lưu bản sao tại `~/Documents/TinyCaption/`).

## Tự biên dịch từ mã nguồn

Yêu cầu: macOS 13.0+, Xcode Command Line Tools (`swiftc`), và Rust (`rustup`). Script sẽ tự động tải mã nguồn `tinyasr` và bộ model offline ở lần chạy đầu tiên:

```bash
# Build nhanh cho máy hiện tại:
chmod +x build.sh package_release.sh
./build.sh

# Hoặc đóng gói bộ cài Universal (.dmg cho cả Intel + Apple Silicon):
./package_release.sh 1.0.0
```
