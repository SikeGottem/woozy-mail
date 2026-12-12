#!/bin/bash
# Builds a release "Woozy Mail.app" with Sparkle 2, Woozy Todo.app helper, optional Google OAuth client, and strict inside-out Developer ID + Hardened Runtime signing (or ad-hoc for local dev).
# Usage: Scripts/package-app.sh [--require-developer-id]
# Environment overrides:
#   WOOZY_MAIL_DIST              Output folder (default: dist/)
#   WOOZY_MAIL_SCRATCH           SwiftPM scratch folder (default: .build)
#   WOOZY_MAIL_VERSION / BUILD   Override Scripts/version.sh for one build
#   WOOZY_CODESIGN_IDENTITY      Developer ID Application SHA-1 hash or exact name (default: auto-detect)
#   WOOZY_TEAM_ID                Optional Apple Team ID for multi-team certificate disambiguation
#   WOOZY_KEYCHAIN_PATH          Optional Keychain path passed to security/codesign (--keychain)
#   WOOZY_REQUIRE_DEVELOPER_ID=1 Fail closed if no valid Developer ID Application identity is available
#   WOOZY_ADHOC_SIGN=1           Force ad-hoc signing for local dev (incompatible with --require-developer-id)
#   WOOZY_GOOGLE_CLIENT_ID / WOOZY_GOOGLE_CLIENT_SECRET  Google OAuth Desktop client to embed in Info.plist
#   WOOZY_GOOGLE_OAUTH_FILE      Path to a Google OAuth client JSON file (default: Scripts/google-oauth.local.json, then ~/Library/Application Support/gogcli/credentials.json)
#   WOOZY_SKIP_GOOGLE_OAUTH=1    Do not embed Google OAuth keys in Info.plist
set -euo pipefail

REQUIRE_DEV_ID="${WOOZY_REQUIRE_DEVELOPER_ID:-0}"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --require-developer-id)
            REQUIRE_DEV_ID="1"
            shift
            ;;
        -h|--help)
            echo "usage: Scripts/package-app.sh [--require-developer-id]"
            exit 0
            ;;
        *)
            echo "error: unknown option: $1" >&2
            echo "usage: Scripts/package-app.sh [--require-developer-id]" >&2
            exit 2
            ;;
    esac
done

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/Scripts/version.sh"
VERSION="${WOOZY_MAIL_VERSION:-$VERSION}"
BUILD="${WOOZY_MAIL_BUILD:-$BUILD}"
# Updates are trusted by this key's signature: the private half is in the owner's login Keychain (account woozy-mail).
PUBLIC_KEY="6egZ6NyUhHvhnqjRj556IVcABRLG20VOWLhl7y51Qoo="
FEED="https://github.com/SikeGottem/woozy-mail/releases/latest/download/appcast.xml"
APP="${WOOZY_MAIL_DIST:-$ROOT/dist}/Woozy Mail.app"
KEYCHAIN_PATH="${WOOZY_KEYCHAIN_PATH:-}"
TEAM_ID="${WOOZY_TEAM_ID:-}"
SCRATCH=()
if [[ -n "${WOOZY_MAIL_SCRATCH:-}" ]]; then SCRATCH=(--scratch-path "$WOOZY_MAIL_SCRATCH"); fi

# Fail-closed check BEFORE compiling: resolve and validate signing identity upfront.
if [[ "$REQUIRE_DEV_ID" == "1" && "${WOOZY_ADHOC_SIGN:-0}" == "1" ]]; then
    echo "error: --require-developer-id / WOOZY_REQUIRE_DEVELOPER_ID=1 cannot be combined with WOOZY_ADHOC_SIGN=1." >&2
    exit 1
fi

if [[ -n "$KEYCHAIN_PATH" && ! -f "$KEYCHAIN_PATH" ]]; then
    echo "error: WOOZY_KEYCHAIN_PATH does not exist: $KEYCHAIN_PATH" >&2
    exit 1
fi

list_dev_id_identities() {
    local raw
    if [[ -n "$KEYCHAIN_PATH" ]]; then
        raw="$(security find-identity -v -p codesigning "$KEYCHAIN_PATH" 2>/dev/null || true)"
    else
        raw="$(security find-identity -v -p codesigning 2>/dev/null || true)"
    fi
    # Emit deduplicated lines formatted as "<40-hex-sha1>\t<Developer ID Application: ...>"
    awk '
        match($0, /[0-9A-Fa-f]{40}/) {
            sha = toupper(substr($0, RSTART, RLENGTH))
            if (match($0, /"Developer ID Application: [^"]+"/)) {
                label = substr($0, RSTART + 1, RLENGTH - 2)
                if (!seen[sha]++) {
                    print sha "\t" label
                }
            }
        }
    ' <<<"$raw"
}

