#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

swift build -c release --product dit-fixtures
BIN_DIR="$(swift build -c release --show-bin-path)"
FIX_BIN="$BIN_DIR/dit-fixtures"

OUT_DIR="$ROOT_DIR/build/test-volumes"
mkdir -p "$OUT_DIR"

create_volume() {
    local vol_name="$1"
    local cmd_name="$2"
    local dmg_path="$OUT_DIR/${vol_name}.dmg"
    local stage_dir="$OUT_DIR/stage_${vol_name}"

    hdiutil detach "/Volumes/${vol_name}" -force >/dev/null 2>&1 || true
    rm -rf "$stage_dir" "$dmg_path"
    mkdir -p "$stage_dir"

    "$FIX_BIN" "$cmd_name" "$stage_dir"

    hdiutil create -size 40m -fs ExFAT -volname "$vol_name" -ov "$dmg_path" >/dev/null
    hdiutil attach "$dmg_path" -nobrowse >/dev/null
    cp -R "$stage_dir"/. "/Volumes/${vol_name}/"
    sync
    echo "Mounted /Volumes/${vol_name} (from $dmg_path)"
}

create_volume "A6700TEST" "make-a6700"
create_volume "POCKET4TEST" "make-pocket4"
