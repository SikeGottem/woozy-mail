#!/bin/bash
# Builds "Woozy Mail.app", optionally notarizes & staples it, wraps it in a styled drag-to-Applications DMG, signs the DMG with Developer ID when available, and optionally notarizes & staples the DMG.
# Usage: Scripts/make-dmg.sh [--require-developer-id]
# Environment overrides:
#   WOOZY_NOTARIZE=1             Notarize & staple both .app and .dmg (automatically enables --require-developer-id)
#   WOOZY_REQUIRE_DEVELOPER_ID=1 Fail closed if no valid Developer ID Application identity is available
#   WOOZY_CODESIGN_IDENTITY      Developer ID Application SHA-1 hash or exact name
#   WOOZY_TEAM_ID                Optional Apple Team ID for certificate disambiguation
#   WOOZY_KEYCHAIN_PATH          Optional Keychain path passed to security/codesign/notarytool
#   WOOZY_NOTARY_PROFILE         notarytool Keychain profile name (default: woozy-notary)
#   WOOZY_DMG_HEADLESS=1         Skip Finder AppleScript styling (recommended in CI/SSH)
#   WOOZY_ADHOC_SIGN=1           Force ad-hoc local build (incompatible with WOOZY_NOTARIZE=1 / --require-developer-id)
set -euo pipefail

REQUIRE_DEV_ID="${WOOZY_REQUIRE_DEVELOPER_ID:-0}"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --require-developer-id)
            REQUIRE_DEV_ID="1"
            shift
            ;;
        -h|--help)
            echo "usage: Scripts/make-dmg.sh [--require-developer-id]"
            exit 0
            ;;
        *)
            echo "error: unknown option: $1" >&2
            echo "usage: Scripts/make-dmg.sh [--require-developer-id]" >&2
            exit 2
            ;;
    esac
done

NOTARIZE="${WOOZY_NOTARIZE:-0}"
if [[ "$NOTARIZE" == "1" ]]; then
    REQUIRE_DEV_ID="1"
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="${WOOZY_MAIL_DIST:-$ROOT/dist}"
APP="$DIST/Woozy Mail.app"
KEYCHAIN_PATH="${WOOZY_KEYCHAIN_PATH:-}"
TEAM_ID="${WOOZY_TEAM_ID:-}"
NOTARY_PROFILE="${WOOZY_NOTARY_PROFILE:-woozy-notary}"
DMG_HEADLESS="${WOOZY_DMG_HEADLESS:-0}"

if [[ "$REQUIRE_DEV_ID" == "1" && "${WOOZY_ADHOC_SIGN:-0}" == "1" ]]; then
    echo "error: --require-developer-id / WOOZY_NOTARIZE=1 cannot be combined with WOOZY_ADHOC_SIGN=1." >&2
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

resolve_dev_id_hash() {
    local dev_identities matches match_count req_id req_upper filtered
    dev_identities="$(list_dev_id_identities)"
    if [[ -n "${WOOZY_CODESIGN_IDENTITY:-}" ]]; then
        req_id="$WOOZY_CODESIGN_IDENTITY"
        if [[ "$req_id" == "-" ]]; then
            if [[ "$REQUIRE_DEV_ID" == "1" ]]; then
                echo "error: ad-hoc signing ('-') is refused when --require-developer-id or WOOZY_NOTARIZE=1 is set." >&2
                return 1
            fi
            return 0
        fi
        if [[ "$req_id" == *"Apple Development:"* ]]; then
            echo "error: WOOZY_CODESIGN_IDENTITY ('$req_id') is an Apple Development certificate, not a Developer ID Application certificate." >&2
            return 1
        fi
        req_upper="$(tr '[:lower:]' '[:upper:]' <<<"$req_id")"
        matches="$(awk -F'\t' -v req="$req_id" -v requ="$req_upper" '$1 == requ || $2 == req { print $0 }' <<<"$dev_identities")"
        match_count="$(awk 'NF { c++ } END { print c+0 }' <<<"$matches")"
        if [[ "$match_count" -eq 0 ]]; then
            echo "error: WOOZY_CODESIGN_IDENTITY ('$req_id') does not match any valid 'Developer ID Application' certificate in Keychain." >&2
            return 1
        elif [[ "$match_count" -gt 1 && -n "$TEAM_ID" ]]; then
            matches="$(awk -F'\t' -v tid="($TEAM_ID)" 'index($2, tid) > 0 { print $0 }' <<<"$matches")"
            match_count="$(awk 'NF { c++ } END { print c+0 }' <<<"$matches")"
        fi
        if [[ "$match_count" -ne 1 ]]; then
            echo "error: ambiguous WOOZY_CODESIGN_IDENTITY ('$req_id'); specify a 40-char SHA-1 hash." >&2
            return 1
        fi
        cut -f1 <<<"$matches"
        return 0
    fi

    filtered="$dev_identities"
    if [[ -n "$TEAM_ID" ]]; then
        filtered="$(awk -F'\t' -v tid="($TEAM_ID)" 'index($2, tid) > 0 { print $0 }' <<<"$dev_identities")"
    fi
    match_count="$(awk 'NF { c++ } END { print c+0 }' <<<"$filtered")"
    if [[ "$match_count" -eq 0 ]]; then
        if [[ "$REQUIRE_DEV_ID" == "1" ]]; then
            echo "error: no valid 'Developer ID Application' certificate found${TEAM_ID:+ for team $TEAM_ID}." >&2
            echo "Run Scripts/doctor-release.sh or see RELEASING.md to configure signing." >&2
            return 1
        fi
        return 0
    elif [[ "$match_count" -gt 1 ]]; then
        if [[ "$REQUIRE_DEV_ID" == "1" ]]; then
            echo "error: multiple 'Developer ID Application' certificates found; set WOOZY_CODESIGN_IDENTITY=<40-char-SHA1> or WOOZY_TEAM_ID." >&2
            return 1
        fi
        head -n1 <<<"$filtered" | cut -f1
        return 0
    else
        cut -f1 <<<"$filtered"
        return 0
    fi
}

