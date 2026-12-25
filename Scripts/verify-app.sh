#!/bin/bash
# Verify the actual release layout without registering the plug-in with Core Audio.
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/build/MicRouter.app"
driver="$app/Contents/Resources/MicRouterAudio.driver"
plist="$driver/Contents/Info.plist"
codesign --verify --deep --strict "$app"
codesign --verify --strict "$driver"
guide="$(find "$app/Contents/Resources" -name SETUP.md -print -quit)"
cmp docs/SETUP.md "$guide"
if [[ -n "$(find "$app" -iname 'install-blackhole*' -print -quit)" ]]; then
    echo "Unexpected legacy installer in app bundle" >&2
    exit 1
fi
test "$(plutil -extract CFBundleIconFile raw "$app/Contents/Info.plist")" = MicRouter.icns
icons="$(mktemp -d)"
trap 'rm -rf "$icons"' EXIT
iconutil -c iconset "$app/Contents/Resources/MicRouter.icns" -o "$icons/App.iconset"
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        suffix=""
        if [[ $scale == 2 ]]; then suffix="@2x"; fi
        png="$icons/App.iconset/icon_${size}x${size}${suffix}.png"
        px=$((size * scale))
        props="$(sips -g pixelWidth -g pixelHeight -g hasAlpha "$png")"
        grep -q "pixelWidth: $px$" <<< "$props"
        grep -q "pixelHeight: $px$" <<< "$props"
        grep -q "hasAlpha: yes" <<< "$props"
    done
done
echo "Verified all ten application icon representations"
test "$(plutil -extract CFBundleIdentifier raw "$plist")" = com.microuter.audiodriver
for key in CFBundleVersion CFBundleShortVersionString; do
    test "$(plutil -extract "$key" raw "$plist")" = "$(plutil -extract "$key" raw Driver/Info.plist)"
done
test -x "$driver/Contents/MacOS/MicRouterAudio"
cmp Driver/NOTICE.md "$driver/Contents/Resources/NOTICE.md"
mkdir -p .build/driver
clang -std=c11 -Wall -Wextra -Werror -O2 Tests/DriverTests/bundle_tests.c \
    -framework CoreAudio -framework CoreFoundation -o .build/driver/app_bundle_tests
.build/driver/app_bundle_tests "$driver"
echo "Verified embedded MicRouterAudio $(plutil -extract CFBundleShortVersionString raw "$plist")"
