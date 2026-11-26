#!/bin/bash
# 把 SPM 产物打包成可双击运行的 output/pspe.app
set -euo pipefail

cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
APP_NAME="pspe"
BUNDLE_ID="app.pspe.splash"
VERSION="0.1.0"
DIST="../output"
APP="$DIST/$APP_NAME.app"
SCRATCH="$DIST/.build"

echo "==> 构建（${CONFIG}）"
swift build --scratch-path "$SCRATCH" -c "$CONFIG" --product pspeApp
swift build --scratch-path "$SCRATCH" -c "$CONFIG" --product pspe-cli

BIN_DIR="$(swift build --scratch-path "$SCRATCH" -c "$CONFIG" --show-bin-path)"

echo "==> 生成 macOS 应用图标"
ICON_TMP="$(mktemp -d "${TMPDIR:-/tmp}/pspe-icon.XXXXXX")"
trap 'rm -rf -- "$ICON_TMP"' EXIT
ICONSET="$ICON_TMP/AppIcon.iconset"
mkdir "$ICONSET"
for size in 16 32 128 256 512; do
    retina=$((size * 2))
    sips -z "$size" "$size" assets/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    sips -z "$retina" "$retina" assets/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil --convert icns --output "$ICON_TMP/AppIcon.icns" "$ICONSET"

echo "==> 组装 $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN_DIR/pspeApp" "$APP/Contents/MacOS/pspeApp"
cp "$BIN_DIR/pspe-cli" "$APP/Contents/MacOS/pspe"
cp "$ICON_TMP/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>pspeApp</string>
    <key>CFBundleIdentifier</key>
    <string>app.pspe.splash</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon.icns</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>pspe</string>
    <key>CFBundleDisplayName</key>
    <string>pspe</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
</dict>
</plist>
PLIST

# 版本号占位替换，避免模板里再写一遍
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" "$APP/Contents/Info.plist"

echo "==> ad-hoc 签名"
# 先签嵌套的 CLI，否则外层 bundle 签名会因未签名的子组件失败
codesign --force --sign - "$APP/Contents/MacOS/pspe"
codesign --force --sign - "$APP"
codesign --verify --verbose=2 "$APP"

echo
echo "✅ 完成：$APP"
echo "   双击运行，或：open \"$APP\""
echo "   CLI：\"$APP/Contents/MacOS/pspe\" list"
