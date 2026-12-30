#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

VERSION="${1:-1.0.0}"
APP_NAME="TinyCaption"
DIST_DIR="$ROOT/dist"
STAGE_DIR="$ROOT/build/dmg-stage"
DMG_NAME="${APP_NAME}-${VERSION}-macOS-Universal.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"

echo "=== Building Universal Release ($VERSION) for Intel + Apple Silicon ==="
./build.sh --universal

rm -rf "$STAGE_DIR"
mkdir -p "$STAGE_DIR" "$DIST_DIR"

cp -R "$ROOT/$APP_NAME.app" "$STAGE_DIR/$APP_NAME.app"
ln -s /Applications "$STAGE_DIR/Applications"

cat > "$STAGE_DIR/HUONG_DAN_CAI_DAT.txt" << 'EOF'
HƯỚNG DẪN CÀI ĐẶT TINYCAPTION (OFFLINE LIVE CAPTION CHO MACOS)
===============================================================

1. Cài đặt:
   - Kéo biểu tượng "TinyCaption.app" thả vào thư mục "Applications".

2. Mở ứng dụng lần đầu trên máy Mac mới:
   - Vì ứng dụng được đóng gói offline cá nhân (không qua Apple App Store),
     nếu macOS hiện cảnh báo Gatekeeper khi mở lần đầu trên máy khác,
     hãy mở Terminal và chạy 1 dòng lệnh sau để gỡ cờ kiểm dịch tải về:

       xattr -cr /Applications/TinyCaption.app

   - Sau đó mở TinyCaption từ Applications như bình thường.

3. Cấp quyền lần đầu (System Settings -> Privacy & Security):
   - Screen & System Audio Recording: Bật cho TinyCaption để bắt âm thanh cuộc họp (Zoom / Meet / Teams).
     (Sau khi bật quyền này, thoát và mở lại TinyCaption 1 lần để có hiệu lực).
   - Microphone: Bật cho TinyCaption để bắt giọng nói của bạn.
   - Lưu ý khi CẬP NHẬT phiên bản mới đè lên bản cũ: Nếu bạn đã bật quyền trước đó mà macOS hỏi lại,
     hãy chạy lệnh sau trong Terminal để làm mới quyền cho bản mới rồi cấp lại 1 lần:
       tccutil reset ScreenCapture com.local.tinycaption.macos
       tccutil reset Microphone com.local.tinycaption.macos

4. Phím tắt nhanh mọi lúc:
   - Option + Command + C (⌥⌘C) : Ẩn / Hiện khung phụ đề
   - Option + Command + L (⌥⌘L) : Bật / Tắt Click-through (bấm chuột xuyên qua khung phụ đề)
EOF

rm -f "$DMG_PATH"
echo "=== Packaging compressed DMG installer: $DMG_PATH ==="
hdiutil create \
    -volname "$APP_NAME $VERSION" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$DMG_PATH"

rm -rf "$STAGE_DIR"

(cd "$DIST_DIR" && shasum -a 256 "$DMG_NAME" > SHA256SUMS.txt)

echo "=== Release Artifact Ready ==="
ls -lh "$DMG_PATH" "$DIST_DIR/SHA256SUMS.txt"
cat "$DIST_DIR/SHA256SUMS.txt"
