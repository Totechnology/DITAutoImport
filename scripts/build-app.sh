#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

UNIVERSAL=0
SYNC_DESKTOP=0

for arg in "$@"; do
    case "$arg" in
        --universal)
            UNIVERSAL=1
            ;;
        --sync-desktop)
            SYNC_DESKTOP=1
            ;;
        -h|--help)
            echo "Usage: ./scripts/build-app.sh [--universal] [--sync-desktop]"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            exit 1
            ;;
    esac
done

# Ensure HandBrakeCLI is present (fetched automatically if missing)
if [[ ! -x "$ROOT_DIR/Resources/Bin/HandBrakeCLI" ]]; then
    "$ROOT_DIR/scripts/fetch-handbrake-cli.sh"
fi

APP_DIR="$ROOT_DIR/build/DITAutoImport.app"
CACHED_ICNS="$ROOT_DIR/build/AppIcon-cached.icns"
if [[ -f "$APP_DIR/Contents/Resources/AppIcon.icns" && ! -f "$CACHED_ICNS" ]]; then
    cp "$APP_DIR/Contents/Resources/AppIcon.icns" "$CACHED_ICNS"
fi

# Resolve macOS 26.5 SDK automatically on macOS 27+ CommandLineTools where default SDK omits SwiftUIMacros
SWIFT_EXTRA_FLAGS=()
if [[ -n "${DIT_MACOS_SDK:-}" && -d "${DIT_MACOS_SDK}" ]]; then
    SWIFT_EXTRA_FLAGS=(--disable-sandbox --build-system native --sdk "${DIT_MACOS_SDK}")
elif [[ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]]; then
    SWIFT_EXTRA_FLAGS=(--disable-sandbox --build-system native --sdk "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk")
fi

# Build virtual audio loopback driver ("DIT 的声音采集")
if [[ "$UNIVERSAL" -eq 1 ]]; then
    "$ROOT_DIR/scripts/build-audio-driver.sh" --universal
else
    "$ROOT_DIR/scripts/build-audio-driver.sh"
fi

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources/Fonts" "$APP_DIR/Contents/Resources/Assets" "$APP_DIR/Contents/Resources/Bin" "$APP_DIR/Contents/Resources/AudioDriver"

if [[ "$UNIVERSAL" -eq 1 ]]; then
    echo "Building Universal Binary (arm64 + x86_64)..."
    swift build -c release "${SWIFT_EXTRA_FLAGS[@]}" --triple arm64-apple-macosx13.0 --product DITAutoImport
    swift build -c release "${SWIFT_EXTRA_FLAGS[@]}" --triple x86_64-apple-macosx13.0 --product DITAutoImport
    ARM_BIN="$ROOT_DIR/.build/arm64-apple-macosx/release/DITAutoImport"
    X64_BIN="$ROOT_DIR/.build/x86_64-apple-macosx/release/DITAutoImport"
    lipo -create "$ARM_BIN" "$X64_BIN" -output "$APP_DIR/Contents/MacOS/DITAutoImport"
else
    swift build -c release "${SWIFT_EXTRA_FLAGS[@]}" --product DITAutoImport
    BIN_DIR="$(swift build -c release "${SWIFT_EXTRA_FLAGS[@]}" --show-bin-path)"
    cp "$BIN_DIR/DITAutoImport" "$APP_DIR/Contents/MacOS/DITAutoImport"
fi

chmod +x "$APP_DIR/Contents/MacOS/DITAutoImport"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
echo -n "APPL????" > "$APP_DIR/Contents/PkgInfo"

# Bundle Google Sans fonts
if compgen -G "$ROOT_DIR/Resources/Fonts/*.ttf" > /dev/null; then
    cp "$ROOT_DIR/Resources/Fonts/"*.ttf "$APP_DIR/Contents/Resources/Fonts/"
fi

# Bundle Nano Banana / Braun PNG assets
if compgen -G "$ROOT_DIR/Resources/Assets/*.png" > /dev/null; then
    cp "$ROOT_DIR/Resources/Assets/"*.png "$APP_DIR/Contents/Resources/Assets/"
fi

