#!/bin/bash
set -euo pipefail

SRC_DRIVER="${1:-$(cd "$(dirname "$0")/.." && pwd)/build/DITAudioCapture.driver}"
DST_DIR="/Library/Audio/Plug-Ins/HAL"
DST_DRIVER="$DST_DIR/DITAudioCapture.driver"

if [[ ! -d "$SRC_DRIVER" ]]; then
    echo "找不到驱动包：$SRC_DRIVER" >&2
    exit 1
fi

echo "正在安装「DIT 的声音采集」虚拟音频驱动（需输入系统管理员密码，安装期间全机声音将短暂中断约 2 秒）..."
sudo rm -rf "$DST_DRIVER"
sudo cp -R "$SRC_DRIVER" "$DST_DRIVER"
sudo chown -R root:wheel "$DST_DRIVER"
sudo chmod -R a+rX "$DST_DRIVER"
sudo xattr -dr com.apple.quarantine "$DST_DRIVER" 2>/dev/null || true
sudo launchctl kickstart -kp system/com.apple.audio.coreaudiod 2>/dev/null || sudo killall coreaudiod 2>/dev/null || true

echo "安装完成。等待系统音频服务恢复..."
sleep 2
if system_profiler SPAudioDataType 2>/dev/null | grep -q "DIT 的声音采集"; then
    echo "✅ 已识别到系统虚拟音频设备：DIT 的声音采集"
else
    echo "⚠️ 已复制到 $DST_DRIVER，若系统尚未列出「DIT 的声音采集」，请重启 Mac 或确认安全策略（自签名 HAL 驱动在部分 macOS 版本可能被拦截）。"
fi
