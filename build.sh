#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

UNIVERSAL=0
if [[ "${1:-}" == "--universal" ]]; then
    UNIVERSAL=1
fi

export PATH="$HOME/.cargo/bin:$PATH"
export MACOSX_DEPLOYMENT_TARGET=13.0

APP_NAME="TinyCaption"
APP_BUNDLE="$ROOT/$APP_NAME.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RES_DIR="$CONTENTS/Resources"
BUILD_DIR="$ROOT/build"

mkdir -p "$MACOS_DIR" "$RES_DIR/models" "$BUILD_DIR" "$ROOT/Resources/models"

# 1. Bootstrap tinyasr-src if missing (for fresh git clones)
if [ ! -d "$ROOT/tinyasr-src" ]; then
    echo "Fetching tinyasr Rust/C engine source..."
    git clone --depth 1 --filter=blob:none --sparse https://github.com/dkaraush/tinyasr.git "$ROOT/tinyasr-src"
    (cd "$ROOT/tinyasr-src" && git sparse-checkout set src include)
fi

# 2. Bootstrap offline models if missing (for fresh git clones)
REMOTE_MODELS="https://raw.githubusercontent.com/dkaraush/tinyasr/main/models"
for f in en-ru-uk.tzf vi.tzf silero_vad.onnx tinypar.tpar tinylid.bin; do
    if [ ! -f "$ROOT/Resources/models/$f" ]; then
        echo "Downloading and unpacking offline model: $f..."
        curl -fSL "$REMOTE_MODELS/$f.gz" | gunzip -c > "$ROOT/Resources/models/$f"
    fi
done

# 3. Generate AppIcon.icns if missing
if [ ! -f "$ROOT/Resources/AppIcon.icns" ]; then
    echo "Generating AppIcon.icns..."
    ICONSET="$BUILD_DIR/AppIcon.iconset"
    rm -rf "$ICONSET"
    swift "$ROOT/scripts/generate_icon.swift" "$ICONSET"
    iconutil -c icns "$ICONSET" -o "$ROOT/Resources/AppIcon.icns"
    rm -rf "$ICONSET"
fi

SWIFT_SOURCES=(
    "$ROOT/Sources/Models/AppModels.swift"
    "$ROOT/Sources/Engine/BilingualASREngine.swift"
    "$ROOT/Sources/Audio/AudioCaptureManager.swift"
    "$ROOT/Sources/UI/CaptionOverlayView.swift"
    "$ROOT/Sources/UI/CaptionOverlayWindow.swift"
    "$ROOT/Sources/UI/TranscriptAndSettingsWindows.swift"
    "$ROOT/Sources/App/AppDelegate.swift"
    "$ROOT/Sources/App/main.swift"
)

SWIFT_FRAMEWORKS=(
    -framework AppKit
    -framework SwiftUI
    -framework AVFoundation
    -framework ScreenCaptureKit
    -framework CoreMedia
    -framework Carbon
)

build_arch() {
    local rust_target="$1"
    local swift_target="$2"
    local out_bin="$3"

    if command -v rustup >/dev/null 2>&1; then
        if ! rustup target list --installed | grep -qx "$rust_target"; then
            echo "Adding Rust target $rust_target..."
            rustup target add "$rust_target"
        fi
    fi

    local lib_path="$ROOT/tinyasr-src/target/$rust_target/release/libtinyasr.a"
    if [ ! -f "$lib_path" ]; then
        echo "Compiling libtinyasr.a for $rust_target..."
        (cd "$ROOT/tinyasr-src" && cargo build --release --features c-api --target "$rust_target")
    fi

    echo "Compiling Swift binary for $swift_target..."
    swiftc \
        -O \
        -target "$swift_target" \
        -import-objc-header "$ROOT/Sources/Bridge/TinyASRBridge.h" \
        "${SWIFT_SOURCES[@]}" \
        "$lib_path" \
        "${SWIFT_FRAMEWORKS[@]}" \
        -o "$out_bin"
}

if [ "$UNIVERSAL" -eq 1 ]; then
    build_arch "x86_64-apple-darwin" "x86_64-apple-macosx13.0" "$BUILD_DIR/${APP_NAME}-x86_64"
    build_arch "aarch64-apple-darwin" "arm64-apple-macosx13.0" "$BUILD_DIR/${APP_NAME}-arm64"
    echo "Creating Universal (arm64 + x86_64) Mach-O executable..."
    lipo -create \
        "$BUILD_DIR/${APP_NAME}-x86_64" \
        "$BUILD_DIR/${APP_NAME}-arm64" \
        -output "$MACOS_DIR/$APP_NAME"
    lipo -info "$MACOS_DIR/$APP_NAME"
else
    HOST_ARCH="$(uname -m)"
    if [ "$HOST_ARCH" = "arm64" ]; then
        build_arch "aarch64-apple-darwin" "arm64-apple-macosx13.0" "$MACOS_DIR/$APP_NAME"
    else
        # Reuse default target/release if already built, otherwise target-specific
        if [ -f "$ROOT/tinyasr-src/target/release/libtinyasr.a" ]; then
            echo "Compiling Swift native executable ($HOST_ARCH)..."
            swiftc \
                -O \
                -target x86_64-apple-macosx13.0 \
                -import-objc-header "$ROOT/Sources/Bridge/TinyASRBridge.h" \
                "${SWIFT_SOURCES[@]}" \
                "$ROOT/tinyasr-src/target/release/libtinyasr.a" \
                "${SWIFT_FRAMEWORKS[@]}" \
                -o "$MACOS_DIR/$APP_NAME"
        else
            build_arch "x86_64-apple-darwin" "x86_64-apple-macosx13.0" "$MACOS_DIR/$APP_NAME"
        fi
    fi
fi

cp "$ROOT/Resources/Info.plist" "$CONTENTS/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$RES_DIR/AppIcon.icns"

echo "Bundling offline models into $APP_NAME.app..."
for f in en-ru-uk.tzf vi.tzf silero_vad.onnx tinypar.tpar tinylid.bin; do
    if [ ! -f "$RES_DIR/models/$f" ]; then
        cp "$ROOT/Resources/models/$f" "$RES_DIR/models/$f"
    fi
done

codesign --force --deep --sign - "$APP_BUNDLE"

echo "Built successfully: $APP_BUNDLE"
