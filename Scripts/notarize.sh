#!/bin/bash
# Submits a Developer-ID-signed .app or .dmg to Apple's Notary Service, waits for approval, staples the ticket, and verifies with Gatekeeper (spctl).
# Usage: Scripts/notarize.sh <path-to-app-or-dmg>
# Environment overrides:
#   WOOZY_NOTARY_PROFILE  Keychain profile name (default: woozy-notary)
#   WOOZY_KEYCHAIN_PATH   Optional Keychain path passed to notarytool (--keychain)
#   WOOZY_NOTARY_TIMEOUT  Submission wait timeout (default: 30m)
set -euo pipefail

if [[ $# -ne 1 ]]; then
    echo "usage: Scripts/notarize.sh <path-to-app-or-dmg>" >&2
    exit 2
fi

# Normalize any trailing slash (e.g. tab-completed "dist/Woozy Mail.app/").
TARGET="${1%/}"
if [[ -z "$TARGET" ]]; then
    echo "error: empty target path" >&2
    exit 2
fi

PROFILE="${WOOZY_NOTARY_PROFILE:-woozy-notary}"
KEYCHAIN_PATH="${WOOZY_KEYCHAIN_PATH:-}"
TIMEOUT="${WOOZY_NOTARY_TIMEOUT:-30m}"

if [[ ! -e "$TARGET" ]]; then
    echo "error: not found: $TARGET" >&2
    exit 1
fi

TARGET_KIND=""
if [[ -d "$TARGET" && "$TARGET" == *.app ]]; then
    TARGET_KIND="app"
elif [[ -f "$TARGET" && "$TARGET" == *.dmg ]]; then
    TARGET_KIND="dmg"
else
    echo "error: unsupported target (expected a .app bundle directory or .dmg file): $TARGET" >&2
    exit 1
fi

if [[ -n "$KEYCHAIN_PATH" && ! -f "$KEYCHAIN_PATH" ]]; then
    echo "error: WOOZY_KEYCHAIN_PATH does not exist: $KEYCHAIN_PATH" >&2
    exit 1
fi

KEYCHAIN_ARGS=()
if [[ -n "$KEYCHAIN_PATH" ]]; then
    KEYCHAIN_ARGS=(--keychain "$KEYCHAIN_PATH")
fi

# Preflight BEFORE zipping/uploading: verify code signature, Developer ID authority, Hardened Runtime, and timestamp.
if [[ "$TARGET_KIND" == "app" ]]; then
    if ! codesign --verify --deep --strict "$TARGET" 2>&1; then
        echo "error: codesign verification failed for $TARGET." >&2
        exit 1
    fi
else
    if ! codesign --verify --verbose=2 "$TARGET" 2>&1; then
        echo "error: codesign verification failed for $TARGET." >&2
        exit 1
    fi
fi

SIGN_INFO="$(codesign -dvv "$TARGET" 2>&1 || true)"
if ! grep -q "^Authority=Developer ID Application:" <<<"$SIGN_INFO"; then
    echo "error: $TARGET is not signed with a Developer ID Application certificate." >&2
    echo "Install a Developer ID Application certificate first (see RELEASING.md or run Scripts/doctor-release.sh)." >&2
    exit 1
fi
if ! grep -q "^Timestamp=" <<<"$SIGN_INFO"; then
    echo "error: $TARGET is missing a secure signing timestamp (--timestamp)." >&2
    exit 1
fi
if [[ "$TARGET_KIND" == "app" ]]; then
    if ! grep -Eq "flags=.*runtime" <<<"$SIGN_INFO"; then
        echo "error: $TARGET is missing Hardened Runtime (--options runtime)." >&2
        exit 1
    fi
    HELPER="$TARGET/Contents/Helpers/Woozy Todo.app"
    if [[ -d "$HELPER" ]]; then
        codesign --verify --strict "$HELPER"
        HELPER_INFO="$(codesign -dvv "$HELPER" 2>&1 || true)"
        if ! grep -q "^Authority=Developer ID Application:" <<<"$HELPER_INFO" \
            || ! grep -Eq "flags=.*runtime" <<<"$HELPER_INFO" \
            || ! grep -q "^Timestamp=" <<<"$HELPER_INFO"; then
            echo "error: embedded helper $HELPER is missing Developer ID signature, Hardened Runtime, or secure timestamp." >&2
            exit 1
        fi
    fi
fi

# Preflight the notarytool Keychain profile before creating a zip or uploading.
if ! xcrun notarytool history --keychain-profile "$PROFILE" ${KEYCHAIN_ARGS[@]+"${KEYCHAIN_ARGS[@]}"} >/dev/null 2>&1; then
    echo "error: notarytool keychain profile '$PROFILE' is unavailable or invalid." >&2
    echo "Run Scripts/doctor-release.sh or see RELEASING.md to configure '$PROFILE'." >&2
    exit 1
fi

TMP_DIR=""
OUT_JSON=""
ERR_LOG=""
cleanup() {
    if [[ -n "$TMP_DIR" && -d "$TMP_DIR" ]]; then rm -rf "$TMP_DIR"; fi
    if [[ -n "$OUT_JSON" && -f "$OUT_JSON" ]]; then rm -f "$OUT_JSON"; fi
    if [[ -n "$ERR_LOG" && -f "$ERR_LOG" ]]; then rm -f "$ERR_LOG"; fi
}
trap cleanup EXIT INT TERM

SUBMIT_FILE="$TARGET"
if [[ "$TARGET_KIND" == "app" ]]; then
    TMP_DIR="$(mktemp -d)"
    SUBMIT_FILE="$TMP_DIR/$(basename "$TARGET" .app).zip"
    echo "Zipping $(basename "$TARGET") for Apple notarization…"
    ditto -c -k --sequesterRsrc --keepParent "$TARGET" "$SUBMIT_FILE"
fi

echo "Submitting $(basename "$TARGET") to Apple Notary Service (profile: $PROFILE, timeout: $TIMEOUT)…"
OUT_JSON="$(mktemp)"
ERR_LOG="$(mktemp)"

set +e
xcrun notarytool submit "$SUBMIT_FILE" \
    --keychain-profile "$PROFILE" \
    ${KEYCHAIN_ARGS[@]+"${KEYCHAIN_ARGS[@]}"} \
    --wait \
    --timeout "$TIMEOUT" \
    --output-format json \
    >"$OUT_JSON" 2>"$ERR_LOG"
STATUS_CODE=$?
set -e

SUBMISSION_ID="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get("id",""))' "$OUT_JSON" 2>/dev/null || true)"
NOTARY_STATUS="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get("status",""))' "$OUT_JSON" 2>/dev/null || true)"

if [[ $STATUS_CODE -ne 0 || "$NOTARY_STATUS" != "Accepted" ]]; then
    echo "error: Apple notarization failed for $(basename "$TARGET") (exit: $STATUS_CODE, status: ${NOTARY_STATUS:-unknown})." >&2
    if [[ -s "$ERR_LOG" ]]; then
        echo "--- notarytool stderr ---" >&2
        cat "$ERR_LOG" >&2
    fi
    if [[ -s "$OUT_JSON" ]]; then
        echo "--- notarytool stdout ---" >&2
        cat "$OUT_JSON" >&2
    fi
    if [[ -n "$SUBMISSION_ID" ]]; then
        echo "--- Apple notarization log ($SUBMISSION_ID) ---" >&2
        xcrun notarytool log "$SUBMISSION_ID" \
            --keychain-profile "$PROFILE" \
            ${KEYCHAIN_ARGS[@]+"${KEYCHAIN_ARGS[@]}"} >&2 || true
    fi
    exit 1
fi

echo "Notarization accepted ($SUBMISSION_ID). Stapling ticket…"
xcrun stapler staple "$TARGET"
xcrun stapler validate "$TARGET"

if [[ "$TARGET_KIND" == "app" ]]; then
    spctl -a -vvv -t exec "$TARGET"
    HELPER="$TARGET/Contents/Helpers/Woozy Todo.app"
    if [[ -d "$HELPER" ]]; then
        spctl -a -vvv -t exec "$HELPER"
    fi
else
    spctl -a -vvv -t open --context context:primary-signature "$TARGET"
fi
echo "Notarized and verified: $TARGET"
