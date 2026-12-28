#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SDK="${DIT_MACOS_SDK:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}"
if [[ ! -d "$SDK" ]]; then
    SDK="$(xcrun --show-sdk-path)"
fi

UNIVERSAL=0
for arg in "$@"; do
    case "$arg" in
        --universal) UNIVERSAL=1 ;;
    esac
done

OUT_BUNDLE="$ROOT_DIR/build/DITAudioCapture.driver"
rm -rf "$OUT_BUNDLE"
mkdir -p "$OUT_BUNDLE/Contents/MacOS"

CFLAGS="-O2 -Wall -Wextra -Werror -std=c11 -mmacosx-version-min=13.0 -isysroot $SDK"
LDFLAGS="-bundle -framework CoreAudio -framework CoreFoundation -Wl,-exported_symbol,_DITAudioCapture_Create"

if [[ "$UNIVERSAL" -eq 1 ]]; then
    clang $CFLAGS -arch arm64 "$ROOT_DIR/AudioDriver/DITAudioCapture.c" $LDFLAGS -o "$OUT_BUNDLE/Contents/MacOS/DITAudioCapture.arm64"
    clang $CFLAGS -arch x86_64 "$ROOT_DIR/AudioDriver/DITAudioCapture.c" $LDFLAGS -o "$OUT_BUNDLE/Contents/MacOS/DITAudioCapture.x86_64"
    lipo -create "$OUT_BUNDLE/Contents/MacOS/DITAudioCapture.arm64" "$OUT_BUNDLE/Contents/MacOS/DITAudioCapture.x86_64" \
        -output "$OUT_BUNDLE/Contents/MacOS/DITAudioCapture"
    rm -f "$OUT_BUNDLE/Contents/MacOS/DITAudioCapture.arm64" "$OUT_BUNDLE/Contents/MacOS/DITAudioCapture.x86_64"
else
    clang $CFLAGS "$ROOT_DIR/AudioDriver/DITAudioCapture.c" $LDFLAGS -o "$OUT_BUNDLE/Contents/MacOS/DITAudioCapture"
fi

cp "$ROOT_DIR/AudioDriver/Info.plist" "$OUT_BUNDLE/Contents/Info.plist"
plutil -lint "$OUT_BUNDLE/Contents/Info.plist" >/dev/null
codesign -s - --force --deep "$OUT_BUNDLE"
xattr -dr com.apple.quarantine "$OUT_BUNDLE" 2>/dev/null || true

echo "Built $OUT_BUNDLE"
lipo -info "$OUT_BUNDLE/Contents/MacOS/DITAudioCapture"
