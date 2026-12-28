#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT_DIR/Resources/Info.plist")"
VOL_NAME="DIT Auto Import"
DMG_NAME="DITAutoImport-v${VERSION}-Universal.dmg"
RW_DMG="$ROOT_DIR/build/DITAutoImport-rw.dmg"
FINAL_DMG="$ROOT_DIR/build/$DMG_NAME"
SHA_FILE="$ROOT_DIR/build/${DMG_NAME}.sha256"
STAGING="$ROOT_DIR/build/dmg-staging"

# 1. Build Universal .app (arm64 + x86_64)
"$ROOT_DIR/scripts/build-app.sh" --universal

APP_PATH="$ROOT_DIR/build/DITAutoImport.app"
echo "Verifying Universal binary architectures..."
lipo -info "$APP_PATH/Contents/MacOS/DITAutoImport"
lipo -info "$APP_PATH/Contents/Resources/Bin/HandBrakeCLI"
lipo -info "$APP_PATH/Contents/Resources/AudioDriver/DITAudioCapture.driver/Contents/MacOS/DITAudioCapture"

# 2. Prepare staging directory
rm -rf "$STAGING" "$RW_DMG" "$FINAL_DMG" "$SHA_FILE"
mkdir -p "$STAGING/.background"

cp -R "$APP_PATH" "$STAGING/DITAutoImport.app"
ln -s /Applications "$STAGING/Applications"
mkdir -p "$STAGING/声音驱动 (DIT 的声音采集)"
cp -R "$APP_PATH/Contents/Resources/AudioDriver/DITAudioCapture.driver" "$STAGING/声音驱动 (DIT 的声音采集)/DITAudioCapture.driver"
cat > "$STAGING/声音驱动 (DIT 的声音采集)/安装 DIT 的声音采集.command" << 'INSTEOF'
#!/bin/bash
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
SRC="$DIR/DITAudioCapture.driver"
DST="/Library/Audio/Plug-Ins/HAL/DITAudioCapture.driver"
echo "正在安装「DIT 的声音采集」48kHz 虚拟音频驱动（全机声音将短暂中断约 2 秒）..."
sudo rm -rf "$DST"
sudo cp -R "$SRC" "$DST"
sudo chown -R root:wheel "$DST"
sudo chmod -R a+rX "$DST"
sudo xattr -dr com.apple.quarantine "$DST" 2>/dev/null || true
sudo launchctl kickstart -kp system/com.apple.audio.coreaudiod 2>/dev/null || sudo killall coreaudiod 2>/dev/null || true
sleep 2
echo "✅ 安装完成！请在抖音直播伴侣麦克风列表中选择「DIT 的声音采集」。"
read -n 1 -s -r -p "按任意键关闭窗口..."
INSTEOF
cat > "$STAGING/声音驱动 (DIT 的声音采集)/卸载 DIT 的声音采集.command" << 'UNINSTEOF'
#!/bin/bash
set -euo pipefail
DST="/Library/Audio/Plug-Ins/HAL/DITAudioCapture.driver"
echo "正在卸载「DIT 的声音采集」驱动..."
sudo rm -rf "$DST"
sudo launchctl kickstart -kp system/com.apple.audio.coreaudiod 2>/dev/null || sudo killall coreaudiod 2>/dev/null || true
echo "✅ 卸载完成。"
read -n 1 -s -r -p "按任意键关闭窗口..."
UNINSTEOF
chmod +x "$STAGING/声音驱动 (DIT 的声音采集)/安装 DIT 的声音采集.command" "$STAGING/声音驱动 (DIT 的声音采集)/卸载 DIT 的声音采集.command"

if [[ -f "$APP_PATH/Contents/Resources/AppIcon.icns" ]]; then
    cp "$APP_PATH/Contents/Resources/AppIcon.icns" "$STAGING/.VolumeIcon.icns"
fi

swift "$ROOT_DIR/scripts/make_dmg_background.swift" "$STAGING/.background/background.png" "$VERSION"

cat > "$STAGING/首次安装必读 (README).txt" << EOF
DIT Auto Import v${VERSION} 安装说明
====================================

1. 安装方法
   将 DITAutoImport.app 拖入 Applications 文件夹，即可从「启动台 / 应用程序」运行。

