#!/bin/bash
# Render the vector master. Generate all ten macOS slots.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build build
stage="$(mktemp -d "$PWD/.build/icon.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
icons="$stage/MicRouter.iconset"
mkdir "$icons"
swift Scripts/Artwork/IconLayout.swift "$stage/master.png"
# Keep the 1x list-view artwork legible after macOS adds its own inset.
sips -c 824 824 "$stage/master.png" --out "$stage/tile.png" >/dev/null
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        suffix=""
        if [[ $scale == 2 ]]; then suffix="@2x"; fi
        px=$((size * scale))
        out="$icons/icon_${size}x${size}${suffix}.png"
        source="$stage/master.png"
        if [[ $scale == 1 && $size -le 32 ]]; then source="$stage/tile.png"; fi
        sips -z "$px" "$px" "$source" --out "$out" >/dev/null
    done
done
iconutil -c icns "$icons" -o build/MicRouter.icns
