#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TARGET_BIN="$ROOT_DIR/Resources/Bin/HandBrakeCLI"
HB_VERSION="1.11.2"
HB_URL="https://github.com/HandBrake/HandBrake/releases/download/${HB_VERSION}/HandBrakeCLI-${HB_VERSION}.dmg"

if [[ -x "$TARGET_BIN" ]]; then
    echo "HandBrakeCLI already present at $TARGET_BIN"
    exit 0
fi

mkdir -p "$(dirname "$TARGET_BIN")"
TMP_DIR="$(mktemp -d)"
DMG_FILE="$TMP_DIR/HandBrakeCLI.dmg"
MOUNT_DIR=""

cleanup() {
    if [[ -n "$MOUNT_DIR" && -d "$MOUNT_DIR" ]]; then
        hdiutil detach "$MOUNT_DIR" -quiet || hdiutil detach "$MOUNT_DIR" -force -quiet || true
    fi
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

echo "Downloading official HandBrakeCLI ${HB_VERSION} (Universal x86_64+arm64)..."
curl -fL --http1.1 --retry 3 "$HB_URL" -o "$DMG_FILE"

MOUNT_DIR="$(hdiutil attach "$DMG_FILE" -nobrowse -readonly | awk '/\/Volumes\// {for(i=3;i<=NF;i++) printf $i (i==NF?"":" "); print ""}' | head -n 1)"
if [[ -z "$MOUNT_DIR" || ! -f "$MOUNT_DIR/HandBrakeCLI" ]]; then
    echo "Failed to locate HandBrakeCLI inside downloaded DMG" >&2
    exit 1
fi

cp "$MOUNT_DIR/HandBrakeCLI" "$TARGET_BIN"
chmod +x "$TARGET_BIN"
xattr -dr com.apple.quarantine "$TARGET_BIN" 2>/dev/null || true
codesign -s - --force "$TARGET_BIN"

echo "Fetched and signed HandBrakeCLI -> $TARGET_BIN"
