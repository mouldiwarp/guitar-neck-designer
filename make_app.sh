#!/bin/zsh
# Builds a release binary, wraps it in "Neck Modeller.app" and installs it to ~/Applications
# (beside Fretboard Modeller 1.x, which it leaves alone)
# so Spotlight can find it. Usage: ./make_app.sh [destination-dir]
set -euo pipefail
cd "$(dirname "$0")"
DEST="${1:-$HOME/Applications}"
# Release builds: SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" signs with the hardened runtime and a
# secure timestamp, which notarization requires. UNIVERSAL=1 builds for Apple Silicon and Intel. BUNDLE_ID overrides
# the bundle identifier. With none of these set it makes an ad-hoc signed, single-architecture local build.
SIGN="${SIGN_IDENTITY:--}"
BUNDLE_ID="${BUNDLE_ID:-local.neck.modeller}"
VERSION="${VERSION:-2.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
APP="$DEST/Neck Modeller.app"

ARCH_FLAGS=()
[ "${UNIVERSAL:-0}" = 1 ] && ARCH_FLAGS=(--arch arm64 --arch x86_64)
swift build -c release "${ARCH_FLAGS[@]}"
BIN="$(swift build -c release "${ARCH_FLAGS[@]}" --show-bin-path)/FretboardApp"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/FretboardApp"
[ -f Resources/AppIcon.icns ] || swift tools/make_icon.swift && iconutil -c icns Resources/AppIcon.iconset -o Resources/AppIcon.icns
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Assets/atmosphere-bar.jpg "$APP/Contents/Resources/"
cp Assets/default-inlay.png "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Neck Modeller</string>
  <key>CFBundleDisplayName</key><string>Neck Modeller</string>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleExecutable</key><string>FretboardApp</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.graphics-design</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>UTExportedTypeDeclarations</key><array><dict>
    <key>UTTypeIdentifier</key><string>local.fretboard.project</string>
    <key>UTTypeDescription</key><string>Neck Modeller Project</string>
    <key>UTTypeConformsTo</key><array><string>public.json</string></array>
    <key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>fretboard</string></array></dict>
  </dict></array>
  <key>CFBundleDocumentTypes</key><array><dict>
    <key>CFBundleTypeName</key><string>Neck Modeller Project</string>
    <key>CFBundleTypeRole</key><string>Editor</string>
    <key>LSHandlerRank</key><string>Owner</string>
    <key>LSItemContentTypes</key><array><string>local.fretboard.project</string></array>
  </dict></array>
</dict></plist>
PLIST
if [ "$SIGN" = "-" ]; then
  codesign --force --sign - "$APP"
else
  codesign --force --options runtime --timestamp --sign "$SIGN" "$APP"
  codesign --verify --strict --verbose=2 "$APP"
fi
touch "$APP"
mdimport "$APP" 2>/dev/null || true
echo "Installed: $APP"
