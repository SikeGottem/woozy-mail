#!/bin/bash
# Safe one-command macOS installer for Woozy Mail supporting both local source builds (zero Gatekeeper prompts) and checksum-verified release DMG installs.
# Usage:
#   Scripts/install.sh [--user] [--open]
#   Scripts/install.sh --dmg <path> [--sha256 <hex>] [--user] [--allow-adhoc] [--open]
# Never disables Gatekeeper globally and never modifies email attachment quarantine.
set -euo pipefail

DMG_PATH=""
EXPECTED_SHA256=""
USER_INSTALL="0"
ALLOW_ADHOC="0"
OPEN_APP="0"

usage() {
    cat <<'EOF'
usage:
  Scripts/install.sh [--user] [--open]
  Scripts/install.sh --dmg <path> [--sha256 <hex>] [--user] [--allow-adhoc] [--open]

Options:
  --dmg <path>    Install from a downloaded Woozy-Mail-<ver>.dmg instead of building from source
  --sha256 <hex>  Expected 64-char SHA-256 checksum for --dmg (verified strictly before mounting)
  --user          Install to ~/Applications/Woozy Mail.app instead of /Applications/Woozy Mail.app
  --allow-adhoc   Acknowledge installing an ad-hoc/unnotarized DMG and clear quarantine on that single app bundle
  --open          Launch Woozy Mail after installation
  -h, --help      Show this help
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dmg)
            if [[ $# -lt 2 || -z "$2" ]]; then
                echo "error: --dmg requires a file path" >&2
                usage >&2
                exit 2
            fi
            DMG_PATH="$2"
            shift 2
            ;;
        --sha256)
            if [[ $# -lt 2 || -z "$2" ]]; then
                echo "error: --sha256 requires a 64-character hex checksum" >&2
                usage >&2
                exit 2
            fi
            EXPECTED_SHA256="$(tr '[:upper:]' '[:lower:]' <<<"$2")"
            shift 2
            ;;
        --user)
            USER_INSTALL="1"
            shift
            ;;
        --allow-adhoc)
            ALLOW_ADHOC="1"
            shift
            ;;
        --open)
            OPEN_APP="1"
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "error: unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [[ -n "$EXPECTED_SHA256" && -z "$DMG_PATH" ]]; then
    echo "error: --sha256 can only be used together with --dmg <path>" >&2
    exit 2
fi

if [[ -n "$EXPECTED_SHA256" && ! "$EXPECTED_SHA256" =~ ^[0-9a-f]{64}$ ]]; then
    echo "error: --sha256 must be a 64-character hexadecimal SHA-256 digest" >&2
    exit 2
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
DEST_DIR="${WOOZY_INSTALL_DIR:-/Applications}"
if [[ "$USER_INSTALL" == "1" ]]; then
    DEST_DIR="$HOME/Applications"
fi
DEST_APP="$DEST_DIR/Woozy Mail.app"

MOUNT=""
MOUNT_ACTIVE="0"
STAGE_PARENT=""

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
    if [[ -n "$STAGE_PARENT" && -d "$STAGE_PARENT" ]]; then rm -rf "$STAGE_PARENT"; fi
}
trap cleanup EXIT INT TERM

quit_running_apps() {
    local app_name proc_name
    for pair in "Woozy Mail:WoozyMail" "Woozy Todo:WoozyTodo"; do
        app_name="${pair%%:*}"
        proc_name="${pair#*:}"
        if pgrep -x "$proc_name" >/dev/null 2>&1; then
            echo "Stopping running ${app_name}…"
            osascript -e "tell application \"$app_name\" to quit" >/dev/null 2>&1 || true
            local i
            for i in 1 2 3 4 5 6 7 8 9 10; do
                if ! pgrep -x "$proc_name" >/dev/null 2>&1; then
                    break
                fi
                sleep 0.5
            done
            if pgrep -x "$proc_name" >/dev/null 2>&1; then
                echo "Note: ${app_name} is still closing; sending polite SIGTERM to ${proc_name}…"
                pkill -TERM -x "$proc_name" >/dev/null 2>&1 || true
                sleep 1
            fi
        fi
    done
}

install_bundle_atomically() {
    local src_app="$1"
    if [[ ! -d "$src_app" ]]; then
        echo "error: source app bundle not found: $src_app" >&2
        exit 1
    fi
    mkdir -p "$DEST_DIR"
    if [[ ! -w "$DEST_DIR" ]]; then
        echo "error: cannot write to $DEST_DIR (pass --user to install into ~/Applications, or fix permissions)." >&2
        exit 1
    fi

    quit_running_apps

    STAGE_PARENT="$(mktemp -d "$DEST_DIR/.woozy-mail-install.XXXXXX")"
    local staged_app="$STAGE_PARENT/Woozy Mail.app"
    echo "Copying Woozy Mail.app into ${DEST_DIR}…"
    ditto "$src_app" "$staged_app"
    codesign --verify --deep --strict "$staged_app"

    local backup_app=""
    if [[ -e "$DEST_APP" ]]; then
        backup_app="$STAGE_PARENT/Woozy Mail.previous.app"
        mv "$DEST_APP" "$backup_app"
    fi
    if ! mv "$staged_app" "$DEST_APP"; then
        if [[ -n "$backup_app" && -e "$backup_app" ]]; then
            mv "$backup_app" "$DEST_APP" || true
        fi
        echo "error: failed to move staged app into $DEST_APP" >&2
        exit 1
    fi
    rm -rf "$STAGE_PARENT"
    STAGE_PARENT=""
    codesign --verify --deep --strict "$DEST_APP"
}

