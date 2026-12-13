#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

VERSION="${RADIO_ATLAS_VERSION:-1.0.0}"
BUILD_NUMBER="${RADIO_ATLAS_BUILD:-1}"
SIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
CREATE_DMG="${CREATE_DMG:-1}"

DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/RadioAtlas.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"

echo "==> Building RadioAtlas (release, arm64)..."
swift build -c release --arch arm64

BIN_PATH="$(swift build -c release --arch arm64 --show-bin-path)"
EXECUTABLE="$BIN_PATH/RadioAtlas"
RESOURCE_BUNDLE="$BIN_PATH/RadioAtlas_RadioAtlasCore.bundle"

if [[ ! -x "$EXECUTABLE" ]]; then
  echo "error: release binary not found at $EXECUTABLE" >&2
  exit 1
fi

echo "==> Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$EXECUTABLE" "$MACOS_DIR/RadioAtlas"
chmod +x "$MACOS_DIR/RadioAtlas"

# Copy bundled resources directly into Contents/Resources so Bundle.main resolves them cleanly.
cp "$ROOT_DIR/Sources/RadioAtlasCore/Resources/countries.json" "$RESOURCES_DIR/"
cp "$ROOT_DIR/Sources/RadioAtlasCore/Resources/country-search.json" "$RESOURCES_DIR/"
cp "$ROOT_DIR/Sources/RadioAtlasCore/Resources/NOTICE.md" "$RESOURCES_DIR/"
cp "$ROOT_DIR/Sources/RadioAtlasCore/Resources/LICENSE" "$RESOURCES_DIR/"

echo "==> Generating AppIcon.icns..."
swift "$ROOT_DIR/scripts/generate-icon.swift" "$RESOURCES_DIR/AppIcon.icns"

cat > "$CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>AVInitialRouteSharingPolicy</key>
    <string>LongFormAudio</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>Radio Atlas</string>
    <key>CFBundleExecutable</key>
    <string>RadioAtlas</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>org.radioatlas.macos</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Radio Atlas</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>org.radioatlas.macos.url</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>radioatlas</string>
            </array>
        </dict>
    </array>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.music</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 Barys Skarabahaty (Apache 2.0). Ported from Omarchy Radio Atlas by Akshar Patel (MIT).</string>
    <key>NSLocalNetworkUsageDescription</key>
    <string>Radio Atlas discovers local AirPlay speakers and HomePod groups on your network.</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
</dict>
</plist>
PLIST

plutil -lint "$CONTENTS/Info.plist"

echo "==> Signing $APP_BUNDLE (identity: $SIGN_IDENTITY)..."
codesign --force --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "==> Verifying binary architecture..."
file "$MACOS_DIR/RadioAtlas"

if [[ "$CREATE_DMG" == "1" ]]; then
  DMG_PATH="$DIST_DIR/RadioAtlas-${VERSION}-arm64.dmg"
  STAGING_DIR="$(mktemp -d)"
  trap 'rm -rf "$STAGING_DIR"' EXIT
  cp -R "$APP_BUNDLE" "$STAGING_DIR/"
  ln -s /Applications "$STAGING_DIR/Applications"
  rm -f "$DMG_PATH"
  echo "==> Creating DMG installer at $DMG_PATH..."
  hdiutil create -volname "Radio Atlas" -srcfolder "$STAGING_DIR" -ov -format UDZO "$DMG_PATH"
  hdiutil verify "$DMG_PATH"
  ls -lh "$DMG_PATH"
fi

echo "==> Done: $APP_BUNDLE"