# Bundle HandBrakeCLI binary
cp "$ROOT_DIR/Resources/Bin/HandBrakeCLI" "$APP_DIR/Contents/Resources/Bin/HandBrakeCLI"
chmod +x "$APP_DIR/Contents/Resources/Bin/HandBrakeCLI"
xattr -dr com.apple.quarantine "$APP_DIR/Contents/Resources/Bin/HandBrakeCLI" 2>/dev/null || true
codesign -s - --force "$APP_DIR/Contents/Resources/Bin/HandBrakeCLI"

# Bundle DITAudioCapture.driver ("DIT 的声音采集")
if [[ -d "$ROOT_DIR/build/DITAudioCapture.driver" ]]; then
    cp -R "$ROOT_DIR/build/DITAudioCapture.driver" "$APP_DIR/Contents/Resources/AudioDriver/DITAudioCapture.driver"
    xattr -dr com.apple.quarantine "$APP_DIR/Contents/Resources/AudioDriver/DITAudioCapture.driver" 2>/dev/null || true
    codesign -s - --force --deep "$APP_DIR/Contents/Resources/AudioDriver/DITAudioCapture.driver"
fi

# Generate AppIcon.icns from app_icon.png (fallback to cached verified icns if iconutil fails on beta SDK)
APP_ICON_SRC="$ROOT_DIR/Resources/Assets/app_icon.png"
if [[ -f "$APP_ICON_SRC" ]]; then
    ICONSET_DIR="$ROOT_DIR/build/AppIcon.iconset"
    rm -rf "$ICONSET_DIR"
    mkdir -p "$ICONSET_DIR"
    sips -z 16 16     "$APP_ICON_SRC" --out "$ICONSET_DIR/icon_16x16.png" >/dev/null
    sips -z 32 32     "$APP_ICON_SRC" --out "$ICONSET_DIR/icon_16x16@2x.png" >/dev/null
    sips -z 32 32     "$APP_ICON_SRC" --out "$ICONSET_DIR/icon_32x32.png" >/dev/null
    sips -z 64 64     "$APP_ICON_SRC" --out "$ICONSET_DIR/icon_32x32@2x.png" >/dev/null
    sips -z 128 128   "$APP_ICON_SRC" --out "$ICONSET_DIR/icon_128x128.png" >/dev/null
    sips -z 256 256   "$APP_ICON_SRC" --out "$ICONSET_DIR/icon_128x128@2x.png" >/dev/null
    sips -z 256 256   "$APP_ICON_SRC" --out "$ICONSET_DIR/icon_256x256.png" >/dev/null
    sips -z 512 512   "$APP_ICON_SRC" --out "$ICONSET_DIR/icon_256x256@2x.png" >/dev/null
    sips -z 512 512   "$APP_ICON_SRC" --out "$ICONSET_DIR/icon_512x512.png" >/dev/null
    sips -z 1024 1024 "$APP_ICON_SRC" --out "$ICONSET_DIR/icon_512x512@2x.png" >/dev/null
    if ! iconutil -c icns "$ICONSET_DIR" -o "$APP_DIR/Contents/Resources/AppIcon.icns" 2>/dev/null; then
        if [[ -f "$CACHED_ICNS" ]]; then
            echo "iconutil unavailable; reusing verified cached AppIcon.icns"
            cp "$CACHED_ICNS" "$APP_DIR/Contents/Resources/AppIcon.icns"
        else
            echo "Failed to generate AppIcon.icns and no cached fallback found" >&2
            exit 1
        fi
    else
        cp "$APP_DIR/Contents/Resources/AppIcon.icns" "$CACHED_ICNS"
    fi
    rm -rf "$ICONSET_DIR"
fi

codesign -s - --force "$APP_DIR"
xattr -dr com.apple.quarantine "$APP_DIR" 2>/dev/null || true

if [[ "$SYNC_DESKTOP" -eq 1 ]]; then
    DESKTOP_APP="$HOME/Desktop/DITAutoImport.app"
    rm -rf "$DESKTOP_APP"
    cp -R "$APP_DIR" "$DESKTOP_APP"
    xattr -dr com.apple.quarantine "$DESKTOP_APP" 2>/dev/null || true
    echo "Built $APP_DIR and synced to $DESKTOP_APP"
else
    echo "Built $APP_DIR"
fi
