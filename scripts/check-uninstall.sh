#!/bin/bash
# Uninstalls a throwaway copy of the app in an empty home folder. Your own accounts and app are not used.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
app="$work/Switcher Check.app"
mkdir -p "$app/Contents/MacOS" "$work/home"
cp .build/debug/ClaudeSwitcher "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
plutil -replace CFBundleIdentifier -string io.github.claude-switcher.check "$app/Contents/Info.plist"
codesign --force --sign - "$app"
"$app/Contents/MacOS/ClaudeSwitcher" --check-uninstall "$work/home"
