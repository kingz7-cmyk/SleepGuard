#!/bin/bash
# 安装到 /Applications 并配置开机自启
#   ./scripts/install.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/build/SleepGuard.app"
LABEL="com.zhuyi.sleepguard"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

[ -d "$SRC" ] || { echo "先运行 ./scripts/build-app.sh"; exit 1; }

if [ -w /Applications ]; then
    DEST="/Applications/SleepGuard.app"
else
    DEST="$HOME/Applications/SleepGuard.app"
    mkdir -p "$HOME/Applications"
fi

osascript -e 'quit app "SleepGuard"' 2>/dev/null || true
sleep 1
rm -rf "$DEST"
ditto "$SRC" "$DEST"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
codesign --force --deep --sign - "$DEST" >/dev/null 2>&1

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
    <string>Interactive</key>
</dict>
</plist>
PLISTEOF

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
open "$DEST"

echo "已安装到 $DEST，并配置开机自启。"
