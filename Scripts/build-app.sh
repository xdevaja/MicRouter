#!/bin/bash
# Build a standalone MicRouter.app bundle in ./build.
# Local-only: copies the release executable and SwiftPM resource bundle, writes
# Info.plist, and ad-hoc signs the app. Installs nothing globally.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

CONFIGURATION="${CONFIGURATION:-release}"
APP_DIR="$ROOT/build/MicRouter.app"
BUNDLE_NAME="MicRouter_MicRouter.bundle"
VERSION="${MICROUTER_VERSION:-1.6.1}"
BUILD_NUMBER="${MICROUTER_BUILD:-10}"

./Scripts/build-driver.sh
./Scripts/build-icon.sh

echo "Building MicRouter ($CONFIGURATION)…"
if [[ "${1:-}" == --settings-host ]]; then
    swift build -c "$CONFIGURATION" --product MicRouter -Xswiftc -DSETTINGS_HOST_TESTS
else
    swift build -c "$CONFIGURATION" --product MicRouter
fi

BIN_DIR="$(swift build -c "$CONFIGURATION" --show-bin-path)"
BIN="$BIN_DIR/MicRouter"
RESOURCE_BUNDLE="$BIN_DIR/$BUNDLE_NAME"

if [ ! -x "$BIN" ]; then
    echo "Build did not produce an executable at $BIN" >&2
    exit 1
fi
if [ ! -d "$RESOURCE_BUNDLE" ]; then
    echo "Build did not produce resource bundle $RESOURCE_BUNDLE" >&2
    exit 1
fi

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN" "$APP_DIR/Contents/MacOS/MicRouter"
chmod 755 "$APP_DIR/Contents/MacOS/MicRouter"

cp build/MicRouter.icns "$APP_DIR/Contents/Resources/"
cp -R build/MicRouterAudio.driver "$APP_DIR/Contents/Resources/"
# Incremental SwiftPM builds can retain obsolete resources from earlier builds.
rsync -a --exclude='*.sh' "$RESOURCE_BUNDLE/" "$APP_DIR/Contents/Resources/$BUNDLE_NAME/"

cat > "$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>MicRouter</string>
    <key>CFBundleExecutable</key>
    <string>MicRouter</string>
    <key>CFBundleIconFile</key>
    <string>MicRouter.icns</string>
    <key>CFBundleIdentifier</key>
    <string>com.microuter.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>MicRouter</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>MicRouter captures your selected physical microphone to feed your virtual microphones. In Push to Mute, all unmuted groups can hear you after you confirm Go Live. Audio stays in memory and is never recorded, saved, or uploaded.</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

printf 'APPL????' > "$APP_DIR/Contents/PkgInfo"
plutil -lint "$APP_DIR/Contents/Info.plist" >/dev/null

# Sign only after embedding the independently signed driver.
codesign --force --sign - --timestamp=none "$APP_DIR"
./Scripts/verify-app.sh
echo "Built $APP_DIR"