if [[ -z "$DMG_PATH" ]]; then
    # Mode 1: Local source build & install (carries no com.apple.quarantine; opens with zero Gatekeeper prompts).
    echo "Building Woozy Mail from local source…"
    "$ROOT/Scripts/package-app.sh"
    SRC_APP="${WOOZY_MAIL_DIST:-$ROOT/dist}/Woozy Mail.app"
    install_bundle_atomically "$SRC_APP"
    echo "Installed locally built app to: $DEST_APP"
    echo "Local source builds have no download quarantine and open without Gatekeeper prompts."
    if [[ "$OPEN_APP" == "1" ]]; then
        open "$DEST_APP"
    else
        echo "Launch with: open \"$DEST_APP\""
    fi
    exit 0
fi

# Mode 2: Release DMG installation with optional SHA-256 verification and safe Gatekeeper handling.
if [[ ! -f "$DMG_PATH" ]]; then
    echo "error: DMG file not found: $DMG_PATH" >&2
    exit 1
fi

ACTUAL_SHA256="$(shasum -a 256 "$DMG_PATH" | awk '{print tolower($1)}')"
echo "DMG SHA-256: $ACTUAL_SHA256"
if [[ -n "$EXPECTED_SHA256" ]]; then
    if [[ "$ACTUAL_SHA256" != "$EXPECTED_SHA256" ]]; then
        echo "error: SHA-256 checksum mismatch for $DMG_PATH!" >&2
        echo "  Expected: $EXPECTED_SHA256" >&2
        echo "  Actual:   $ACTUAL_SHA256" >&2
        echo "Refusing to mount or install." >&2
        exit 1
    fi
    echo "SHA-256 checksum verified."
fi

MOUNT="$(mktemp -d)"
echo "Mounting $(basename "$DMG_PATH") read-only…"
hdiutil attach -readonly -nobrowse -noverify -mountpoint "$MOUNT" "$DMG_PATH" >/dev/null
MOUNT_ACTIVE="1"

DMG_APP="$MOUNT/Woozy Mail.app"
if [[ ! -d "$DMG_APP" ]]; then
    echo "error: Woozy Mail.app not found inside $DMG_PATH" >&2
    exit 1
fi

# Verify signature & Gatekeeper trust while mounted read-only BEFORE modifying $DEST_APP.
codesign --verify --deep --strict "$DMG_APP"
SIGN_INFO="$(codesign -dvv "$DMG_APP" 2>&1 || true)"
TRUSTED_RELEASE="0"
if grep -q "^Authority=Developer ID Application:" <<<"$SIGN_INFO" \
    && spctl --assess --type execute "$DMG_APP" >/dev/null 2>&1; then
    TRUSTED_RELEASE="1"
else
    cat >&2 <<WARN

================================================================================
WARNING: AD-HOC / UNNOTARIZED BUILD DETECTED
  DMG source:       $DMG_PATH
  Target location:  $DEST_APP
  DMG SHA-256:      $ACTUAL_SHA256
  This DMG is NOT signed with a notarized Apple Developer ID certificate.
  macOS Gatekeeper will block launching it while com.apple.quarantine is set.
  For stronger security, build locally from source instead: Scripts/install.sh
================================================================================
WARN
    CONSENT="0"
    if [[ "$ALLOW_ADHOC" == "1" ]]; then
        CONSENT="1"
    elif [[ -t 0 ]]; then
        printf "Install unnotarized app to \"%s\" and clear com.apple.quarantine ONLY on that bundle? [y/N] " "$DEST_APP"
        read -r REPLY
        if [[ "$REPLY" =~ ^[Yy]$ ]]; then
            CONSENT="1"
        fi
    fi

    if [[ "$CONSENT" != "1" ]]; then
        echo "Refusing to install unnotarized DMG; \"$DEST_APP\" was NOT modified." >&2
        echo "Pass --allow-adhoc (or re-run interactively and answer y) if you explicitly trust this DMG's SHA-256." >&2
        exit 1
    fi
fi

install_bundle_atomically "$DMG_APP"
detach_mount

if [[ "$TRUSTED_RELEASE" == "1" ]]; then
    echo "Verified Gatekeeper trust: Developer ID signed and Apple notarized."
    echo "macOS quarantine metadata was left untouched."
else
    xattr -dr com.apple.quarantine "$DEST_APP"
    echo "Cleared com.apple.quarantine strictly on \"$DEST_APP\" (including Contents/Helpers/Woozy Todo.app)."
fi

echo "Installed to: $DEST_APP"
if [[ "$OPEN_APP" == "1" ]]; then
    open "$DEST_APP"
else
    echo "Launch with: open \"$DEST_APP\""
fi