SIGN_HASH=""
SIGN_LABEL=""
if [[ "${WOOZY_ADHOC_SIGN:-0}" == "1" ]]; then
    SIGN_HASH="-"
    SIGN_LABEL="ad-hoc (-)"
else
    DEV_IDENTITIES="$(list_dev_id_identities)"

    if [[ -n "${WOOZY_CODESIGN_IDENTITY:-}" ]]; then
        REQ_ID="$WOOZY_CODESIGN_IDENTITY"
        if [[ "$REQ_ID" == "-" ]]; then
            if [[ "$REQUIRE_DEV_ID" == "1" ]]; then
                echo "error: ad-hoc signing ('-') is refused when --require-developer-id is active." >&2
                exit 1
            fi
            SIGN_HASH="-"
            SIGN_LABEL="ad-hoc (-)"
        else
            if [[ "$REQ_ID" == *"Apple Development:"* ]]; then
                echo "error: WOOZY_CODESIGN_IDENTITY ('$REQ_ID') is an Apple Development certificate, not a Developer ID Application certificate." >&2
                echo "Apple Notary Service and Gatekeeper require a 'Developer ID Application' certificate." >&2
                exit 1
            fi
            REQ_UPPER="$(tr '[:lower:]' '[:upper:]' <<<"$REQ_ID")"
            MATCHES="$(awk -F'\t' -v req="$REQ_ID" -v requ="$REQ_UPPER" '
                $1 == requ || $2 == req { print $0 }
            ' <<<"$DEV_IDENTITIES")"
            MATCH_COUNT="$(awk 'NF { c++ } END { print c+0 }' <<<"$MATCHES")"
            if [[ "$MATCH_COUNT" -eq 0 ]]; then
                echo "error: WOOZY_CODESIGN_IDENTITY ('$REQ_ID') does not match any valid 'Developer ID Application' certificate in Keychain." >&2
                if [[ -n "$DEV_IDENTITIES" ]]; then
                    echo "Available Developer ID Application identities:" >&2
                    awk -F'\t' '{ print "  " $1 "  " $2 }' <<<"$DEV_IDENTITIES" >&2
                else
                    echo "No valid 'Developer ID Application' certificates found (see RELEASING.md or run Scripts/doctor-release.sh)." >&2
                fi
                exit 1
            elif [[ "$MATCH_COUNT" -gt 1 ]]; then
                if [[ -n "$TEAM_ID" ]]; then
                    MATCHES="$(awk -F'\t' -v tid="($TEAM_ID)" 'index($2, tid) > 0 { print $0 }' <<<"$MATCHES")"
                    MATCH_COUNT="$(awk 'NF { c++ } END { print c+0 }' <<<"$MATCHES")"
                fi
                if [[ "$MATCH_COUNT" -ne 1 ]]; then
                    echo "error: ambiguous WOOZY_CODESIGN_IDENTITY ('$REQ_ID') matched multiple Developer ID Application certificates:" >&2
                    awk -F'\t' '{ print "  " $1 "  " $2 }' <<<"$MATCHES" >&2
                    echo "Set WOOZY_CODESIGN_IDENTITY to the exact 40-character SHA-1 hash above." >&2
                    exit 1
                fi
            fi
            SIGN_HASH="$(cut -f1 <<<"$MATCHES")"
            SIGN_LABEL="$(cut -f2 <<<"$MATCHES")"
        fi
    else
        FILTERED="$DEV_IDENTITIES"
        if [[ -n "$TEAM_ID" ]]; then
            FILTERED="$(awk -F'\t' -v tid="($TEAM_ID)" 'index($2, tid) > 0 { print $0 }' <<<"$DEV_IDENTITIES")"
        fi
        MATCH_COUNT="$(awk 'NF { c++ } END { print c+0 }' <<<"$FILTERED")"
        if [[ "$MATCH_COUNT" -eq 0 ]]; then
            if [[ "$REQUIRE_DEV_ID" == "1" ]]; then
                echo "error: no valid 'Developer ID Application' certificate found${TEAM_ID:+ for team $TEAM_ID}." >&2
                echo "Run Scripts/doctor-release.sh or see RELEASING.md to install a Developer ID Application certificate." >&2
                exit 1
            fi
            SIGN_HASH="-"
            SIGN_LABEL="ad-hoc (-)"
        elif [[ "$MATCH_COUNT" -gt 1 ]]; then
            echo "Warning: multiple 'Developer ID Application' certificates found in Keychain:" >&2
            awk -F'\t' '{ print "  " $1 "  " $2 }' <<<"$FILTERED" >&2
            if [[ "$REQUIRE_DEV_ID" == "1" ]]; then
                echo "error: set WOOZY_CODESIGN_IDENTITY=<40-char-SHA1> or WOOZY_TEAM_ID=<TEAM_ID> to disambiguate." >&2
                exit 1
            fi
            echo "Selecting the first match; set WOOZY_CODESIGN_IDENTITY or WOOZY_TEAM_ID to pin explicitly." >&2
            SIGN_HASH="$(head -n1 <<<"$FILTERED" | cut -f1)"
            SIGN_LABEL="$(head -n1 <<<"$FILTERED" | cut -f2)"
        else
            SIGN_HASH="$(cut -f1 <<<"$FILTERED")"
            SIGN_LABEL="$(cut -f2 <<<"$FILTERED")"
        fi
    fi
