#!/bin/bash
set -euo pipefail

DST_DRIVER="/Library/Audio/Plug-Ins/HAL/DITAudioCapture.driver"
if [[ ! -d "$DST_DRIVER" ]]; then
    echo "未安装 DIT 的声音采集驱动。"
    exit 0
fi

echo "正在卸载「DIT 的声音采集」虚拟音频驱动（需管理员密码，全机声音将短暂中断约 2 秒）..."
sudo rm -rf "$DST_DRIVER"
sudo launchctl kickstart -kp system/com.apple.audio.coreaudiod 2>/dev/null || sudo killall coreaudiod 2>/dev/null || true
echo "✅ 已卸载 DIT 的声音采集。"
