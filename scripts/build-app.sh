#!/bin/bash
# 构建 SleepGuard.app
#   ./scripts/build-app.sh            # 本机架构
#   UNIVERSAL=1 ./scripts/build-app.sh # arm64 + x86_64
#
# 注意：codesign 需要 APFS。仓库放在 ExFAT 外置盘上时，
# 会先在中转目录里完成签名，再拷回 build/ 并清掉 ._ 附属文件。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

if [ "${UNIVERSAL:-0}" = "1" ]; then
    swift build -c release --arch arm64 --arch x86_64
    BIN="$ROOT/.build/apple/Products/Release/SleepGuard"
else
    swift build -c release
    BIN="$ROOT/.build/release/SleepGuard"
fi

FS="$(df -T "$ROOT" 2>/dev/null | awk 'NR==2{print $2}')"
if [ "$FS" = "apfs" ]; then
    APP="$ROOT/build/SleepGuard.app"
    CLEANUP=""
else
    CLEANUP="$(mktemp -d /tmp/sleepguard-build.XXXXXX)"
    APP="$CLEANUP/SleepGuard.app"
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SleepGuard"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

# 本地 ad-hoc 签名，够本机运行；对外分发需要 Developer ID 与公证
codesign --force --deep --sign - "$APP" >/dev/null

if [ -n "$CLEANUP" ]; then
    mkdir -p "$ROOT/build"
    rm -rf "$ROOT/build/SleepGuard.app"
    ditto "$APP" "$ROOT/build/SleepGuard.app"
    xattr -cr "$ROOT/build/SleepGuard.app" 2>/dev/null || true
    # ExFAT 会为每个文件生成 ._xxx 附属文件，别把垃圾带进发版包
    find "$ROOT/build/SleepGuard.app" -name '._*' -delete 2>/dev/null || true
    find "$ROOT/build/SleepGuard.app" -name '.__*' -delete 2>/dev/null || true
    rm -rf "$CLEANUP"
    APP="$ROOT/build/SleepGuard.app"
fi

echo "构建完成: $APP"