fi

# Unified cleanup trap for temporary iconset directory.
ICONSET_PARENT=""
cleanup() {
    if [[ -n "$ICONSET_PARENT" && -d "$ICONSET_PARENT" ]]; then
        rm -rf "$ICONSET_PARENT"
    fi
}
trap cleanup EXIT INT TERM

cd "$ROOT"
swift build -c release --product WoozyMail ${SCRATCH[@]+"${SCRATCH[@]}"}
swift build -c release --product WoozyTodo ${SCRATCH[@]+"${SCRATCH[@]}"}
BIN_DIR="$(swift build -c release --show-bin-path ${SCRATCH[@]+"${SCRATCH[@]}"})"
BIN="$BIN_DIR/WoozyMail"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
# A cached SwiftPM build can come from a shell with umask 077.
install -m 755 "$BIN" "$APP/Contents/MacOS/WoozyMail"

# Sparkle goes in Contents/Frameworks. ditto --norsrc keeps symlinks while stripping resource forks/AppleDouble detritus.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
ditto --norsrc "$BIN_DIR/Sparkle.framework" "$SPARKLE"
SPARKLE_VER="B"
if [[ -L "$SPARKLE/Versions/Current" ]]; then
    SPARKLE_VER="$(readlink "$SPARKLE/Versions/Current")"
fi
# Strip development-only headers/modules so unused files are neither shipped nor sealed.
rm -rf \
    "$SPARKLE/Headers" "$SPARKLE/PrivateHeaders" "$SPARKLE/Modules" \
    "$SPARKLE/Versions/$SPARKLE_VER/Headers" \
    "$SPARKLE/Versions/$SPARKLE_VER/PrivateHeaders" \
    "$SPARKLE/Versions/$SPARKLE_VER/Modules"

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
install -m 755 "$BIN_DIR/WoozyTodo" "$HELPER/Contents/MacOS/WoozyTodo"
ICONSET_PARENT="$(mktemp -d)"
ICONSET="$ICONSET_PARENT/AppIcon.iconset"
swift "$ROOT/Scripts/make-todo-icon.swift" "$ICONSET"
iconutil -c icns "$ICONSET" -o "$HELPER/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET_PARENT"
ICONSET_PARENT=""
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

# Strip extended attributes (com.apple.provenance, FinderInfo, quarantine) before signing so codesign never fails on detritus.
xattr -cr "$APP"

