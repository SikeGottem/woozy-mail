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

    validate_google_oauth_pair() {
        python3 - "$1" "$2" <<'PY'
import re, sys
cid = (sys.argv[1] or "").strip()
sec = (sys.argv[2] or "").strip()
suffix = ".apps.googleusercontent.com"
if not cid.endswith(suffix) or len(cid) <= len(suffix):
    sys.stderr.write("error: Google OAuth client_id must end with .apps.googleusercontent.com\n")
    sys.exit(1)
prefix = cid[:-len(suffix)]
if not re.fullmatch(r"[A-Za-z0-9._-]+", prefix) or prefix.startswith(".") or prefix.endswith(".") or ".." in prefix:
    sys.stderr.write("error: Google OAuth client_id has invalid characters\n")
    sys.exit(1)
lower = prefix.lower()
if any(lower.startswith(p) for p in ("your_", "your-", "replace", "example", "placeholder", "client_id", "client-id")):
    sys.stderr.write("error: Google OAuth client_id looks like a placeholder\n")
    sys.exit(1)
if not sec or any(ch.isspace() for ch in sec) or sec.lower() in ("...", "your_client_secret", "client_secret", "placeholder") or sec.lower().startswith(("your_", "replace")):
    sys.stderr.write("error: Google Desktop OAuth client_secret is missing or invalid (Google requires client_secret even with PKCE)\n")
    sys.exit(1)
PY
    }

    parse_google_oauth_file() {
        python3 - "$1" <<'PY'
import json, re, sys
path = sys.argv[1]
try:
    with open(path, "r", encoding="utf-8-sig") as f:
        data = json.load(f)
except Exception as exc:
    sys.stderr.write(f"error: failed to read/parse {path}: {exc}\n")
    sys.exit(1)
if not isinstance(data, dict):
    sys.stderr.write(f"error: {path} must contain a JSON object\n")
    sys.exit(1)
if isinstance(data.get("installed"), dict):
    body = data["installed"]
elif isinstance(data.get("web"), dict):
    sys.stderr.write(f"error: {path} is a Web application OAuth client JSON; create a Desktop app ('installed') OAuth client in Google Cloud Console instead\n")
    sys.exit(1)
else:
    body = data
cid = (body.get("client_id") or "").strip() if isinstance(body.get("client_id"), str) else ""
sec = (body.get("client_secret") or "").strip() if isinstance(body.get("client_secret"), str) else ""
suffix = ".apps.googleusercontent.com"
if not cid.endswith(suffix) or len(cid) <= len(suffix):
    sys.stderr.write(f"error: {path} is missing a valid .apps.googleusercontent.com client_id\n")
    sys.exit(1)
prefix = cid[:-len(suffix)]
if not re.fullmatch(r"[A-Za-z0-9._-]+", prefix) or prefix.startswith(".") or prefix.endswith(".") or ".." in prefix:
    sys.stderr.write(f"error: {path} has an invalid client_id format\n")
    sys.exit(1)
if not sec or any(ch.isspace() for ch in sec):
    sys.stderr.write(f"error: {path} is missing client_secret (required by Google for Desktop OAuth clients)\n")
    sys.exit(1)
print(cid)
print(sec)
PY
    }

    if [[ -n "$GOOGLE_CLIENT_ID" || -n "$GOOGLE_CLIENT_SECRET" ]]; then
        validate_google_oauth_pair "$GOOGLE_CLIENT_ID" "$GOOGLE_CLIENT_SECRET"
    elif [[ -n "${WOOZY_GOOGLE_OAUTH_FILE:-}" ]]; then
        if [[ ! -f "$WOOZY_GOOGLE_OAUTH_FILE" ]]; then
            echo "error: WOOZY_GOOGLE_OAUTH_FILE does not exist: $WOOZY_GOOGLE_OAUTH_FILE" >&2
            exit 1
        fi
        PARSED_OAUTH="$(parse_google_oauth_file "$WOOZY_GOOGLE_OAUTH_FILE")"
        GOOGLE_CLIENT_ID="$(sed -n '1p' <<<"$PARSED_OAUTH")"
        GOOGLE_CLIENT_SECRET="$(sed -n '2p' <<<"$PARSED_OAUTH")"
        validate_google_oauth_pair "$GOOGLE_CLIENT_ID" "$GOOGLE_CLIENT_SECRET"
    else
        for candidate in \
            "$ROOT/Scripts/google-oauth.local.json" \
            "$HOME/Library/Application Support/gogcli/credentials.json"; do
            if [[ -f "$candidate" ]]; then
                if PARSED_OAUTH="$(parse_google_oauth_file "$candidate")"; then
                    GOOGLE_CLIENT_ID="$(sed -n '1p' <<<"$PARSED_OAUTH")"
                    GOOGLE_CLIENT_SECRET="$(sed -n '2p' <<<"$PARSED_OAUTH")"
                    if validate_google_oauth_pair "$GOOGLE_CLIENT_ID" "$GOOGLE_CLIENT_SECRET"; then
                        break
                    fi
                    GOOGLE_CLIENT_ID=""
                    GOOGLE_CLIENT_SECRET=""
                else
                    echo "warning: ignoring invalid Google OAuth JSON at $candidate" >&2
                fi
            fi
        done
    fi

    if [[ -n "$GOOGLE_CLIENT_ID" && -n "$GOOGLE_CLIENT_SECRET" ]]; then
        plutil -replace GoogleOAuthClientID -string "$GOOGLE_CLIENT_ID" "$APP/Contents/Info.plist"
        plutil -replace GoogleOAuthClientSecret -string "$GOOGLE_CLIENT_SECRET" "$APP/Contents/Info.plist"
        echo "Embedded Google OAuth client (${GOOGLE_CLIENT_ID:0:12}…) into Info.plist"
    else
        echo "Note: no valid Google Desktop OAuth client found; users on a fresh Mac will be prompted to import a client JSON (set WOOZY_GOOGLE_OAUTH_FILE or Scripts/google-oauth.local.json)."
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
