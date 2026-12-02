#!/bin/bash
# Builds "Woozy Mail.app" and wraps it in a disk image with a shortcut to Applications, ready to attach to a GitHub release. Opens, installs and uploads nothing.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="${WOOZY_MAIL_DIST:-$ROOT/dist}"
APP="$DIST/Woozy Mail.app"

"$ROOT/Scripts/package-app.sh"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
DMG="$DIST/Woozy-Mail-$VERSION.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

# The window a person sees: the app, and where to drag it.
ditto "$APP" "$STAGE/Woozy Mail.app"
codesign --verify --deep --strict "$STAGE/Woozy Mail.app"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG"
hdiutil create -volname "Woozy Mail $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
# The app is signed for this Mac only (no Apple developer account), so the image says so too rather than pretending otherwise.
codesign --force --sign - "$DMG" >/dev/null 2>&1 || true
echo "Built: $DMG"
shasum -a 256 "$DMG" | awk '{print "SHA-256: " $1}'