sign_item() {
    local target="$1"
    shift
    local args=(--force)
    if [[ "$SIGN_HASH" == "-" ]]; then
        args+=(--sign -)
    else
        args+=(--options runtime --timestamp --sign "$SIGN_HASH")
        if [[ -n "$KEYCHAIN_PATH" ]]; then
            args+=(--keychain "$KEYCHAIN_PATH")
        fi
    fi
    if [[ $# -gt 0 ]]; then
        args+=("$@")
    fi
    codesign "${args[@]}" "$target"
}

# Dynamically discover and sign any additional nested binaries/bundles (excluding Sparkle.framework, handled explicitly below), deepest-first.
sign_nested_extras() {
    local search_root="$1"
    [[ -d "$search_root" ]] || return 0
    local nested_items=()
    while IFS= read -r item; do
        [[ -n "$item" ]] && nested_items+=("$item")
    done < <(
        find "$search_root" \
            \( -path "$SPARKLE" -o -path "$SPARKLE/*" \) -prune -o \
            \( -name "*.dylib" -o -name "*.so" -o -name "*.bundle" -o -name "*.xpc" -o -name "*.framework" \) -print \
            | awk '{ print gsub(/\//, "/"), $0 }' | sort -rn | cut -d' ' -f2-
    )
    if [[ ${#nested_items[@]} -gt 0 ]]; then
        for item in "${nested_items[@]}"; do
            sign_item "$item"
        done
    fi
}

if [[ "$SIGN_HASH" != "-" ]]; then
    echo "Signing with Developer ID + Hardened Runtime: $SIGN_LABEL ($SIGN_HASH)"
fi

# Strict inside-out signing order (never --deep):
# 1. Any extra nested libraries/bundles/plugins under Frameworks, PlugIns, and Woozy Todo.app
sign_nested_extras "$APP/Contents/Frameworks"
sign_nested_extras "$APP/Contents/PlugIns"
sign_nested_extras "$HELPER/Contents"

# 2. Sparkle 2 components inside-out:
#    - Installer.xpc
#    - Downloader.xpc (preserve upstream sandbox/network entitlements)
#    - Autoupdate (OMIT --preserve-metadata=entitlements so upstream org.sparkle-project identifier is dropped)
#    - Updater.app
#    - Sparkle.framework
SPARKLE_BASE="$SPARKLE/Versions/$SPARKLE_VER"
if [[ -d "$SPARKLE_BASE/XPCServices/Installer.xpc" ]]; then
    sign_item "$SPARKLE_BASE/XPCServices/Installer.xpc"
fi
if [[ -d "$SPARKLE_BASE/XPCServices/Downloader.xpc" ]]; then
    sign_item "$SPARKLE_BASE/XPCServices/Downloader.xpc" --preserve-metadata=entitlements
fi
if [[ -f "$SPARKLE_BASE/Autoupdate" ]]; then
    sign_item "$SPARKLE_BASE/Autoupdate"
fi
if [[ -d "$SPARKLE_BASE/Updater.app" ]]; then
    sign_item "$SPARKLE_BASE/Updater.app"
fi
sign_item "$SPARKLE"

# 3. Embedded helper app (Woozy Todo.app)
if [[ "$SIGN_HASH" == "-" ]]; then
    sign_item "$HELPER"
    sign_item "$APP"
else
    sign_item "$HELPER" --entitlements "$ROOT/Scripts/entitlements/WoozyTodo.entitlements"
    sign_item "$APP" --entitlements "$ROOT/Scripts/entitlements/WoozyMail.entitlements"
fi

# Verify the outer bundle, helper bundle, and Sparkle framework explicitly.
codesign --verify --deep --strict --verbose=2 "$APP"
codesign --verify --strict --verbose=2 "$HELPER"
codesign --verify --strict --verbose=2 "$SPARKLE"

# When Developer ID signing is active, verify every Mach-O binary in the app bundle for Hardened Runtime,
# secure timestamp, consistent TeamIdentifier, and zero get-task-allow entitlements.
if [[ "$SIGN_HASH" != "-" ]]; then
    EXPECTED_TEAM="$(codesign -dvv "$APP" 2>&1 | sed -n 's/^TeamIdentifier=//p' | head -n1 || true)"
    if [[ -z "$EXPECTED_TEAM" || "$EXPECTED_TEAM" == "not set" ]]; then
        echo "error: expected valid TeamIdentifier on $APP after Developer ID signing." >&2
        exit 1
    fi
    while IFS= read -r macho; do
        [[ -n "$macho" ]] || continue
        if ! file -b "$macho" | grep -q "Mach-O"; then
            continue
        fi
        INFO="$(codesign -dvv "$macho" 2>&1 || true)"
        if ! grep -Eq 'flags=.*runtime' <<<"$INFO"; then
            echo "error: Mach-O binary missing Hardened Runtime flag: $macho" >&2
            exit 1
        fi
        if ! grep -q '^Timestamp=' <<<"$INFO"; then
            echo "error: Mach-O binary missing secure timestamp: $macho" >&2
            exit 1
        fi
        BIN_TEAM="$(sed -n 's/^TeamIdentifier=//p' <<<"$INFO" | head -n1 || true)"
        if [[ "$BIN_TEAM" != "$EXPECTED_TEAM" ]]; then
            echo "error: TeamIdentifier mismatch on $macho (got '${BIN_TEAM:-none}', expected '$EXPECTED_TEAM')" >&2
            exit 1
        fi
        ENTS="$(codesign -d --entitlements :- "$macho" 2>/dev/null || true)"
        if grep -q "com.apple.security.get-task-allow" <<<"$ENTS"; then
            echo "error: forbidden com.apple.security.get-task-allow entitlement found on $macho" >&2
            exit 1
        fi
    done < <(find "$APP" -type f)
    echo "Verified Developer ID signature, Hardened Runtime, timestamps, and Team ID ($EXPECTED_TEAM) across all Mach-O binaries."
else
    cat >&2 <<'BANNER'
================================================================================
WARNING: AD-HOC SIGNED BUILD (LOCAL DEVELOPMENT ONLY)
  No 'Developer ID Application' certificate was used to sign Woozy Mail.app.
  macOS Gatekeeper WILL BLOCK this bundle on other Macs (macOS 15/26+) and
  Keychain ACLs will reset on every rebuild/update.
  For distributable builds, install a Developer ID Application certificate,
  run Scripts/doctor-release.sh, and build with --require-developer-id.
================================================================================
BANNER
fi

echo "Built: $APP ($VERSION, build $BUILD)"