# Fail fast BEFORE compiling in package-app.sh when Developer ID or notarization is requested.
SIGN_HASH=""
if [[ "${WOOZY_ADHOC_SIGN:-0}" != "1" ]]; then
    SIGN_HASH="$(resolve_dev_id_hash)"
fi

if [[ "$NOTARIZE" == "1" ]]; then
    NOTARY_KEYCHAIN_ARGS=()
    if [[ -n "$KEYCHAIN_PATH" ]]; then
        NOTARY_KEYCHAIN_ARGS=(--keychain "$KEYCHAIN_PATH")
    fi
    if ! xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" ${NOTARY_KEYCHAIN_ARGS[@]+"${NOTARY_KEYCHAIN_ARGS[@]}"} >/dev/null 2>&1; then
        echo "error: WOOZY_NOTARIZE=1 requires a working notarytool keychain profile '$NOTARY_PROFILE'." >&2
        echo "Run Scripts/doctor-release.sh or see RELEASING.md to configure '$NOTARY_PROFILE' before building." >&2
        exit 1
    fi
fi

PKG_ARGS=()
if [[ "$REQUIRE_DEV_ID" == "1" ]]; then
    PKG_ARGS+=(--require-developer-id)
fi

if [[ -n "$SIGN_HASH" ]]; then
    WOOZY_CODESIGN_IDENTITY="$SIGN_HASH" \
        WOOZY_REQUIRE_DEVELOPER_ID="$REQUIRE_DEV_ID" \
        "$ROOT/Scripts/package-app.sh" ${PKG_ARGS[@]+"${PKG_ARGS[@]}"}
else
    WOOZY_REQUIRE_DEVELOPER_ID="$REQUIRE_DEV_ID" \
        "$ROOT/Scripts/package-app.sh" ${PKG_ARGS[@]+"${PKG_ARGS[@]}"}
fi

if [[ "$NOTARIZE" == "1" ]]; then
    "$ROOT/Scripts/notarize.sh" "$APP"
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
DMG="$DIST/Woozy-Mail-$VERSION.dmg"
VOLNAME="Woozy Mail $VERSION"

STAGE=""
RW_DMG_DIR=""
RW_DMG=""
MOUNT=""
MOUNT_ACTIVE="0"

detach_mount() {
    if [[ "$MOUNT_ACTIVE" == "1" && -n "$MOUNT" ]]; then
        local attempt
        for attempt in 1 2 3; do
            if hdiutil detach "$MOUNT" >/dev/null 2>&1; then
                MOUNT_ACTIVE="0"
                return 0
            fi
            sleep 1
        done
        hdiutil detach -force "$MOUNT" >/dev/null 2>&1 || true
        MOUNT_ACTIVE="0"
    fi
}

cleanup() {
    detach_mount
    if [[ -n "$MOUNT" && -d "$MOUNT" ]]; then rm -rf "$MOUNT"; fi
    if [[ -n "$RW_DMG_DIR" && -d "$RW_DMG_DIR" ]]; then rm -rf "$RW_DMG_DIR"; fi
    if [[ -n "$STAGE" && -d "$STAGE" ]]; then rm -rf "$STAGE"; fi
}
trap cleanup EXIT INT TERM

STAGE="$(mktemp -d)"
RW_DMG_DIR="$(mktemp -d)"
RW_DMG="$RW_DMG_DIR/Woozy-Mail-$VERSION-rw.dmg"
MOUNT="$(mktemp -d)"

# Stage the app (with its stapled notarization ticket if notarized) and /Applications drop target.
ditto "$APP" "$STAGE/Woozy Mail.app"
codesign --verify --deep --strict "$STAGE/Woozy Mail.app"
ln -s /Applications "$STAGE/Applications"

