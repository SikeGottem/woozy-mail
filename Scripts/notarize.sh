#!/bin/bash
# Submits a Developer-ID-signed .app or .dmg to Apple's Notary Service, waits for approval, staples the ticket, and verifies with Gatekeeper (spctl).
# Usage: Scripts/notarize.sh <path-to-app-or-dmg>
# Uses keychain profile WOOZY_NOTARY_PROFILE (default: woozy-notary).
set -euo pipefail

if [[ $# -ne 1 ]]; then
    echo "usage: Scripts/notarize.sh <path-to-app-or-dmg>" >&2
    exit 2
fi

TARGET="$1"
PROFILE="${WOOZY_NOTARY_PROFILE:-woozy-notary}"

if [[ ! -e "$TARGET" ]]; then
    echo "error: not found: $TARGET" >&2
    exit 1
fi

# Verify the artifact is actually signed with a Developer ID certificate (Apple rejects ad-hoc signatures).
SIGN_INFO="$(codesign -dvv "$TARGET" 2>&1 || true)"
if ! grep -q "Authority=Developer ID Application:" <<<"$SIGN_INFO"; then
    echo "error: $TARGET is not signed with a Developer ID Application certificate." >&2
    echo "Install a Developer ID Application certificate first (see RELEASING.md)." >&2
    exit 1
fi

SUBMIT_FILE="$TARGET"
TMP_DIR=""
cleanup() {
    if [[ -n "$TMP_DIR" && -d "$TMP_DIR" ]]; then rm -rf "$TMP_DIR"; fi
}
trap cleanup EXIT

if [[ "$TARGET" == *.app ]]; then
    TMP_DIR="$(mktemp -d)"
    SUBMIT_FILE="$TMP_DIR/$(basename "$TARGET" .app).zip"
    echo "Zipping $(basename "$TARGET") for Apple notarization…"
    ditto -c -k --sequesterRsrc --keepParent "$TARGET" "$SUBMIT_FILE"
fi

echo "Submitting $(basename "$TARGET") to Apple Notary Service (profile: $PROFILE)…"
OUT_JSON="$(mktemp)"
trap 'rm -f "$OUT_JSON"; cleanup' EXIT

set +e
xcrun notarytool submit "$SUBMIT_FILE" --keychain-profile "$PROFILE" --wait --output-format json >"$OUT_JSON"
STATUS_CODE=$?
set -e

SUBMISSION_ID="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get("id",""))' "$OUT_JSON" 2>/dev/null || true)"
NOTARY_STATUS="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get("status",""))' "$OUT_JSON" 2>/dev/null || true)"

if [[ $STATUS_CODE -ne 0 || "$NOTARY_STATUS" != "Accepted" ]]; then
    echo "error: Apple notarization failed for $(basename "$TARGET") (status: ${NOTARY_STATUS:-unknown})." >&2
    cat "$OUT_JSON" >&2
    if [[ -n "$SUBMISSION_ID" ]]; then
        echo "--- Apple notarization log ($SUBMISSION_ID) ---" >&2
        xcrun notarytool log "$SUBMISSION_ID" --keychain-profile "$PROFILE" >&2 || true
    fi
    exit 1
fi

echo "Notarization accepted ($SUBMISSION_ID). Stapling ticket…"
xcrun stapler staple "$TARGET"
xcrun stapler validate "$TARGET"

if [[ "$TARGET" == *.app ]]; then
    spctl --assess --type execute --verbose=2 "$TARGET"
else
    spctl --assess --type open --context context:primary-signature --verbose=2 "$TARGET"
fi
echo "Notarized and verified: $TARGET"
