#!/bin/bash
# Build in isolation so the running build/MicRouter.app stays intact.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
mkdir -p build/releases .build
stage="$(mktemp -d "$root/.build/release.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
git ls-files -z -- Package.swift Sources Scripts Driver Tests docs | tar -cf - --null -T - | tar -xf - -C "$stage"
cd "$stage"
CONFIGURATION=release ./Scripts/build-app.sh
./Scripts/test-installer.sh
app="build/MicRouter.app"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
archive="MicRouter-$version-$(uname -m).zip"
ditto -c -k --keepParent "$app" "$archive"
ditto -x -k "$archive" check
codesign --verify --deep --strict check/MicRouter.app
cmp "$app/Contents/MacOS/MicRouter" check/MicRouter.app/Contents/MacOS/MicRouter
cmp docs/SETUP.md "$(find check/MicRouter.app -name SETUP.md -print -quit)"
shasum -a 256 "$archive" > "$archive.sha256"
mv "$archive" "$archive.sha256" "$root/build/releases/"
echo "Verified $root/build/releases/$archive"
