#!/bin/zsh
set -euo pipefail
ROOT="${0:A:h}"
APP="$ROOT/TypeCounter.app"
mkdir -p "$APP/Contents/MacOS"

cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>TypeCounter</string>
    <key>CFBundleDisplayName</key><string>打字字数统计</string>
    <key>CFBundleIdentifier</key><string>com.kyle.typecounter</string>
    <key>CFBundleExecutable</key><string>TypeCounter</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSUIElement</key><true/>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
</dict>
</plist>
EOF

# 生成 AppIcon.icns
mkdir -p "$APP/Contents/Resources" "$ROOT/build"
swiftc -O -swift-version 5 -framework AppKit "$ROOT/scripts/make_icon.swift" -o "$ROOT/build/make_icon"
"$ROOT/build/make_icon" "$ROOT/build/AppIcon.iconset"
iconutil -c icns -o "$APP/Contents/Resources/AppIcon.icns" "$ROOT/build/AppIcon.iconset"

swiftc -O -swift-version 5 \
  -framework AppKit -framework SwiftUI -framework ApplicationServices \
  -framework Carbon -framework CoreGraphics \
  "$ROOT/src/Stats.swift" "$ROOT/src/Monitor.swift" "$ROOT/src/main.swift" \
  -o "$APP/Contents/MacOS/TypeCounter"

codesign --force --deep -s - "$APP"

# 生成 dmg（含 /Applications 快捷方式，拖入即安装）
STAGING="$ROOT/build/dmg_staging"
rm -rf "$STAGING"
mkdir -p "$STAGING"
ditto "$APP" "$STAGING/TypeCounter.app"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "TypeCounter" -srcfolder "$STAGING" -ov -format UDZO "$ROOT/TypeCounter.dmg"

mkdir -p "$ROOT/dist"
cp "$ROOT/TypeCounter.dmg" "$ROOT/dist/TypeCounter.dmg"

echo "Built: $APP"
echo "Built: $ROOT/TypeCounter.dmg"
