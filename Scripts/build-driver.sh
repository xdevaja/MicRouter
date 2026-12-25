#!/bin/bash
# Local ad-hoc build for testing. Does not install or restart Core Audio.
set -euo pipefail
cd "$(dirname "$0")/.."
bundle=build/MicRouterAudio.driver
contents="$bundle/Contents"
executable="$contents/MacOS/MicRouterAudio"

plutil -lint Driver/Info.plist
mkdir -p "$contents/MacOS" "$contents/Resources"
clang -std=c11 -bundle -O2 -fvisibility=hidden -mmacosx-version-min=15.0 \
    -Wall -Wextra -Werror -framework CoreAudio -framework CoreFoundation \
    Driver/MicRouterDriver.c Driver/MicRouterAudioCore.c -o "$executable"
cp Driver/Info.plist "$contents/Info.plist"
cp Driver/NOTICE.md "$contents/Resources/NOTICE.md"
codesign --force --sign - --timestamp=none "$bundle"
codesign --verify --strict "$bundle"
nm -gU "$executable" | grep -E ' _MicRouter_Create$'
echo "Built $bundle"
