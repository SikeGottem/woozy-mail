#!/bin/bash
# Makes a release's files in dist/: sets the version (and syncs windows/package*.json), builds, Developer-ID signs, notarizes & staples the app and disk image, zips the notarized app for Sparkle, signs the zip with the EdDSA update key in Keychain, and writes appcast.xml. Publishes nothing: prints the gh command to run.
# Usage: Scripts/release.sh [--allow-adhoc] VERSION BUILD   (e.g. Scripts/release.sh 0.2.1 3)
# WOOZY_MAIL_SCRATCH, WOOZY_MAIL_DIST, WOOZY_CODESIGN_IDENTITY, and WOOZY_NOTARY_PROFILE work as in package-app.sh / notarize.sh.
set -euo pipefail

ALLOW_ADHOC="${WOOZY_ALLOW_ADHOC_RELEASE:-0}"
if [[ "${1:-}" == "--allow-adhoc" ]]; then
    ALLOW_ADHOC="1"
    shift
fi

if [[ $# -ne 2 || ! "$2" =~ ^[0-9]+$ || ! "$1" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
    echo "usage: Scripts/release.sh [--allow-adhoc] VERSION BUILD   (e.g. Scripts/release.sh 0.2.1 3)" >&2
    exit 2
fi
VERSION="$1"
BUILD="$2"

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
DIST="${WOOZY_MAIL_DIST:-$ROOT/dist}"
SCRATCH_DIR="${WOOZY_MAIL_SCRATCH:-$ROOT/.build}"
[[ "$SCRATCH_DIR" = /* ]] || SCRATCH_DIR="$ROOT/$SCRATCH_DIR"
APP="$DIST/Woozy Mail.app"
ZIP="$DIST/Woozy-Mail-$VERSION.zip"
DMG="$DIST/Woozy-Mail-$VERSION.dmg"
APPCAST="$DIST/appcast.xml"
TAG="v$VERSION"
URL="https://github.com/SikeGottem/woozy-mail/releases/download/$TAG/Woozy-Mail-$VERSION.zip"
ACCOUNT="woozy-mail"
NOTARY_PROFILE="${WOOZY_NOTARY_PROFILE:-woozy-notary}"

# Preflight: ensure BUILD is strictly higher than the previous Scripts/version.sh BUILD, and restore version files on error.
VERSION_FILE="$ROOT/Scripts/version.sh"
SYNC_VERSION_SCRIPT="$ROOT/Scripts/sync-version.mjs"
WIN_PKG_JSON="$ROOT/windows/package.json"
WIN_PKG_LOCK="$ROOT/windows/package-lock.json"
PREV_BUILD="$(grep -E '^BUILD=' "$VERSION_FILE" | head -n1 | cut -d= -f2 || echo 0)"
if [[ "$PREV_BUILD" =~ ^[0-9]+$ ]] && (( BUILD <= PREV_BUILD )); then
    echo "error: BUILD ($BUILD) must be strictly higher than previous BUILD ($PREV_BUILD) in Scripts/version.sh" >&2
    exit 2
fi

# Preflight: check Developer ID cert + notarytool profile so we never ship a Gatekeeper-blocked build by accident.
DEV_ID="${WOOZY_CODESIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -n1 || true)}"
NOTARIZE_FLAG="0"
if [[ -n "$DEV_ID" && "$ALLOW_ADHOC" != "1" ]]; then
    if xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then
        NOTARIZE_FLAG="1"
    else
        echo "error: Developer ID cert found ($DEV_ID), but notarytool keychain profile '$NOTARY_PROFILE' is not configured." >&2
        echo "Run once:" >&2
        echo "  xcrun notarytool store-credentials \"$NOTARY_PROFILE\" --apple-id <your-apple-id> --team-id YR24FZ553G --password <app-specific-password>" >&2
        echo "Or pass --allow-adhoc for an unnotarized local test build." >&2
        exit 1
    fi
elif [[ -z "$DEV_ID" && "$ALLOW_ADHOC" != "1" ]]; then
    echo "error: no 'Developer ID Application' certificate found in your login Keychain." >&2
    echo "Without Developer ID signing + Apple notarization, macOS Gatekeeper blocks Woozy Mail on any new Mac." >&2
    echo "See RELEASING.md for the 2-minute setup, or pass --allow-adhoc to build an unverified local test release." >&2
    exit 1
fi

BACKUP_DIR="$(mktemp -d)"
cp "$VERSION_FILE" "$BACKUP_DIR/version.sh"
HAS_WIN_PKG_JSON="0"
HAS_WIN_PKG_LOCK="0"
if [[ -f "$WIN_PKG_JSON" ]]; then
    cp "$WIN_PKG_JSON" "$BACKUP_DIR/package.json"
    HAS_WIN_PKG_JSON="1"
fi
if [[ -f "$WIN_PKG_LOCK" ]]; then
    cp "$WIN_PKG_LOCK" "$BACKUP_DIR/package-lock.json"
    HAS_WIN_PKG_LOCK="1"
fi

RELEASE_COMPLETE="0"
VERSION_RESTORED="0"
WINDOWS_VERSION_SYNCED="0"

restore_version() {
    if [[ "$VERSION_RESTORED" == "1" ]]; then
        return 0
    fi
    VERSION_RESTORED="1"
    if [[ -f "$BACKUP_DIR/version.sh" ]]; then
        cp "$BACKUP_DIR/version.sh" "$VERSION_FILE"
    fi
    if [[ "$HAS_WIN_PKG_JSON" == "1" && -f "$BACKUP_DIR/package.json" ]]; then
        cp "$BACKUP_DIR/package.json" "$WIN_PKG_JSON"
    fi
    if [[ "$HAS_WIN_PKG_LOCK" == "1" && -f "$BACKUP_DIR/package-lock.json" ]]; then
        cp "$BACKUP_DIR/package-lock.json" "$WIN_PKG_LOCK"
    fi
}

cleanup_backup() {
    if [[ "$RELEASE_COMPLETE" != "1" ]]; then
        restore_version
    fi
    rm -rf "$BACKUP_DIR"
}

trap restore_version ERR
trap cleanup_backup EXIT
trap 'restore_version; exit 130' INT
trap 'restore_version; exit 143' TERM

# 1. The version, in its one place.
cat > "$VERSION_FILE" <<EOF
# The app's version, kept in one place: package-app.sh reads it and release.sh rewrites it. WOOZY_MAIL_VERSION and WOOZY_MAIL_BUILD override it for one build.
VERSION=$VERSION
BUILD=$BUILD
EOF

# 1b. Sync Windows Electron package manifests in lockstep with Scripts/version.sh.
if [[ -f "$SYNC_VERSION_SCRIPT" ]] && command -v node >/dev/null 2>&1; then
    (cd "$ROOT" && node "$SYNC_VERSION_SCRIPT")
    WINDOWS_VERSION_SYNCED="1"
elif [[ -f "$SYNC_VERSION_SCRIPT" ]]; then
    echo "warning: node not found in PATH; skipping Scripts/sync-version.mjs (run it before committing)." >&2
fi

# 2. The app and the disk image (when NOTARIZE_FLAG=1, make-dmg.sh signs, notarizes & staples both .app and .dmg).
WOOZY_MAIL_VERSION="$VERSION" WOOZY_MAIL_BUILD="$BUILD" WOOZY_NOTARIZE="$NOTARIZE_FLAG" "$ROOT/Scripts/make-dmg.sh"

# 2b. Verify bundled Google Desktop OAuth credentials in release builds so we never ship a broken "Continue with Google".
if [[ "$ALLOW_ADHOC" != "1" && "${WOOZY_SKIP_GOOGLE_OAUTH:-0}" != "1" ]]; then
    BUNDLED_GOOGLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :GoogleOAuthClientID' "$APP/Contents/Info.plist" 2>/dev/null || true)"
    BUNDLED_GOOGLE_SECRET="$(/usr/libexec/PlistBuddy -c 'Print :GoogleOAuthClientSecret' "$APP/Contents/Info.plist" 2>/dev/null || true)"
    if [[ -z "$BUNDLED_GOOGLE_ID" || "$BUNDLED_GOOGLE_ID" != *.apps.googleusercontent.com || -z "$BUNDLED_GOOGLE_SECRET" ]]; then
        echo "error: release $APP/Contents/Info.plist is missing GoogleOAuthClientID or GoogleOAuthClientSecret." >&2
        echo "Place your Desktop app OAuth JSON at Scripts/google-oauth.local.json (or set WOOZY_GOOGLE_OAUTH_FILE / WOOZY_GOOGLE_CLIENT_ID + WOOZY_GOOGLE_CLIENT_SECRET)." >&2
        echo "To intentionally build without bundled Google OAuth, pass --allow-adhoc or set WOOZY_SKIP_GOOGLE_OAUTH=1." >&2
        exit 1
    fi
fi

# 3. The zip Sparkle downloads. ditto keeps the framework's symlinks, Developer ID signatures, and stapled notarization ticket whole.
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

# 4. Its EdDSA signature. sign_update reads the private key from the Keychain; macOS may ask once to allow it.
SIGN_UPDATE="$SCRATCH_DIR/artifacts/sparkle/Sparkle/bin/sign_update"
if [[ ! -x "$SIGN_UPDATE" ]]; then
    echo "error: $SIGN_UPDATE is missing. It comes with Sparkle when the package resolves." >&2
    exit 1
fi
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
RELEASE_COMPLETE="1"

echo
echo "Made in $DIST:"
echo "  Woozy-Mail-$VERSION.dmg   for people downloading it by hand$([[ "$NOTARIZE_FLAG" == "1" ]] && echo " (Developer ID signed & Apple notarized)" || echo " (ad-hoc)")"
echo "  Woozy-Mail-$VERSION.zip   what the app downloads to update itself"
echo "  appcast.xml               the feed the app checks"
echo
echo "Version synced in:"
echo "  Scripts/version.sh"
if [[ "$WINDOWS_VERSION_SYNCED" == "1" ]]; then
    echo "  windows/package.json & windows/package-lock.json ($VERSION)"
fi
echo
echo "Next, by hand (see RELEASING.md):"
echo "  1. Commit the version bump:  git commit -am \"Release $VERSION\" && git push"
echo "  2. Publish it (a full release, not a draft or prerelease, or the app will not see it):"
echo "     gh release create $TAG \"$DMG\" \"$ZIP\" \"$APPCAST\" --repo SikeGottem/woozy-mail --title \"Woozy Mail $VERSION\" --notes \"…\""
echo "  3. Windows builds automatically: publishing $TAG triggers .github/workflows/windows.yml,"
echo "     which builds and attaches WoozyMail-Setup-$VERSION-x64.exe and"
echo "     WoozyMail-Portable-$VERSION-x64.zip to that same release (leaving macOS files & appcast.xml untouched)."
