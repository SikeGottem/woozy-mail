#!/bin/bash
# Makes a release's files in dist/: sets the version, builds the app and its disk image, zips the app for Sparkle, signs the zip with the key in the Keychain and writes appcast.xml. Publishes nothing: it prints the gh command to run.
# Usage: Scripts/release.sh VERSION BUILD   (e.g. Scripts/release.sh 0.2.1 3). BUILD is a whole number, higher than the last release's.
# WOOZY_MAIL_SCRATCH and WOOZY_MAIL_DIST work as in package-app.sh.
set -euo pipefail

if [[ $# -ne 2 || ! "$2" =~ ^[0-9]+$ || ! "$1" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
    echo "usage: Scripts/release.sh VERSION BUILD   (e.g. Scripts/release.sh 0.2.1 3)" >&2
    exit 2
fi
VERSION="$1"
BUILD="$2"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="${WOOZY_MAIL_DIST:-$ROOT/dist}"
SCRATCH_DIR="${WOOZY_MAIL_SCRATCH:-$ROOT/.build}"
[[ "$SCRATCH_DIR" = /* ]] || SCRATCH_DIR="$ROOT/$SCRATCH_DIR"
APP="$DIST/Woozy Mail.app"
ZIP="$DIST/Woozy-Mail-$VERSION.zip"
DMG="$DIST/Woozy-Mail-$VERSION.dmg"
APPCAST="$DIST/appcast.xml"
TAG="v$VERSION"
URL="https://github.com/SikeGottem/woozy-mail/releases/download/$TAG/Woozy-Mail-$VERSION.zip"
# The signing key lives in the login Keychain under this account (made once with generate_keys --account woozy-mail).
ACCOUNT="woozy-mail"

# Preflight: ensure BUILD is strictly higher than the previous Scripts/version.sh BUILD, and restore version.sh on error.
VERSION_FILE="$ROOT/Scripts/version.sh"
PREV_VERSION_CONTENT="$(cat "$VERSION_FILE")"
PREV_BUILD="$(grep -E '^BUILD=' "$VERSION_FILE" | head -n1 | cut -d= -f2 || echo 0)"
if [[ "$PREV_BUILD" =~ ^[0-9]+$ ]] && (( BUILD <= PREV_BUILD )); then
    echo "error: BUILD ($BUILD) must be strictly higher than previous BUILD ($PREV_BUILD) in Scripts/version.sh" >&2
    exit 2
fi
restore_version() {
    printf '%s\n' "$PREV_VERSION_CONTENT" > "$VERSION_FILE"
}
trap restore_version ERR

# 1. The version, in its one place.
cat > "$VERSION_FILE" <<EOF
# The app's version, kept in one place: package-app.sh reads it and release.sh rewrites it. WOOZY_MAIL_VERSION and WOOZY_MAIL_BUILD override it for one build.
VERSION=$VERSION
BUILD=$BUILD
EOF

# 2. The app and the disk image (make-dmg.sh builds the app first).
WOOZY_MAIL_VERSION="$VERSION" WOOZY_MAIL_BUILD="$BUILD" "$ROOT/Scripts/make-dmg.sh"

# 3. The zip Sparkle downloads. ditto keeps the framework's symlinks and the signatures whole.
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

# 4. Its EdDSA signature. sign_update reads the private key from the Keychain; macOS may ask once to allow it.
SIGN_UPDATE="$SCRATCH_DIR/artifacts/sparkle/Sparkle/bin/sign_update"
if [[ ! -x "$SIGN_UPDATE" ]]; then
    echo "error: $SIGN_UPDATE is missing. It comes with Sparkle when the package resolves." >&2
    exit 1
fi
# The Keychain's key must be the one whose public half the app carries, or users would refuse the update.
PUBLIC_KEY="$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$APP/Contents/Info.plist")"
KEYCHAIN_KEY="$("$(dirname "$SIGN_UPDATE")/generate_keys" --account "$ACCOUNT" -p 2>&1)" || {
    echo "error: no update key in the Keychain under account $ACCOUNT: $KEYCHAIN_KEY" >&2
    exit 1
}
if [[ "$KEYCHAIN_KEY" != "$PUBLIC_KEY" ]]; then
    echo "error: the Keychain's update key ($KEYCHAIN_KEY) is not the app's SUPublicEDKey ($PUBLIC_KEY)." >&2
    exit 1
fi
SIGNATURE="$("$SIGN_UPDATE" --account "$ACCOUNT" "$ZIP" 2>&1)" || true
# Only the two attributes go in the feed, whatever else sign_update says.
ATTRS="$(grep -oE 'sparkle:edSignature="[^"]+" length="[0-9]+"' <<<"$SIGNATURE" || true)"
if [[ -z "$ATTRS" ]]; then
    echo "If macOS asked about the Keychain, run this again and click Always Allow." >&2
    echo "error: sign_update did not sign the zip: $SIGNATURE" >&2
    exit 1
fi

# 5. The feed. The app reads it from releases/latest/download/appcast.xml, so it only ever names the newest version.
PUBDATE="$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')"
cat > "$APPCAST" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
    <channel>
        <title>Woozy Mail</title>
        <link>https://github.com/SikeGottem/woozy-mail</link>
        <language>en</language>
        <item>
            <title>Version $VERSION</title>
            <link>https://github.com/SikeGottem/woozy-mail/releases/tag/$TAG</link>
            <pubDate>$PUBDATE</pubDate>
            <sparkle:version>$BUILD</sparkle:version>
            <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
            <sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>
            <enclosure url="$URL" $ATTRS type="application/octet-stream"/>
        </item>
    </channel>
</rss>
EOF
xmllint --noout "$APPCAST"

echo
echo "Made in $DIST:"
echo "  Woozy-Mail-$VERSION.dmg   for people downloading it by hand"
echo "  Woozy-Mail-$VERSION.zip   what the app downloads to update itself"
echo "  appcast.xml               the feed the app checks"
echo
echo "Next, by hand (see RELEASING.md):"
echo "  1. Commit the version bump:  git commit -am \"Release $VERSION\" && git push"
echo "  2. Publish it (a full release, not a draft or prerelease, or the app will not see it):"
echo "     gh release create $TAG \"$DMG\" \"$ZIP\" \"$APPCAST\" --repo SikeGottem/woozy-mail --title \"Woozy Mail $VERSION\" --notes \"…\""
