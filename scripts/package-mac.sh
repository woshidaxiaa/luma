#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION=0.1.7
BUILD=61
OUTPUT="${1:-$ROOT/dist}"
APP="$OUTPUT/Luma.app"
DMG="$OUTPUT/Luma-$VERSION-macos-universal.dmg"
if [[ -e "$APP" || -e "$DMG" ]]; then
    printf '输出已存在，请先移走旧发行产物：%s\n' "$OUTPUT" >&2
    exit 1
fi
mkdir -p "$OUTPUT"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/luma-package.XXXXXXXX")"
mkdir -p "$STAGE/Luma.iconset" "$STAGE/image/Luma.app/Contents/MacOS" "$STAGE/image/Luma.app/Contents/Resources"
APP_STAGE="$STAGE/image/Luma.app"

swift build --package-path "$ROOT" -c release --arch arm64 --arch x86_64
BIN_DIR="$(swift build --package-path "$ROOT" -c release --arch arm64 --arch x86_64 --show-bin-path)"
BIN="$BIN_DIR/Luma"
lipo "$BIN" -verify_arch arm64 x86_64
"$BIN" --self-check
"$BIN" --render-app-icon "$STAGE/app-icon.png"
for POINTS in 16 32 128 256 512; do
    sips -z "$POINTS" "$POINTS" "$STAGE/app-icon.png" --out "$STAGE/Luma.iconset/icon_${POINTS}x${POINTS}.png" >/dev/null
    sips -z "$((POINTS * 2))" "$((POINTS * 2))" "$STAGE/app-icon.png" --out "$STAGE/Luma.iconset/icon_${POINTS}x${POINTS}@2x.png" >/dev/null
done
iconutil -c icns "$STAGE/Luma.iconset" -o "$APP_STAGE/Contents/Resources/AppIcon.icns"
cp "$BIN" "$APP_STAGE/Contents/MacOS/Luma"
cp "$ROOT/Resources/ThirdParty.txt" "$APP_STAGE/Contents/Resources/ThirdParty.txt"
ditto "$ROOT/Resources/Collector" "$APP_STAGE/Contents/Resources/Collector"
python3 "$ROOT/scripts/prepare-collector-runtime.py" "$APP_STAGE/Contents/Resources/CollectorRuntime"
RUNTIME="$APP_STAGE/Contents/Resources/CollectorRuntime"
PYTHONHOME="$RUNTIME" "$RUNTIME/bin/python3.14" -sSPB "$ROOT/scripts/check-collector.py"
cp "$ROOT/LICENSE" "$APP_STAGE/Contents/Resources/LICENSE"
cp "$ROOT/README.md" "$APP_STAGE/Contents/Resources/README.md"
cat > "$APP_STAGE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Luma</string>
<key>CFBundleDisplayName</key><string>Luma</string>
<key>CFBundleIdentifier</key><string>io.github.woshidaxiaa.luma</string>
<key>CFBundleExecutable</key><string>Luma</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$BUILD</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
plutil -lint "$APP_STAGE/Contents/Info.plist"
# 公开测试构建；临时签名不等同于 Developer ID 签名或 Apple 公证。
codesign --force --sign - "$APP_STAGE"
codesign --verify --deep --strict "$APP_STAGE"
"$APP_STAGE/Contents/MacOS/Luma" --check-menu-icons
"$APP_STAGE/Contents/MacOS/Luma" --self-check
"$APP_STAGE/Contents/MacOS/Luma" --check-collector
ln -s /Applications "$STAGE/image/Applications"
hdiutil create -volname "Luma" -srcfolder "$STAGE/image" -format UDZO "$DMG"
hdiutil verify "$DMG"
ditto "$APP_STAGE" "$APP"
(cd "$OUTPUT" && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256")
printf '应用：%s\n磁盘映像：%s\n' "$APP" "$DMG"
# 保留本次临时目录，避免脚本误删任何用户文件。
printf '本次构建临时目录：%s\n' "$STAGE"
