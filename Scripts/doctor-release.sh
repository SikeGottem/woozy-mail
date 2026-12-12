#!/bin/bash
# Preflight release & signing readiness diagnostic CLI checking toolchain, Developer ID cert, notarytool profile, Sparkle EdDSA key, OAuth config, entitlements, parity, and optional dist verification.
# Usage: Scripts/doctor-release.sh [--allow-adhoc] [--verify-dist] [--ci]
# Environment overrides:
#   WOOZY_TEAM_ID, WOOZY_CODESIGN_IDENTITY, WOOZY_NOTARY_PROFILE,
#   WOOZY_KEYCHAIN_PATH, WOOZY_MAIL_DIST, WOOZY_MAIL_SCRATCH, SPARKLE_ED_PRIVATE_KEY
set -euo pipefail

ALLOW_ADHOC="0"
VERIFY_DIST="0"
CI_MODE="0"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --allow-adhoc)
            ALLOW_ADHOC="1"
            shift
            ;;
        --verify-dist)
            VERIFY_DIST="1"
            shift
            ;;
        --ci)
            CI_MODE="1"
            shift
            ;;
        -h|--help)
            echo "usage: Scripts/doctor-release.sh [--allow-adhoc] [--verify-dist] [--ci]"
            exit 0
            ;;
        *)
            echo "error: unknown option: $1" >&2
            echo "usage: Scripts/doctor-release.sh [--allow-adhoc] [--verify-dist] [--ci]" >&2
            exit 2
            ;;
    esac
