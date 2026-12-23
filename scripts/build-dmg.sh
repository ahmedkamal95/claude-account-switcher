#!/bin/bash
# Builds dist/Claude-Switcher-<version>.dmg, with a designed window for dragging the app to Applications,
# and dist/Claude-Switcher-<version>.zip, which installed copies download to update. A release needs both.
# With SIGN_IDENTITY and NOTARY_PROFILE set, the DMG is also signed and notarized by Apple.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build-app.sh
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
app=".build/app/Claude Switcher.app"
dmg="dist/Claude-Switcher-$version.dmg"
zip="dist/Claude-Switcher-$version.zip"
mkdir -p dist
work=$(mktemp -d)
mount=""
cleanup() {
  [ -z "$mount" ] || hdiutil detach "$mount" -force -quiet || true
  rm -rf "$work"
}
trap cleanup EXIT

stage="$work/stage"
mkdir -p "$stage/.background"
ditto "$app" "$stage/Claude Switcher.app"
ln -s /Applications "$stage/Applications"
swift scripts/make-dmg-background.swift "$work"
# One file with both sizes, so it is sharp on Retina displays.
tiffutil -cathidpicheck "$work/background.png" "$work/background@2x.png" -out "$stage/.background/background.tiff" 2>/dev/null

hdiutil create -volname "Claude Switcher" -srcfolder "$stage" -fs HFS+ -format UDRW -size 40m -quiet "$work/rw.dmg"
mount=$(hdiutil attach "$work/rw.dmg" -readwrite -noverify -noautoopen -nobrowse | sed -n 's#.*\(/Volumes/.*\)$#\1#p')
cp "$app/Contents/Resources/AppIcon.icns" "$mount/.VolumeIcon.icns"
"$(xcrun -f SetFile)" -a C "$mount"

python3 -I scripts/make-dmg-layout.py "$mount"
sync
codesign --verify --deep --strict "$mount/Claude Switcher.app"
rm -rf "$mount/.fseventsd" "$mount/.Trashes"
hdiutil detach "$mount" -quiet || { sleep 3; hdiutil detach "$mount" -quiet; }
mount=""
hdiutil convert "$work/rw.dmg" -format UDZO -imagekey zlib-level=9 -ov -quiet -o "$dmg"
if [ -n "${SIGN_IDENTITY:-}" ] && [ -n "${NOTARY_PROFILE:-}" ]; then
  ditto -c -k --keepParent "$app" "$work/notary.zip"
  xcrun notarytool submit "$work/notary.zip" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$app"
  codesign --sign "$SIGN_IDENTITY" "$dmg"
  xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$dmg"
fi
rm -f "$zip"
ditto -c -k --keepParent "$app" "$zip"
hdiutil verify -quiet "$dmg"
echo "Built $zip"
echo "Built $dmg ($(du -h "$dmg" | cut -f1 | tr -d ' '))"
