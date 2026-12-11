#!/bin/bash
# Builds a release "Woozy Mail.app" (Dock app with Sparkle embedded for updates, Woozy Todo.app helper in Contents/Helpers, optional bundled Google OAuth client for one-click "Continue with Google", and Developer ID + Hardened Runtime signing when available, falling back to ad-hoc for local dev). Does not install, open or launch anything.
# Environment overrides:
#   WOOZY_MAIL_DIST            Output folder (default: dist/)
#   WOOZY_MAIL_SCRATCH         SwiftPM scratch folder (default: .build)
#   WOOZY_MAIL_VERSION / BUILD Override Scripts/version.sh for one build
#   WOOZY_CODESIGN_IDENTITY    Signing identity (default: auto-detect "Developer ID Application", else ad-hoc "-")
#   WOOZY_ADHOC_SIGN=1         Force ad-hoc signing even if a Developer ID cert is installed
#   WOOZY_GOOGLE_CLIENT_ID / WOOZY_GOOGLE_CLIENT_SECRET  Google OAuth Desktop client to embed in Info.plist
#   WOOZY_GOOGLE_OAUTH_FILE    Path to a Google OAuth client JSON file (default: Scripts/google-oauth.local.json, then ~/Library/Application Support/gogcli/credentials.json)
#   WOOZY_SKIP_GOOGLE_OAUTH=1  Do not embed Google OAuth keys in Info.plist
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/Scripts/version.sh"
VERSION="${WOOZY_MAIL_VERSION:-$VERSION}"
BUILD="${WOOZY_MAIL_BUILD:-$BUILD}"
# Updates are trusted by this key's signature: the private half is in the owner's login Keychain (account woozy-mail).
PUBLIC_KEY="6egZ6NyUhHvhnqjRj556IVcABRLG20VOWLhl7y51Qoo="
FEED="https://github.com/SikeGottem/woozy-mail/releases/latest/download/appcast.xml"
APP="${WOOZY_MAIL_DIST:-$ROOT/dist}/Woozy Mail.app"
SCRATCH=()
if [[ -n "${WOOZY_MAIL_SCRATCH:-}" ]]; then SCRATCH=(--scratch-path "$WOOZY_MAIL_SCRATCH"); fi

cd "$ROOT"
swift build -c release --product WoozyMail ${SCRATCH[@]+"${SCRATCH[@]}"}
swift build -c release --product WoozyTodo ${SCRATCH[@]+"${SCRATCH[@]}"}
BIN_DIR="$(swift build -c release --show-bin-path ${SCRATCH[@]+"${SCRATCH[@]}"})"
BIN="$BIN_DIR/WoozyMail"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN" "$APP/Contents/MacOS/WoozyMail"

# Sparkle goes in Contents/Frameworks. ditto keeps the framework's symlinks, which signing needs.
ditto "$BIN_DIR/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
if ! otool -l "$APP/Contents/MacOS/WoozyMail" | grep -q "@executable_path/../Frameworks"; then
    install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/WoozyMail"
fi

# The icon is drawn by Scripts/make-icon.swift and checked in as Assets/AppIcon.icns.
cp "$ROOT/Assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleExecutable</key><string>WoozyMail</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>com.woozy.mail</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>Woozy Mail</string>
    <key>CFBundleDisplayName</key><string>Woozy Mail</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>SUFeedURL</key><string>$FEED</string>
    <key>SUPublicEDKey</key><string>$PUBLIC_KEY</string>
    <key>SUEnableAutomaticChecks</key><true/>
    <key>SUScheduledCheckInterval</key><integer>3600</integer>
</dict>
</plist>
PLIST

# Embed Google Desktop OAuth client into Info.plist (never tracked in git) so "Continue with Google" works out-of-the-box on any Mac.
if [[ "${WOOZY_SKIP_GOOGLE_OAUTH:-0}" != "1" ]]; then
    GOOGLE_CLIENT_ID="${WOOZY_GOOGLE_CLIENT_ID:-}"
    GOOGLE_CLIENT_SECRET="${WOOZY_GOOGLE_CLIENT_SECRET:-}"
    if [[ -z "$GOOGLE_CLIENT_ID" ]]; then
        OAUTH_CANDIDATE=""
        for candidate in \
            "${WOOZY_GOOGLE_OAUTH_FILE:-}" \
            "$ROOT/Scripts/google-oauth.local.json" \
            "$HOME/Library/Application Support/gogcli/credentials.json"; do
            if [[ -n "$candidate" && -f "$candidate" ]]; then
                OAUTH_CANDIDATE="$candidate"
                break
            fi
        done
        if [[ -n "$OAUTH_CANDIDATE" ]]; then
            PARSED_OAUTH="$(python3 -c '
