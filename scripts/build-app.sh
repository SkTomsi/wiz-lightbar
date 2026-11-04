#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="$(tr -d '\n' < VERSION)"
APP="$(pwd)/dist/Lightbar.app"
BUILD_PATH="${TMPDIR:-/private/tmp}/lightbar-release"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
ARCH="${ARCH:-native}"
if [[ "$ARCH" == "universal" ]]; then
  for TARGET_ARCH in arm64 x86_64; do
    swift build -c release --arch "$TARGET_ARCH" --scratch-path "$BUILD_PATH-$TARGET_ARCH"
    BIN_PATH="$(swift build -c release --arch "$TARGET_ARCH" --scratch-path "$BUILD_PATH-$TARGET_ARCH" --show-bin-path)"
    cp "$BIN_PATH/WizBar" "$APP/Contents/MacOS/WizBar-$TARGET_ARCH"
  done
  lipo -create "$APP/Contents/MacOS/WizBar-arm64" "$APP/Contents/MacOS/WizBar-x86_64" -output "$APP/Contents/MacOS/WizBar"
  rm "$APP/Contents/MacOS/WizBar-arm64" "$APP/Contents/MacOS/WizBar-x86_64"
else
  swift build -c release --scratch-path "$BUILD_PATH"
  BIN_PATH="$(swift build -c release --scratch-path "$BUILD_PATH" --show-bin-path)"
  cp "$BIN_PATH/WizBar" "$APP/Contents/MacOS/WizBar"
fi
cp assets/Lightbar.icns "$APP/Contents/Resources/Lightbar.icns"
cp LICENSE THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Lightbar</string>
<key>CFBundleDisplayName</key><string>Lightbar</string>
<key>CFBundleIdentifier</key><string>local.wizbar.app</string>
<key>CFBundleExecutable</key><string>WizBar</string>
<key>CFBundleIconFile</key><string>Lightbar</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>2</string>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
<key>NSHumanReadableCopyright</key><string>Copyright © 2026 SkTomsi. MIT License.</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>NSLocalNetworkUsageDescription</key><string>Lightbar discovers and controls your WiZ smart lights on your local network.</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
if [[ -n "${SIGNING_IDENTITY:-}" ]]; then
  codesign --force --options runtime --timestamp --sign "$SIGNING_IDENTITY" "$APP"
else
  codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"
echo "Built Lightbar $VERSION: $APP"
