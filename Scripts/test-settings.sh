#!/bin/bash
# Package a test-only entry point in a disposable copy. Never run the regular
# app delegate or replace the user's local build. Requires a macOS GUI session.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
out="$(mktemp -d "$PWD/.build/settings.XXXXXX")"
stage="$(mktemp -d "$out/project.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
cp -R Package.swift Scripts Sources Tests Driver docs "$stage/"
printf 'Evidence: %s\n' "$out"
cp Tests/SettingsHost/Devices.swift "$stage/Sources/MicRouterCore/SettingsDevices.swift"
cp Tests/SettingsHost/Host.swift "$stage/Sources/MicRouter/MicRouterApp.swift"
cd "$stage"
./Scripts/build-app.sh --settings-host
build/MicRouter.app/Contents/MacOS/MicRouter "$out"
printf 'Settings evidence: %s\n' "$out"
