#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/build/Armoury Crate for Mac.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

clang -O -c "$ROOT/Sensors.m" -o "$ROOT/build/Sensors.o" -fobjc-arc -mmacosx-version-min=13.0

# 蓝牙开关辅助工具（独立进程调用私有 IOBluetooth 电源接口，主 App 不受其崩溃影响）
mkdir -p "$APP/Contents/Resources"
clang -O -mmacosx-version-min=13.0 -framework Foundation "$ROOT/BTHelper.m" -o "$APP/Contents/Resources/bt-helper"

swiftc -O -parse-as-library -swift-version 5 \
    -target x86_64-apple-macosx13.0 \
    "$ROOT"/*.swift "$ROOT/build/Sensors.o" \
    -o "$APP/Contents/MacOS/ArmouryCrateMac" \
    -framework SwiftUI -framework AppKit -framework IOKit \
    -framework CoreFoundation -framework CoreAudio -framework Combine

cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Assets/app.icns" "$APP/Contents/Resources/app.icns"
cp "$ROOT/Assets/rog-icon-menubar.png" "$APP/Contents/Resources/rog-icon-menubar.png"
# 首页主板图与产品资料图（若存在则拷入 Resources）
for img in bluetooth-glyph.png rog-eye-neon.png rog-sci-fi-board.png rog-z890-flagship.jpg rog-hero-board.jpg rog-hero-board.png rog-modern-icon.png; do
  [ -f "$ROOT/Assets/$img" ] && cp "$ROOT/Assets/$img" "$APP/Contents/Resources/$img"
done
codesign --force --deep --sign - "$APP" 2>/dev/null || true

echo "BUILD OK: $APP"
