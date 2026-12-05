#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
source Support/sdk.sh

configuration="${OMO_BUILD_CONFIGURATION:-release}"
swift build -c "$configuration" --jobs "${OMO_BUILD_JOBS:-4}"
binary_dir="$(swift build -c "$configuration" --show-bin-path)"
mkdir -p dist
stage="$(mktemp -d "$root/dist/.staging.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/OmO.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary_dir/OmODesktop" "$app/Contents/MacOS/OmODesktop"
cp Support/Info.plist "$app/Contents/Info.plist"
cp -R Sources/OmODesktop/Assets "$app/Contents/Resources/Assets"
swift Support/MakeIcon.swift Sources/OmODesktop/Assets/08f95.svg "$stage/OmO.iconset"
iconutil -c icns "$stage/OmO.iconset" -o "$app/Contents/Resources/OmO.icns"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
if [[ -e "$root/dist/OmO.app" ]]; then
    mv "$root/dist/OmO.app" "$stage/previous.app"
fi
if ! mv "$app" "$root/dist/OmO.app"; then
    if [[ -e "$stage/previous.app" ]]; then
        mv "$stage/previous.app" "$root/dist/OmO.app"
    fi
    exit 1
fi
printf '%s\n' "$root/dist/OmO.app"
