#!/bin/bash
# Builds "Woozy Mail.app", optionally notarizes & staples it, wraps it in a signed disk image with an Applications shortcut, and optionally notarizes & staples the disk image too.
# Set WOOZY_NOTARIZE=1 to submit both the .app and .dmg to Apple Notary Service (requires Developer ID cert + notarytool keychain profile).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="${WOOZY_MAIL_DIST:-$ROOT/dist}"
APP="$DIST/Woozy Mail.app"

"$ROOT/Scripts/package-app.sh"

# Detect whether the built app was signed with a Developer ID Application certificate.
SIGN_IDENTITY=""
if [[ "${WOOZY_ADHOC_SIGN:-0}" != "1" ]]; then
    SIGN_IDENTITY="$(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=\(Developer ID Application: .*\)$/\1/p' | head -n1 || true)"
fi

if [[ "${WOOZY_NOTARIZE:-0}" == "1" ]]; then
    "$ROOT/Scripts/notarize.sh" "$APP"
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
DMG="$DIST/Woozy-Mail-$VERSION.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

# The window a person sees: the app (with its stapled notarization ticket if notarized), and where to drag it.
ditto "$APP" "$STAGE/Woozy Mail.app"
codesign --verify --deep --strict "$STAGE/Woozy Mail.app"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG"
hdiutil create -volname "Woozy Mail $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null

if [[ -n "$SIGN_IDENTITY" ]]; then
    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
    codesign --verify --verbose=2 "$DMG"
    if [[ "${WOOZY_NOTARIZE:-0}" == "1" ]]; then
        "$ROOT/Scripts/notarize.sh" "$DMG"
    fi
else
    codesign --force --sign - "$DMG" >/dev/null 2>&1 || true
fi

echo "Built: $DMG"
shasum -a 256 "$DMG" | awk '{print "SHA-256: " $1}'