done

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
source "$ROOT/Scripts/version.sh"
DIST="${WOOZY_MAIL_DIST:-$ROOT/dist}"
SCRATCH_DIR="${WOOZY_MAIL_SCRATCH:-$ROOT/.build}"
[[ "$SCRATCH_DIR" = /* ]] || SCRATCH_DIR="$ROOT/$SCRATCH_DIR"
PROFILE="${WOOZY_NOTARY_PROFILE:-woozy-notary}"
KEYCHAIN_PATH="${WOOZY_KEYCHAIN_PATH:-}"
TEAM_ID="${WOOZY_TEAM_ID:-}"

PASS_COUNT=0
WARN_COUNT=0
FAIL_COUNT=0

pass() {
    PASS_COUNT=$((PASS_COUNT + 1))
    printf '[PASS] %s\n' "$1"
}

warn() {
    WARN_COUNT=$((WARN_COUNT + 1))
    printf '[WARN] %s\n' "$1"
    shift
    for hint in "$@"; do
        printf '       -> %s\n' "$hint"
    done
}

fail() {
    FAIL_COUNT=$((FAIL_COUNT + 1))
    printf '[FAIL] %s\n' "$1"
    shift
    for hint in "$@"; do
        printf '       -> %s\n' "$hint"
    done
}

echo "=== Woozy Mail macOS Release Doctor (v$VERSION build $BUILD) ==="
echo

# 1. Host & Toolchain
echo "--- 1. Host & Toolchain ---"
OS_VER="$(sw_vers -productVersion 2>/dev/null || echo "0.0")"
OS_MAJOR="${OS_VER%%.*}"
if [[ "$OS_MAJOR" =~ ^[0-9]+$ ]] && (( OS_MAJOR >= 26 )); then
    pass "macOS version: $OS_VER (>= 26 required)"
else
    fail "macOS version: $OS_VER (macOS 26+ required)" \
        "Upgrade to macOS 26+ (Tahoe) with Xcode 26 to build Woozy Mail."
fi

HOST_ARCH="$(uname -m 2>/dev/null || echo unknown)"
if [[ "$HOST_ARCH" == "arm64" ]]; then
    pass "Architecture: arm64 (Apple Silicon)"
else
    fail "Architecture: $HOST_ARCH (arm64 / Apple Silicon required)" \
        "Build macOS releases on an Apple Silicon Mac (or GitHub runner macos-26)."
fi

if command -v swift >/dev/null 2>&1; then
    SWIFT_VER="$(swift --version 2>/dev/null | sed -n 's/.*Apple Swift version \([0-9][0-9]*\.[0-9][0-9]*\).*/\1/p' | head -n1 || true)"
    SWIFT_MAJOR="${SWIFT_VER%%.*}"
    SWIFT_MINOR="${SWIFT_VER#*.}"
    if [[ "$SWIFT_MAJOR" =~ ^[0-9]+$ && "$SWIFT_MINOR" =~ ^[0-9]+$ ]] \
        && (( SWIFT_MAJOR > 6 || (SWIFT_MAJOR == 6 && SWIFT_MINOR >= 2) )); then
        pass "Swift toolchain: $SWIFT_VER (>= 6.2 required)"
    else
        fail "Swift toolchain: ${SWIFT_VER:-unknown} (Swift 6.2+ required)" \
            "Install Xcode 26+ and run: sudo xcode-select -s /Applications/Xcode.app"
    fi
else
    fail "swift not found in PATH" \
        "Install Xcode 26+ command-line tools: xcode-select --install"
fi

for tool in codesign spctl hdiutil ditto plutil xmllint python3; do
    if command -v "$tool" >/dev/null 2>&1; then
        pass "Tool available: $tool"
    else
        fail "Missing required tool: $tool" \
            "Install macOS Xcode command-line tools: xcode-select --install"
    fi
done

if [[ -x /usr/libexec/PlistBuddy ]]; then
    pass "Tool available: /usr/libexec/PlistBuddy"
else
    fail "Missing /usr/libexec/PlistBuddy" "Verify macOS base system installation."
fi

for xc_tool in notarytool stapler; do
    if xcrun -f "$xc_tool" >/dev/null 2>&1; then
        pass "Tool available: xcrun $xc_tool"
    else
        fail "Missing xcrun $xc_tool" \
            "Install Xcode 26+ and select it with: sudo xcode-select -s /Applications/Xcode.app"
    fi
done

if command -v node >/dev/null 2>&1; then
    NODE_VER="$(node --version 2>/dev/null | sed 's/^v//' || echo 0.0.0)"
    NODE_MAJOR="${NODE_VER%%.*}"
    if [[ "$NODE_MAJOR" =~ ^[0-9]+$ ]] && (( NODE_MAJOR >= 22 )); then
        pass "Node.js: v$NODE_VER (>= 22 required)"
    else
        fail "Node.js: v$NODE_VER (Node 22+ required)" \
            "Install Node 22+: brew install node@22"
    fi
else
    fail "node not found in PATH (required for sync-version.mjs & check-parity.mjs)" \
        "Install Node 22+: brew install node"
fi

if command -v gh >/dev/null 2>&1; then
    if [[ "$CI_MODE" == "1" ]]; then
        if [[ -n "${GH_TOKEN:-}${GITHUB_TOKEN:-}" ]]; then
            pass "GitHub CLI (gh) installed and token present in CI env"
        else
            warn "GitHub CLI (gh) installed, but GH_TOKEN/GITHUB_TOKEN not set in environment" \
                "Ensure workflow step sets GH_TOKEN: \${{ secrets.GITHUB_TOKEN }}"
        fi
    elif gh auth status >/dev/null 2>&1; then
        pass "GitHub CLI (gh) installed and authenticated"
    else
        warn "GitHub CLI (gh) installed but not authenticated" \
            "Authenticate before publishing releases: gh auth login"
    fi
else
    warn "GitHub CLI (gh) not found in PATH (needed only to publish GitHub Releases)" \
        "Install with: brew install gh && gh auth login"
fi

echo
# 2. Developer ID Application Certificate
echo "--- 2. Developer ID Application Identity ---"
if [[ -n "$KEYCHAIN_PATH" && ! -f "$KEYCHAIN_PATH" ]]; then
    fail "WOOZY_KEYCHAIN_PATH does not exist: $KEYCHAIN_PATH" \
        "Check WOOZY_KEYCHAIN_PATH or unset it to use the default login Keychain."
fi

if [[ -n "$KEYCHAIN_PATH" && -f "$KEYCHAIN_PATH" ]]; then
    RAW_IDS="$(security find-identity -v -p codesigning "$KEYCHAIN_PATH" 2>/dev/null || true)"
else
    RAW_IDS="$(security find-identity -v -p codesigning 2>/dev/null || true)"
fi

DEV_IDENTITIES="$(awk '
    match($0, /[0-9A-Fa-f]{40}/) {
        sha = toupper(substr($0, RSTART, RLENGTH))
        if (match($0, /"Developer ID Application: [^"]+"/)) {
            label = substr($0, RSTART + 1, RLENGTH - 2)
            if (!seen[sha]++) {
                print sha "\t" label
            }
        }
    }
' <<<"$RAW_IDS")"

SELECTED_TEAM_HINT="${TEAM_ID:-<YOUR-TEAM-ID>}"
DEV_ID_COUNT="$(awk 'NF { c++ } END { print c+0 }' <<<"$DEV_IDENTITIES")"

if [[ -n "${WOOZY_CODESIGN_IDENTITY:-}" ]]; then
    REQ_ID="$WOOZY_CODESIGN_IDENTITY"
    if [[ "$REQ_ID" == *"Apple Development:"* ]]; then
        fail "WOOZY_CODESIGN_IDENTITY is an Apple Development cert ('$REQ_ID'), not Developer ID Application" \
            "Unset WOOZY_CODESIGN_IDENTITY or set it to a 40-char SHA-1 Developer ID Application hash."
    else
        REQ_UPPER="$(tr '[:lower:]' '[:upper:]' <<<"$REQ_ID")"
        MATCHES="$(awk -F'\t' -v req="$REQ_ID" -v requ="$REQ_UPPER" '$1 == requ || $2 == req { print $0 }' <<<"$DEV_IDENTITIES")"
        M_COUNT="$(awk 'NF { c++ } END { print c+0 }' <<<"$MATCHES")"
        if [[ "$M_COUNT" -eq 1 ]]; then
            M_SHA="$(cut -f1 <<<"$MATCHES")"
            M_LABEL="$(cut -f2 <<<"$MATCHES")"
            CERT_TID="$(sed -n 's/.*(\([A-Z0-9]\{10\}\))$/\1/p' <<<"$M_LABEL" || true)"
            [[ -n "$CERT_TID" ]] && SELECTED_TEAM_HINT="$CERT_TID"
            pass "WOOZY_CODESIGN_IDENTITY validated: $M_LABEL ($M_SHA)"
        elif [[ "$M_COUNT" -gt 1 ]]; then
            warn "WOOZY_CODESIGN_IDENTITY matched $M_COUNT Developer ID Application certs (ambiguous)" \
                "Set WOOZY_CODESIGN_IDENTITY to the exact 40-char SHA-1 hash from: security find-identity -v -p codesigning"
        else
            if [[ "$ALLOW_ADHOC" == "1" ]]; then
                warn "WOOZY_CODESIGN_IDENTITY ('$REQ_ID') not found among valid Developer ID Application certs (--allow-adhoc)" \
                    "Verify with: security find-identity -v -p codesigning | grep \"Developer ID Application\""
            else
                fail "WOOZY_CODESIGN_IDENTITY ('$REQ_ID') does not match any valid Developer ID Application cert" \
                    "Verify with: security find-identity -v -p codesigning | grep \"Developer ID Application\""
            fi
        fi
    fi
else
    FILTERED_IDS="$DEV_IDENTITIES"
    if [[ -n "$TEAM_ID" ]]; then
        FILTERED_IDS="$(awk -F'\t' -v tid="($TEAM_ID)" 'index($2, tid) > 0 { print $0 }' <<<"$DEV_IDENTITIES")"
    fi
    F_COUNT="$(awk 'NF { c++ } END { print c+0 }' <<<"$FILTERED_IDS")"
    if [[ "$F_COUNT" -eq 0 ]]; then
        if [[ "$ALLOW_ADHOC" == "1" ]]; then
            warn "0 valid 'Developer ID Application' certificates found (--allow-adhoc enabled; local dev only)" \
                "Xcode -> Settings -> Accounts -> Manage Certificates -> '+' -> Developer ID Application" \
                "Verify: security find-identity -v -p codesigning | grep \"Developer ID Application\""
        else
            fail "0 valid 'Developer ID Application' certificates found${TEAM_ID:+ for team $TEAM_ID}" \
                "Xcode -> Settings -> Accounts -> Manage Certificates -> '+' -> Developer ID Application" \
                "Verify: security find-identity -v -p codesigning | grep \"Developer ID Application\""
        fi
    elif [[ "$F_COUNT" -gt 1 ]]; then
        warn "$F_COUNT 'Developer ID Application' certificates found without WOOZY_CODESIGN_IDENTITY/WOOZY_TEAM_ID (ambiguity risk)" \
            "Pin explicitly: export WOOZY_CODESIGN_IDENTITY=\"<40-char-SHA1>\"  (or export WOOZY_TEAM_ID=\"<TEAM_ID>\")"
    else
        F_SHA="$(cut -f1 <<<"$FILTERED_IDS")"
        F_LABEL="$(cut -f2 <<<"$FILTERED_IDS")"
        CERT_TID="$(sed -n 's/.*(\([A-Z0-9]\{10\}\))$/\1/p' <<<"$F_LABEL" || true)"
        [[ -n "$CERT_TID" ]] && SELECTED_TEAM_HINT="$CERT_TID"
        pass "Developer ID Application identity: $F_LABEL ($F_SHA)"
    fi
fi

# Check Apple Developer ID G2 intermediate CA presence.
G2_FOUND="$(security find-certificate -c "Developer ID Certification Authority" -a -Z 2>/dev/null | grep -i "G2" || true)"
if [[ -z "$G2_FOUND" ]]; then
    G2_FOUND="$(security find-certificate -c "Developer ID Certification Authority" -a -p 2>/dev/null | openssl x509 -noout -subject 2>/dev/null | grep -i "G2" || true)"
fi
if [[ -n "$G2_FOUND" ]]; then
    pass "Apple Developer ID Certification Authority (G2) intermediate present"
else
    # Check across all system/login keychains for G2 subject explicitly.
    HAS_G2="$(python3 -c '
import subprocess, sys
out = subprocess.run(["security", "find-certificate", "-c", "Developer ID Certification Authority", "-a", "-p"], capture_output=True, text=True).stdout
certs = [c for c in out.split("-----BEGIN CERTIFICATE-----") if "-----END CERTIFICATE-----" in c]
for c in certs:
    pem = "-----BEGIN CERTIFICATE-----" + c
    p = subprocess.run(["openssl", "x509", "-noout", "-subject"], input=pem, capture_output=True, text=True)
    if "G2" in p.stdout:
        print("yes")
        sys.exit(0)
' 2>/dev/null || true)"
    if [[ "$HAS_G2" == "yes" ]]; then
        pass "Apple Developer ID Certification Authority (G2) intermediate present"
    else
        warn "Apple Developer ID G2 intermediate certificate not detected in Keychain" \
            "Download DeveloperIDG2CA.cer from https://www.apple.com/certificateauthority/ and add it to login/System Keychain."
    fi
fi

echo
# 3. Apple Notary Service Profile
echo "--- 3. Apple Notary Service Profile ($PROFILE) ---"
NOTARY_KC_ARGS=()
if [[ -n "$KEYCHAIN_PATH" ]]; then
    NOTARY_KC_ARGS=(--keychain "$KEYCHAIN_PATH")
fi
if xcrun notarytool history --keychain-profile "$PROFILE" ${NOTARY_KC_ARGS[@]+"${NOTARY_KC_ARGS[@]}"} >/dev/null 2>&1; then
    pass "notarytool keychain profile '$PROFILE' authenticated cleanly"
else
    HINT_API="App Store Connect API key (recommended): xcrun notarytool store-credentials \"$PROFILE\" --key /path/to/AuthKey_<KEY_ID>.p8 --key-id <KEY_ID> --issuer <ISSUER_UUID>"
    HINT_ID="Apple ID fallback: xcrun notarytool store-credentials \"$PROFILE\" --apple-id \"<your-apple-id>\" --team-id \"$SELECTED_TEAM_HINT\" --password \"<app-specific-password>\""
    if [[ "$ALLOW_ADHOC" == "1" ]]; then
        warn "notarytool keychain profile '$PROFILE' not configured (--allow-adhoc)" "$HINT_API" "$HINT_ID"
    else
        fail "notarytool keychain profile '$PROFILE' not configured or invalid" "$HINT_API" "$HINT_ID"
    fi
fi

echo
# 4. Sparkle EdDSA Update Key
echo "--- 4. Sparkle EdDSA Update Key ---"
EXPECTED_PUBKEY="$(sed -n 's/^PUBLIC_KEY="\([^"]*\)"/\1/p' "$ROOT/Scripts/package-app.sh" | head -n1 || true)"
SIGN_UPDATE="$SCRATCH_DIR/artifacts/sparkle/Sparkle/bin/sign_update"
GENERATE_KEYS="$SCRATCH_DIR/artifacts/sparkle/Sparkle/bin/generate_keys"

if [[ -z "$EXPECTED_PUBKEY" ]]; then
    fail "Could not extract PUBLIC_KEY from Scripts/package-app.sh" \
        "Ensure PUBLIC_KEY=\"...\" is defined in Scripts/package-app.sh."
else
    pass "Extracted SUPublicEDKey from Scripts/package-app.sh (${EXPECTED_PUBKEY:0:12}…)"
fi

if [[ -x "$SIGN_UPDATE" && -x "$GENERATE_KEYS" ]]; then
    pass "Sparkle CLI binaries present in $SCRATCH_DIR/artifacts/sparkle/Sparkle/bin/"
    if [[ "$CI_MODE" == "1" ]]; then
        if [[ -n "${SPARKLE_ED_PRIVATE_KEY:-}" ]]; then
            ACTUAL_PUBKEY="$(SPARKLE_ED_PRIVATE_KEY="$SPARKLE_ED_PRIVATE_KEY" swift - <<'SWIFT' 2>/dev/null || true
import CryptoKit
import Foundation
guard let text = ProcessInfo.processInfo.environment["SPARKLE_ED_PRIVATE_KEY"]?
        .trimmingCharacters(in: .whitespacesAndNewlines),
      !text.isEmpty,
      let raw = Data(base64Encoded: text) else { exit(1) }
if raw.count == 96 {
    print(Data(raw.suffix(32)).base64EncodedString())
    exit(0)
}
let seed = raw.count == 64 ? Data(raw.prefix(32)) : raw
guard seed.count == 32, let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed) else { exit(1) }
print(key.publicKey.rawRepresentation.base64EncodedString())
SWIFT
)"
            if [[ -n "$ACTUAL_PUBKEY" && "$ACTUAL_PUBKEY" == "$EXPECTED_PUBKEY" ]]; then
                pass "SPARKLE_ED_PRIVATE_KEY matches SUPublicEDKey in Scripts/package-app.sh"
            else
                fail "SPARKLE_ED_PRIVATE_KEY does NOT match SUPublicEDKey in Scripts/package-app.sh" \
                    "Derived public key: ${ACTUAL_PUBKEY:-invalid} ; Expected: $EXPECTED_PUBKEY" \
                    "Re-export the matching key via: generate_keys --account woozy-mail -x <tmp> and update secret SPARKLE_ED_PRIVATE_KEY."
            fi
        else
            warn "SPARKLE_ED_PRIVATE_KEY is unset in --ci mode (appcast.xml will be skipped)" \
                "Set secret SPARKLE_ED_PRIVATE_KEY in GitHub Actions to enable Sparkle auto-update feed generation."
        fi
    else
        # Sparkle 2.10 writes its missing-key diagnostic to stdout and exits 1 on a clean runner.
        KEY_QUERY_RC=0
        KEYCHAIN_PUBKEY="$("$GENERATE_KEYS" --account woozy-mail -p 2>/dev/null)" || KEY_QUERY_RC=$?
        if [[ "$KEY_QUERY_RC" == "1" && "$KEYCHAIN_PUBKEY" == "ERROR: No existing signing key found!" ]] ||
           [[ "$KEY_QUERY_RC" == "0" && -z "$KEYCHAIN_PUBKEY" ]]; then
            if [[ "$ALLOW_ADHOC" == "1" ]]; then
                warn "No Sparkle EdDSA key found in login Keychain under account 'woozy-mail' (--allow-adhoc)" \
                    "Import your backup key: $GENERATE_KEYS --account woozy-mail -f <private-key-file>"
            else
                fail "No Sparkle EdDSA key found in login Keychain under account 'woozy-mail'" \
                    "Import your backup key: $GENERATE_KEYS --account woozy-mail -f <private-key-file>"
            fi
        elif [[ "$KEY_QUERY_RC" != "0" ]]; then
            fail "Could not read the Sparkle public key from the login Keychain (exit $KEY_QUERY_RC)" \
                "Check Keychain access for the woozy-mail signing account."
        elif [[ "$KEYCHAIN_PUBKEY" == "$EXPECTED_PUBKEY" ]]; then
            pass "Keychain Sparkle EdDSA key ('woozy-mail') matches SUPublicEDKey"
        else
            fail "Sparkle EdDSA key MISMATCH (Keychain != Scripts/package-app.sh SUPublicEDKey)" \
                "Expected: $EXPECTED_PUBKEY ; Found in Keychain: $KEYCHAIN_PUBKEY" \
                "Restore the matching key under account 'woozy-mail' before releasing."
        fi
    fi
else
    if [[ "$ALLOW_ADHOC" == "1" ]]; then
        warn "Sparkle CLI binaries not yet resolved at $SCRATCH_DIR/artifacts/sparkle/Sparkle/bin/" \
            "Run: swift package resolve"
    else
        fail "Sparkle CLI binaries missing at $SCRATCH_DIR/artifacts/sparkle/Sparkle/bin/" \
            "Run: swift package resolve"
    fi
fi

echo
# 5. Google OAuth Desktop Client (4 tiers, redacted prefix only)
echo "--- 5. Google OAuth Desktop Client ---"
if git -C "$ROOT" ls-files --error-unmatch "Scripts/google-oauth.local.json" >/dev/null 2>&1; then
    fail "Scripts/google-oauth.local.json is tracked in git!" \
        "Remove it from git index immediately: git rm --cached Scripts/google-oauth.local.json"
else
    pass "Scripts/google-oauth.local.json is not git-tracked"
fi

OAUTH_SOURCE=""
OAUTH_CLIENT_ID=""
if [[ -n "${WOOZY_GOOGLE_CLIENT_ID:-}" ]]; then
    OAUTH_SOURCE="env WOOZY_GOOGLE_CLIENT_ID"
    OAUTH_CLIENT_ID="$WOOZY_GOOGLE_CLIENT_ID"
else
    for tier in \
        "WOOZY_GOOGLE_OAUTH_FILE:${WOOZY_GOOGLE_OAUTH_FILE:-}" \
        "Scripts/google-oauth.local.json:$ROOT/Scripts/google-oauth.local.json" \
        "gogcli credentials:$HOME/Library/Application Support/gogcli/credentials.json"; do
        LABEL="${tier%%:*}"
        CAND="${tier#*:}"
        if [[ -n "$CAND" && -f "$CAND" ]]; then
            CID="$(python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
b = d.get("installed") or d.get("web") or d
print((b.get("client_id") or "").strip())
' "$CAND" 2>/dev/null || true)"
            if [[ -n "$CID" ]]; then
                OAUTH_SOURCE="$LABEL"
                OAUTH_CLIENT_ID="$CID"
                break
            fi
        fi
    done
fi

if [[ -n "$OAUTH_CLIENT_ID" ]]; then
    pass "Google OAuth Desktop client detected via $OAUTH_SOURCE (prefix: ${OAUTH_CLIENT_ID:0:12}…)"
else
    warn "No Google OAuth Desktop client configured (fresh Macs will prompt to import client JSON)" \
        "Set WOOZY_GOOGLE_CLIENT_ID/WOOZY_GOOGLE_CLIENT_SECRET or place gitignored Scripts/google-oauth.local.json"
fi

echo
# 6. Entitlements & Bundle Assets
echo "--- 6. Entitlements & Bundle Assets ---"
for ent in "$ROOT/Scripts/entitlements/WoozyMail.entitlements" "$ROOT/Scripts/entitlements/WoozyTodo.entitlements"; do
    BASE_ENT="$(basename "$ent")"
    if [[ ! -f "$ent" ]]; then
        fail "Missing entitlements file: $ent" "Restore $BASE_ENT from git."
        continue
    fi
    if plutil -lint "$ent" >/dev/null 2>&1; then
        pass "Valid plist: Scripts/entitlements/$BASE_ENT"
    else
        fail "Invalid plist syntax: Scripts/entitlements/$BASE_ENT" "Run: plutil -lint \"$ent\""
    fi
    if grep -q "com.apple.security.get-task-allow" "$ent"; then
        fail "Forbidden key com.apple.security.get-task-allow in $BASE_ENT" \
            "Remove com.apple.security.get-task-allow before Developer ID notarization."
    else
        pass "No com.apple.security.get-task-allow in $BASE_ENT"
    fi
    if grep -Eq "com\.apple\.security\.(app-sandbox|network\.client|network\.server)" "$ent"; then
        fail "Misplaced App Sandbox entitlement key in non-sandboxed $BASE_ENT" \
            "Remove app-sandbox / network.client / network.server keys from $BASE_ENT."
    else
        pass "No misplaced App Sandbox keys in $BASE_ENT"
    fi
done

if [[ -f "$ROOT/Assets/AppIcon.icns" ]]; then
    pass "Bundle icon present: Assets/AppIcon.icns"
else
    fail "Missing Assets/AppIcon.icns" "Regenerate via Scripts/make-icon.swift."
fi

echo
# 7. Cross-Platform Parity & Version Lockstep
echo "--- 7. Cross-Platform Parity & Version Lockstep ---"
if (cd "$ROOT" && node Scripts/sync-version.mjs --check >/dev/null 2>&1); then
    pass "Version lockstep clean (Scripts/version.sh == windows/package*.json)"
else
    fail "Version lockstep drift detected" \
        "Run: node Scripts/sync-version.mjs"
fi

if (cd "$ROOT" && node Scripts/check-parity.mjs >/dev/null 2>&1); then
    pass "Mac-to-Windows parity engine passed (Scripts/check-parity.mjs)"
else
    fail "Mac-to-Windows parity check failed" \
        "Run: node Scripts/check-parity.mjs"
fi

if [[ -n "$(git -C "$ROOT" status --porcelain 2>/dev/null || true)" ]]; then
    warn "Git working tree has uncommitted changes" \
        "Review with: git status --short"
else
    pass "Git working tree is clean"
fi

# 8. Optional Built Dist Artifact Verification
if [[ "$VERIFY_DIST" == "1" ]]; then
    echo
    echo "--- 8. Dist Artifact Verification ($DIST) ---"
    DIST_APP="$DIST/Woozy Mail.app"
    DIST_HELPER="$DIST_APP/Contents/Helpers/Woozy Todo.app"
    DIST_DMG="$DIST/Woozy-Mail-$VERSION.dmg"

    verify_bundle_trust() {
        local path="$1"
        local label="$2"
        if [[ ! -d "$path" ]]; then
            fail "Missing built bundle: $path" "Build first with Scripts/make-dmg.sh or Scripts/release.sh."
            return
        fi
        if codesign --verify --deep --strict "$path" >/dev/null 2>&1; then
            pass "codesign --verify --deep --strict: $label"
        else
            fail "codesign --verify --deep --strict failed: $label" "Inspect with: codesign --verify --deep --strict --verbose=2 \"$path\""
        fi
        local info
        info="$(codesign -dvv "$path" 2>&1 || true)"
        if grep -q "^Authority=Developer ID Application:" <<<"$info" \
            && grep -Eq "flags=.*runtime" <<<"$info" \
            && grep -q "^Timestamp=" <<<"$info"; then
            pass "Developer ID + Hardened Runtime + Timestamp verified: $label"
        else
            if [[ "$ALLOW_ADHOC" == "1" ]]; then
                warn "$label is NOT Developer-ID signed + Hardened Runtime + timestamped (--allow-adhoc)" \
                    "Rebuild with Developer ID cert for Gatekeeper acceptance."
            else
                fail "$label is NOT Developer-ID signed + Hardened Runtime + timestamped" \
                    "Inspect with: codesign -dvv \"$path\""
            fi
        fi
        if [[ "$path" == "$DIST_APP" ]]; then
            if xcrun stapler validate "$path" >/dev/null 2>&1; then
                pass "xcrun stapler validate: $label"
            elif [[ "$ALLOW_ADHOC" == "1" ]]; then
                warn "No notarization staple on $label (--allow-adhoc)"
            else
                fail "xcrun stapler validate failed: $label" "Notarize and staple with: Scripts/notarize.sh \"$path\""
            fi
        fi
        if spctl -a -vvv -t exec "$path" >/dev/null 2>&1; then
            pass "spctl --assess (execute): $label"
        elif [[ "$ALLOW_ADHOC" == "1" ]]; then
            warn "spctl --assess rejected $label (--allow-adhoc)"
        else
            fail "spctl --assess rejected $label" "Inspect with: spctl -a -vvv -t exec \"$path\""
        fi
    }

    verify_bundle_trust "$DIST_APP" "Woozy Mail.app"
    verify_bundle_trust "$DIST_HELPER" "Contents/Helpers/Woozy Todo.app"

    if [[ ! -f "$DIST_DMG" ]]; then
        fail "Missing built DMG: $DIST_DMG" "Build first with Scripts/make-dmg.sh."
    else
        if hdiutil verify "$DIST_DMG" >/dev/null 2>&1; then
            pass "hdiutil verify: $(basename "$DIST_DMG")"
        else
            fail "hdiutil verify failed: $DIST_DMG"
        fi
        DMG_INFO="$(codesign -dvv "$DIST_DMG" 2>&1 || true)"
        if codesign --verify --verbose=2 "$DIST_DMG" >/dev/null 2>&1 \
            && grep -q "^Authority=Developer ID Application:" <<<"$DMG_INFO" \
            && grep -q "^Timestamp=" <<<"$DMG_INFO"; then
            pass "Developer ID + Timestamp verified: $(basename "$DIST_DMG")"
        elif [[ "$ALLOW_ADHOC" == "1" ]]; then
            warn "$(basename "$DIST_DMG") is not Developer-ID signed (--allow-adhoc)"
        else
            fail "$(basename "$DIST_DMG") is not Developer-ID signed + timestamped" \
                "Inspect with: codesign -dvv \"$DIST_DMG\""
        fi
        if xcrun stapler validate "$DIST_DMG" >/dev/null 2>&1; then
            pass "xcrun stapler validate: $(basename "$DIST_DMG")"
        elif [[ "$ALLOW_ADHOC" == "1" ]]; then
            warn "No notarization staple on $(basename "$DIST_DMG") (--allow-adhoc)"
        else
            fail "xcrun stapler validate failed: $(basename "$DIST_DMG")" \
                "Notarize and staple with: Scripts/notarize.sh \"$DIST_DMG\""
        fi
        if spctl -a -vvv -t open --context context:primary-signature "$DIST_DMG" >/dev/null 2>&1; then
            pass "spctl --assess (open): $(basename "$DIST_DMG")"
        elif [[ "$ALLOW_ADHOC" == "1" ]]; then
            warn "spctl --assess rejected $(basename "$DIST_DMG") (--allow-adhoc)"
        else
            fail "spctl --assess rejected $(basename "$DIST_DMG")" \
                "Inspect with: spctl -a -vvv -t open --context context:primary-signature \"$DIST_DMG\""
        fi
    fi
fi

echo
echo "Summary: $PASS_COUNT passed, $WARN_COUNT warnings, $FAIL_COUNT failed"
if (( FAIL_COUNT > 0 )); then
    exit 1
fi
exit 0
