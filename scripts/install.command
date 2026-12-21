#!/bin/bash
# SleepGuard 一键安装脚本 · One-click installer
# 双击运行：把同目录的 SleepGuard.app 装进「应用程序」，去掉隔离属性，并配置开机自启。
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
SRC="$DIR/SleepGuard.app"
LABEL="com.zhuyi.sleepguard"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

pause() {
    if [ -t 0 ]; then
        echo
        read -n 1 -s -r -p "按任意键关闭窗口 · Press any key to close..." || true
        echo
    fi
}

trap 'echo; echo "❌ 安装中断，请重试；如果反复失败，可以把上面的报错截图反馈到 GitHub Issues。"; pause; exit 1' ERR

echo "=============================================="
echo "  SleepGuard 安装程序 · Installer"
echo "=============================================="
echo

if [ ! -d "$SRC" ]; then
    echo "❌ 没找到 SleepGuard.app。"
    echo "   请确认 zip 已完整解压，并且 install.command 和 SleepGuard.app 在同一个文件夹里。"
    echo "   SleepGuard.app not found next to this script — please re-extract the zip."
    pause
    exit 1
fi

if [ -w /Applications ]; then
    DEST="/Applications/SleepGuard.app"
else
    DEST="$HOME/Applications/SleepGuard.app"
    mkdir -p "$HOME/Applications"
fi

echo "→ 退出旧版本（如果有）… · Quitting any running copy..."
osascript -e 'quit app "SleepGuard"' 2>/dev/null || true
sleep 1

echo "→ 安装到 $DEST … · Installing..."
rm -rf "$DEST"
ditto "$SRC" "$DEST"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
codesign --force --deep --sign - "$DEST" >/dev/null 2>&1 || true

echo "→ 配置开机自启… · Setting up launch at login..."
mkdir -p "$HOME/Library/LaunchAgents"
cat > "$PLIST" <<PLISTEOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$DEST/Contents/MacOS/SleepGuard</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>LimitLoadToSessionType</key>
    <string>Aqua</string>
    <key>ProcessType</key>
    <string>Interactive</string>
</dict>
</plist>
PLISTEOF

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
open "$DEST"

echo
echo "✅ 安装完成：$DEST"
echo "   已配置开机自启，菜单栏图标应该已经出现。"
echo "   Installed and set to launch at login."
pause