import json, sys
data = json.load(open(sys.argv[1]))
body = data.get("installed") or data.get("web") or data
cid = (body.get("client_id") or "").strip()
sec = (body.get("client_secret") or "").strip()
if cid:
    print(cid)
    print(sec)
' "$OAUTH_CANDIDATE" 2>/dev/null || true)"
            GOOGLE_CLIENT_ID="$(sed -n '1p' <<<"$PARSED_OAUTH")"
            GOOGLE_CLIENT_SECRET="$(sed -n '2p' <<<"$PARSED_OAUTH")"
        fi
    fi
    if [[ -n "$GOOGLE_CLIENT_ID" ]]; then
        /usr/libexec/PlistBuddy -c "Add :GoogleOAuthClientID string $GOOGLE_CLIENT_ID" "$APP/Contents/Info.plist"
        if [[ -n "$GOOGLE_CLIENT_SECRET" ]]; then
            /usr/libexec/PlistBuddy -c "Add :GoogleOAuthClientSecret string $GOOGLE_CLIENT_SECRET" "$APP/Contents/Info.plist"
        fi
        echo "Embedded Google OAuth client (${GOOGLE_CLIENT_ID:0:12}…) into Info.plist"
    else
        echo "Note: no Google OAuth client found; users on a fresh Mac will be prompted to import a client JSON (set WOOZY_GOOGLE_OAUTH_FILE or Scripts/google-oauth.local.json)."
    fi
fi

plutil -lint "$APP/Contents/Info.plist"

# The to-do bar: Woozy Todo's floating panel, a menu-bar-only helper that Mail starts as it opens.
HELPER="$APP/Contents/Helpers/Woozy Todo.app"
mkdir -p "$HELPER/Contents/MacOS" "$HELPER/Contents/Resources"
cp "$BIN_DIR/WoozyTodo" "$HELPER/Contents/MacOS/WoozyTodo"
ICONSET="$(mktemp -d)/AppIcon.iconset"
swift "$ROOT/Scripts/make-todo-icon.swift" "$ICONSET"
iconutil -c icns "$ICONSET" -o "$HELPER/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$ICONSET")"
cat > "$HELPER/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleExecutable</key><string>WoozyTodo</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>com.woozy.todo-panel</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>Woozy Todo</string>
    <key>CFBundleDisplayName</key><string>Woozy Todo</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
plutil -lint "$HELPER/Contents/Info.plist"

# Resolve signing identity: Developer ID Application (required for Gatekeeper on other Macs) or ad-hoc for local dev.
SIGN_IDENTITY=""
if [[ "${WOOZY_ADHOC_SIGN:-0}" == "1" ]]; then
    SIGN_IDENTITY="-"
elif [[ -n "${WOOZY_CODESIGN_IDENTITY:-}" ]]; then
    SIGN_IDENTITY="$WOOZY_CODESIGN_IDENTITY"
else
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
        | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -n1 || true)"
    if [[ -z "$SIGN_IDENTITY" ]]; then
        SIGN_IDENTITY="-"
    fi
fi

# Sign inside-out: Sparkle's helpers, then the framework, then Woozy Todo helper, then Woozy Mail.app. Never use --deep.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
if [[ "$SIGN_IDENTITY" == "-" ]]; then
    echo "Warning: ad-hoc signing (no 'Developer ID Application' certificate found in login Keychain). Other Macs will show Gatekeeper warnings until signed with Developer ID and notarized." >&2
    codesign --force --sign - "$SPARKLE/Versions/B/XPCServices/Installer.xpc"
    codesign --force --sign - --preserve-metadata=entitlements "$SPARKLE/Versions/B/XPCServices/Downloader.xpc"
    codesign --force --sign - "$SPARKLE/Versions/B/Autoupdate"
    codesign --force --sign - "$SPARKLE/Versions/B/Updater.app"
    codesign --force --sign - "$SPARKLE"
    codesign --force --sign - "$HELPER"
    codesign --force --sign - "$APP"
else
    echo "Signing with Developer ID + Hardened Runtime: $SIGN_IDENTITY"
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$SPARKLE/Versions/B/XPCServices/Installer.xpc"
    codesign --force --options runtime --timestamp --preserve-metadata=entitlements --sign "$SIGN_IDENTITY" "$SPARKLE/Versions/B/XPCServices/Downloader.xpc"
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$SPARKLE/Versions/B/Autoupdate"
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$SPARKLE/Versions/B/Updater.app"
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$SPARKLE"
    codesign --force --options runtime --timestamp --entitlements "$ROOT/Scripts/entitlements/WoozyTodo.entitlements" --sign "$SIGN_IDENTITY" "$HELPER"
    codesign --force --options runtime --timestamp --entitlements "$ROOT/Scripts/entitlements/WoozyMail.entitlements" --sign "$SIGN_IDENTITY" "$APP"
fi

codesign --verify --deep --strict "$APP"
echo "Built: $APP ($VERSION, build $BUILD)"