2. 若首次打开提示“无法验证开发者 / 已损坏”（macOS Gatekeeper）
   因开源个人分发未购买 Apple 开发者公证证书，请按任一方式放行一次即可：
   - 方法 A：打开「终端 (Terminal)」，粘贴执行：
       xattr -dr com.apple.quarantine /Applications/DITAutoImport.app
   - 方法 B：在「应用程序」中按住 Control 键点击 DITAutoImport.app → 打开 → 仍要打开
     （或打开「系统设置 → 隐私与安全性 → 仍要打开」）。

3. 安全承诺
   - 源存储卡全程只读扫描，绝不修改、删除或覆盖源卡上的任何照片或视频。
   - 导入时先暂存到 .partial 目录，核对文件数量、字节数并进行抽样校验，通过后再原子改名。
   - 完整源代码与说明请见项目 GitHub 开源仓库。
EOF

# Headless builders without a mountable virtual disk can generate HFS+ directly.
if [[ "${DIT_DMG_NO_MOUNT:-0}" == 1 ]]; then
    hdiutil makehybrid -hfs -hfs-volume-name "$VOL_NAME" -hfs-openfolder "$STAGING" \
        -o "$RW_DMG" "$STAGING" >/dev/null
else
# 3. Compute DMG size with generous HFS+ headroom
STAGE_MB="$(du -sm "$STAGING" | awk '{print $1}')"
DMG_MB=$((STAGE_MB + 64))

hdiutil create \
    -volname "$VOL_NAME" \
    -srcfolder "$STAGING" \
    -ov \
    -fs HFS+ \
    -fsargs "-c c=64,a=16,e=16" \
    -format UDRW \
    -size "${DMG_MB}m" \
    "$RW_DMG" >/dev/null

# 4. Mount RW DMG, activate custom volume icon, optionally style Finder view
MOUNT_DIR="$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG" | awk '/\/Volumes\// {for(i=3;i<=NF;i++) printf $i (i==NF?"":" "); print ""}' | head -n 1)"
if [[ -z "$MOUNT_DIR" || ! -d "$MOUNT_DIR" ]]; then
    echo "Failed to mount RW DMG" >&2
    exit 1
fi

if command -v SetFile >/dev/null 2>&1 || [[ -x /usr/bin/SetFile ]]; then
    SETFILE_BIN="$(command -v SetFile || echo /usr/bin/SetFile)"
    "$SETFILE_BIN" -a C "$MOUNT_DIR" || true
    if [[ -f "$MOUNT_DIR/.VolumeIcon.icns" ]]; then
        "$SETFILE_BIN" -a V "$MOUNT_DIR/.VolumeIcon.icns" || true
    fi
fi

# Best-effort Finder window styling (skipped cleanly in headless / non-GUI contexts)
if pgrep -x Finder >/dev/null 2>&1; then
    osascript -e '
        with timeout of 8 seconds
            tell application "Finder"
                tell disk "DIT Auto Import"
                    open
                    set current view of container window to icon view
                    set toolbar visible of container window to false
                    set statusbar visible of container window to false
                    set the bounds of container window to {180, 140, 840, 560}
                    set opts to the icon view options of container window
                    set arrangement of opts to not arranged
                    set icon size of opts to 108
                    set background picture of opts to file ".background:background.png"
                    set position of item "DITAutoImport.app" of container window to {175, 200}
                    set position of item "Applications" of container window to {485, 200}
                    set position of item "首次安装必读 (README).txt" of container window to {330, 325}
                    close
                    open
                    update without registering applications
                    delay 1
                    close
                end tell
            end tell
        end timeout
    ' 2>/dev/null || true
fi

sync
sleep 1
hdiutil detach "$MOUNT_DIR" -quiet || hdiutil detach "$MOUNT_DIR" -force -quiet

fi

# 5. Convert to compressed read-only UDZO DMG and generate SHA-256 checksum
hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$FINAL_DMG" >/dev/null
rm -f "$RW_DMG"
rm -rf "$STAGING"

codesign -s - --force "$FINAL_DMG" 2>/dev/null || true
xattr -dr com.apple.quarantine "$FINAL_DMG" 2>/dev/null || true

hdiutil verify "$FINAL_DMG" >/dev/null
(cd "$ROOT_DIR/build" && shasum -a 256 "$DMG_NAME" > "${DMG_NAME}.sha256")

ls -lh "$FINAL_DMG" "$SHA_FILE"
cat "$SHA_FILE"