# Create a temporary read-write UDRW image with retries for transient APFS/Spotlight "Resource busy" errors.
CREATE_OK="0"
for attempt in 1 2 3; do
    rm -f "$RW_DMG"
    if hdiutil create -fs HFS+ -volname "$VOLNAME" -srcfolder "$STAGE" -ov -format UDRW "$RW_DMG" >/dev/null; then
        CREATE_OK="1"
        break
    fi
    echo "Warning: hdiutil create attempt $attempt failed; retrying in 2s…" >&2
    sleep 2
done
if [[ "$CREATE_OK" != "1" ]]; then
    echo "error: hdiutil create failed after 3 attempts." >&2
    exit 1
fi

STYLE_FINDER="0"
if [[ "$DMG_HEADLESS" != "1" && -z "${CI:-}" && -z "${SSH_CONNECTION:-}" ]] && pgrep -xq Finder; then
    STYLE_FINDER="1"
fi

# Omit -nobrowse only when interactive Finder styling is active so Finder can see and style the mounted volume.
ATTACH_ARGS=(-readwrite -noverify -mountpoint "$MOUNT")
if [[ "$STYLE_FINDER" != "1" ]]; then
    ATTACH_ARGS+=(-nobrowse)
fi
hdiutil attach "${ATTACH_ARGS[@]}" "$RW_DMG" >/dev/null
MOUNT_ACTIVE="1"

# Install custom volume icon if AppIcon.icns is present.
if [[ -f "$ROOT/Assets/AppIcon.icns" ]]; then
    cp "$ROOT/Assets/AppIcon.icns" "$MOUNT/.VolumeIcon.icns"
    SETFILE_BIN="$(command -v SetFile 2>/dev/null || xcrun -f SetFile 2>/dev/null || true)"
    if [[ -n "$SETFILE_BIN" && -x "$SETFILE_BIN" ]]; then
        "$SETFILE_BIN" -a C "$MOUNT" || true
    fi
fi

# Optionally style Finder icon view when running in an interactive desktop session (skip in CI/SSH/headless).
if [[ "$STYLE_FINDER" == "1" ]]; then
    osascript - "$MOUNT" >/dev/null 2>&1 <<'APPLESCRIPT' || true
on run argv
    set mountPath to item 1 of argv
    tell application "Finder"
        try
            set dmgDisk to item (POSIX file mountPath as alias)
            open dmgDisk
            tell container window of dmgDisk
                set current view to icon view
                set toolbar visible to false
                set statusbar visible to false
                set the bounds to {200, 140, 740, 480}
            end tell
            set viewOpts to the icon view options of container window of dmgDisk
            set arrangement of viewOpts to not arranged
            set icon size of viewOpts to 104
            set position of item "Woozy Mail.app" of container window of dmgDisk to {155, 165}
            set position of item "Applications" of container window of dmgDisk to {385, 165}
            close container window of dmgDisk
            update dmgDisk without registering applications
        end try
    end tell
end run
APPLESCRIPT
fi

# Strip Spotlight/FSEvents metadata clutter before converting.
rm -rf "$MOUNT/.fseventsd" "$MOUNT/.Trashes" 2>/dev/null || true
sync
detach_mount

rm -f "$DMG"
hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -ov -o "$DMG" >/dev/null
hdiutil verify "$DMG" >/dev/null

if [[ -n "$SIGN_HASH" ]]; then
    SIGN_ARGS=(--force --timestamp --sign "$SIGN_HASH")
    if [[ -n "$KEYCHAIN_PATH" ]]; then
        SIGN_ARGS+=(--keychain "$KEYCHAIN_PATH")
    fi
    codesign "${SIGN_ARGS[@]}" "$DMG"
    codesign --verify --verbose=2 "$DMG"
    if [[ "$NOTARIZE" == "1" ]]; then
        "$ROOT/Scripts/notarize.sh" "$DMG"
    fi
fi

DMG_SHA256="$(shasum -a 256 "$DMG" | awk '{print $1}')"
echo "Built: $DMG"
echo "SHA-256: $DMG_SHA256"

if [[ -n "$SIGN_HASH" && "$NOTARIZE" == "1" ]]; then
    echo "Trust status: Developer ID signed + Apple notarized + stapled"
elif [[ -n "$SIGN_HASH" ]]; then
    cat >&2 <<'BANNER'
================================================================================
WARNING: Developer ID signed ONLY — NOT notarized; Gatekeeper WILL block on other Macs.
  Re-run with WOOZY_NOTARIZE=1 (or use Scripts/release.sh) before distributing.
================================================================================
BANNER
else
    cat >&2 <<'BANNER'
================================================================================
WARNING: Ad-hoc / local-only — Gatekeeper WILL block on other Macs.
  Install a Developer ID Application certificate + notarytool profile,
  run Scripts/doctor-release.sh, and build with WOOZY_NOTARIZE=1.
================================================================================
BANNER
fi
