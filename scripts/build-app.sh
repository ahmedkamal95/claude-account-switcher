#!/bin/bash
# Builds .build/app/Claude Switcher.app for Apple silicon and Intel. It stays out of dist, because macOS ties
# "Open at login" to the first copy of an app it sees, and that should be the one in Applications.
# Signed for this Mac only unless SIGN_IDENTITY names a Developer ID certificate.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --arch arm64 --arch x86_64
bin=$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)
app=".build/app/Claude Switcher.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/ClaudeSwitcher" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swift scripts/make-icon.swift "$work/AppIcon.iconset"
iconutil -c icns "$work/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
codesign --force --options runtime --entitlements Resources/App.entitlements --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
echo "Built $app"
