#!/bin/bash
# Packages Woozy Mail with Developer ID by default, or explicitly continues a previous Sparkle-only release.
# Usage:
#   Scripts/release.sh [--allow-adhoc [--keep-version]] VERSION BUILD
#   Scripts/release.sh --sparkle-only "/path/to/previous/Woozy Mail.app" VERSION BUILD
#   Scripts/release.sh --ci | --from-version-file
# Environment overrides:
#   WOOZY_MAIL_SCRATCH, WOOZY_MAIL_DIST, WOOZY_CODESIGN_IDENTITY, WOOZY_TEAM_ID,
#   WOOZY_KEYCHAIN_PATH, WOOZY_NOTARY_PROFILE, WOOZY_DMG_HEADLESS, SPARKLE_ED_PRIVATE_KEY
set -euo pipefail

ALLOW_ADHOC="${WOOZY_ALLOW_ADHOC_RELEASE:-0}"
CI_MODE="0"
KEEP_VERSION="0"
PREVIOUS_APP=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --allow-adhoc)
            ALLOW_ADHOC="1"
            shift
            ;;
        --sparkle-only)
            if [[ -n "$PREVIOUS_APP" || -z "${2:-}" || "$2" == -* ]]; then
                echo "error: --sparkle-only requires the previous release's Woozy Mail.app." >&2
                exit 2
            fi
            PREVIOUS_APP="$2"
            shift 2
            ;;
        --keep-version)
            KEEP_VERSION="1"
            shift
            ;;
        --ci|--from-version-file)
            CI_MODE="1"
            shift
            ;;
        -h|--help)
            echo "usage: Scripts/release.sh [--allow-adhoc [--keep-version]] VERSION BUILD"
            echo "       Scripts/release.sh --sparkle-only PREVIOUS_APP VERSION BUILD (manual, no Apple notarization)"
            echo "       Scripts/release.sh --ci | --from-version-file"
            exit 0
            ;;
        --)
            shift
            break
            ;;
        -*)
            echo "error: unknown option: $1" >&2
            exit 2
            ;;
        *)
            break
            ;;
    esac
done

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
VERSION_FILE="$ROOT/Scripts/version.sh"
SYNC_VERSION_SCRIPT="$ROOT/Scripts/sync-version.mjs"
CHECK_PARITY_SCRIPT="$ROOT/Scripts/check-parity.mjs"
WIN_PKG_JSON="$ROOT/windows/package.json"
WIN_PKG_LOCK="$ROOT/windows/package-lock.json"

if [[ -n "$PREVIOUS_APP" ]]; then
    if [[ "$CI_MODE" == "1" || -n "${CI:-}" || "$ALLOW_ADHOC" == "1" || "$KEEP_VERSION" == "1" ||
          "${WOOZY_REQUIRE_DEVELOPER_ID:-0}" == "1" || "${WOOZY_NOTARIZE:-0}" == "1" ||
          -n "${WOOZY_CODESIGN_IDENTITY:-}" || -n "${SPARKLE_ED_PRIVATE_KEY:-}" ]]; then
        echo "error: --sparkle-only is a manual Keychain release. It cannot override CI, Apple signing or local test options." >&2
        exit 2
    fi
fi

if [[ "$CI_MODE" == "1" ]]; then
    if [[ "$ALLOW_ADHOC" == "1" ]]; then
        echo "error: --ci / --from-version-file cannot be combined with --allow-adhoc." >&2
        exit 2
    fi
    if [[ $# -ne 0 ]]; then
        echo "usage: Scripts/release.sh --ci (reads VERSION and BUILD from Scripts/version.sh)" >&2
        exit 2
    fi
    source "$VERSION_FILE"
    if [[ ! "${VERSION:-}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! "${BUILD:-}" =~ ^[0-9]+$ ]]; then
        echo "error: invalid VERSION ('$VERSION') or BUILD ('$BUILD') in Scripts/version.sh" >&2
        exit 2
    fi
else
    if [[ $# -ne 2 || ! "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! "$2" =~ ^[0-9]+$ ]]; then
        echo "usage: Scripts/release.sh [--allow-adhoc [--keep-version]] VERSION BUILD   (e.g. Scripts/release.sh 0.14.4 31)" >&2
        exit 2
    fi
    VERSION="$1"
    BUILD="$2"
fi

DIST="${WOOZY_MAIL_DIST:-$ROOT/dist}"
SCRATCH_DIR="${WOOZY_MAIL_SCRATCH:-$ROOT/.build}"
[[ "$SCRATCH_DIR" = /* ]] || SCRATCH_DIR="$ROOT/$SCRATCH_DIR"
APP="$DIST/Woozy Mail.app"
ZIP="$DIST/Woozy-Mail-$VERSION.zip"
DMG="$DIST/Woozy-Mail-$VERSION.dmg"
APPCAST="$DIST/appcast.xml"
SHA_FILE="$DIST/Woozy-Mail-$VERSION-macos.sha256"
TAG="v$VERSION"
URL="https://github.com/SikeGottem/woozy-mail/releases/download/$TAG/Woozy-Mail-$VERSION.zip"
ACCOUNT="woozy-mail"
NOTARY_PROFILE="${WOOZY_NOTARY_PROFILE:-woozy-notary}"
KEYCHAIN_PATH="${WOOZY_KEYCHAIN_PATH:-}"
TEAM_ID="${WOOZY_TEAM_ID:-}"

# Preflight 1: strict BUILD monotonicity (interactive mode only).
if [[ "$CI_MODE" != "1" ]]; then
    PREV_BUILD="$(grep -E '^BUILD=' "$VERSION_FILE" | head -n1 | cut -d= -f2 || echo 0)"
    if [[ "$PREV_BUILD" =~ ^[0-9]+$ ]] && (( BUILD <= PREV_BUILD )); then
        echo "error: BUILD ($BUILD) must be strictly higher than previous BUILD ($PREV_BUILD) in Scripts/version.sh" >&2
        exit 2
    fi
fi

# Preflight 2: Node.js, lockstep, and cross-platform parity BEFORE mutating any files or building.
if ! command -v node >/dev/null 2>&1; then
    echo "error: node is required in PATH for Scripts/sync-version.mjs and Scripts/check-parity.mjs." >&2
    exit 1
fi
if [[ ! -f "$SYNC_VERSION_SCRIPT" ]]; then
    echo "error: missing $SYNC_VERSION_SCRIPT" >&2
    exit 1
fi
if [[ "$CI_MODE" == "1" ]]; then
    (cd "$ROOT" && node "$SYNC_VERSION_SCRIPT" --check)
fi
if [[ -f "$CHECK_PARITY_SCRIPT" ]]; then
    (cd "$ROOT" && node "$CHECK_PARITY_SCRIPT")
fi

# Preflight 3: Developer ID Application cert + notarytool profile (fail closed in <1s).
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

SIGN_HASH=""
SIGN_LABEL=""
NOTARIZE_FLAG="0"
if [[ "$ALLOW_ADHOC" != "1" && -z "$PREVIOUS_APP" ]]; then
    DEV_IDENTITIES="$(list_dev_id_identities)"
    if [[ -n "${WOOZY_CODESIGN_IDENTITY:-}" ]]; then
        REQ_ID="$WOOZY_CODESIGN_IDENTITY"
        if [[ "$REQ_ID" == "-" || "$REQ_ID" == *"Apple Development:"* ]]; then
            echo "error: WOOZY_CODESIGN_IDENTITY ('$REQ_ID') is not a valid Developer ID Application certificate." >&2
            exit 1
        fi
        REQ_UPPER="$(tr '[:lower:]' '[:upper:]' <<<"$REQ_ID")"
        MATCHES="$(awk -F'\t' -v req="$REQ_ID" -v requ="$REQ_UPPER" '$1 == requ || $2 == req { print $0 }' <<<"$DEV_IDENTITIES")"
        MATCH_COUNT="$(awk 'NF { c++ } END { print c+0 }' <<<"$MATCHES")"
        if [[ "$MATCH_COUNT" -eq 0 ]]; then
            echo "error: WOOZY_CODESIGN_IDENTITY ('$REQ_ID') does not match any valid 'Developer ID Application' certificate in Keychain." >&2
            exit 1
        elif [[ "$MATCH_COUNT" -gt 1 && -n "$TEAM_ID" ]]; then
            MATCHES="$(awk -F'\t' -v tid="($TEAM_ID)" 'index($2, tid) > 0 { print $0 }' <<<"$MATCHES")"
            MATCH_COUNT="$(awk 'NF { c++ } END { print c+0 }' <<<"$MATCHES")"
        fi
        if [[ "$MATCH_COUNT" -ne 1 ]]; then
            echo "error: ambiguous WOOZY_CODESIGN_IDENTITY ('$REQ_ID'); pass the 40-char SHA-1 hash." >&2
            exit 1
        fi
        SIGN_HASH="$(cut -f1 <<<"$MATCHES")"
        SIGN_LABEL="$(cut -f2 <<<"$MATCHES")"
    else
        FILTERED="$DEV_IDENTITIES"
        if [[ -n "$TEAM_ID" ]]; then
            FILTERED="$(awk -F'\t' -v tid="($TEAM_ID)" 'index($2, tid) > 0 { print $0 }' <<<"$DEV_IDENTITIES")"
        fi
        MATCH_COUNT="$(awk 'NF { c++ } END { print c+0 }' <<<"$FILTERED")"
        if [[ "$MATCH_COUNT" -eq 0 ]]; then
            echo "error: no valid 'Developer ID Application' certificate found${TEAM_ID:+ for team $TEAM_ID}." >&2
            echo "Without Developer ID signing + Apple notarization, macOS Gatekeeper blocks Woozy Mail on any new Mac." >&2
            echo "Run Scripts/doctor-release.sh or see RELEASING.md, or pass --allow-adhoc for a local-only test build." >&2
            exit 1
        elif [[ "$MATCH_COUNT" -gt 1 ]]; then
            echo "error: multiple 'Developer ID Application' certificates found; set WOOZY_CODESIGN_IDENTITY=<40-char-SHA1> or WOOZY_TEAM_ID:" >&2
            awk -F'\t' '{ print "  " $1 "  " $2 }' <<<"$FILTERED" >&2
            exit 1
        fi
        SIGN_HASH="$(cut -f1 <<<"$FILTERED")"
        SIGN_LABEL="$(cut -f2 <<<"$FILTERED")"
    fi

    # Extract team ID from selected certificate for accurate remediation hints.
    CERT_TEAM_ID="$(sed -n 's/.*(\([A-Z0-9]\{10\}\))$/\1/p' <<<"$SIGN_LABEL" || true)"
    HINT_TEAM_ID="${TEAM_ID:-${CERT_TEAM_ID:-<YOUR-TEAM-ID>}}"

    NOTARY_KEYCHAIN_ARGS=()
    if [[ -n "$KEYCHAIN_PATH" ]]; then
        NOTARY_KEYCHAIN_ARGS=(--keychain "$KEYCHAIN_PATH")
    fi
    if ! xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" ${NOTARY_KEYCHAIN_ARGS[@]+"${NOTARY_KEYCHAIN_ARGS[@]}"} >/dev/null 2>&1; then
        echo "error: Developer ID cert found ($SIGN_LABEL), but notarytool profile '$NOTARY_PROFILE' is not configured." >&2
        echo "Run once (App Store Connect API key — recommended):" >&2
        echo "  xcrun notarytool store-credentials \"$NOTARY_PROFILE\" --key /path/to/AuthKey_<KEY_ID>.p8 --key-id <KEY_ID> --issuer <ISSUER_UUID>" >&2
        echo "Or with Apple ID app-specific password:" >&2
        echo "  xcrun notarytool store-credentials \"$NOTARY_PROFILE\" --apple-id \"<your-apple-id>\" --team-id \"$HINT_TEAM_ID\" --password \"<app-specific-password>\"" >&2
        echo "Or pass --allow-adhoc for a local-only test build." >&2
        exit 1
    fi
    NOTARIZE_FLAG="1"
fi

# Preflight 4: Sparkle EdDSA signing tools and public key verification BEFORE compiling or notarizing.
EXPECTED_PUBKEY="$(sed -n 's/^PUBLIC_KEY="\([^"]*\)"/\1/p' "$ROOT/Scripts/package-app.sh" | head -n1 || true)"
SIGN_UPDATE="$SCRATCH_DIR/artifacts/sparkle/Sparkle/bin/sign_update"
GENERATE_KEYS="$SCRATCH_DIR/artifacts/sparkle/Sparkle/bin/generate_keys"
DO_SPARKLE_SIGN="1"

# Never downgrade a Developer ID release or change the update trust root in this mode.
if [[ -n "$PREVIOUS_APP" ]]; then
    OLD_PLIST="$PREVIOUS_APP/Contents/Info.plist"
    PREV_VERSION="$(sed -n 's/^VERSION=//p' "$VERSION_FILE")"
    if [[ "$PREVIOUS_APP" -ef "$APP" || ! -f "$OLD_PLIST" ]] || ! codesign --verify --deep --strict "$PREVIOUS_APP" ||
       ! codesign -dv "$PREVIOUS_APP" 2>&1 | grep -Fx 'Signature=adhoc' >/dev/null ||
       [[ "$(plutil -extract CFBundleIdentifier raw "$OLD_PLIST")" != "com.woozy.mail" ||
          "$(plutil -extract CFBundleShortVersionString raw "$OLD_PLIST")" != "$PREV_VERSION" ||
          "$(plutil -extract CFBundleVersion raw "$OLD_PLIST")" != "$PREV_BUILD" ||
          "$(plutil -extract SUPublicEDKey raw "$OLD_PLIST")" != "$EXPECTED_PUBKEY" ||
          "$(plutil -extract SUFeedURL raw "$OLD_PLIST")" != "https://github.com/SikeGottem/woozy-mail/releases/latest/download/appcast.xml" ]]; then
        echo "error: expected the previous ad-hoc Woozy Mail $PREV_VERSION (build $PREV_BUILD) with the same Sparkle key and feed." >&2
        exit 1
    fi
    echo "Continuing the Sparkle-only channel. This build will not have Apple notarization." >&2
fi

if [[ "$ALLOW_ADHOC" == "1" ]]; then
    DO_SPARKLE_SIGN="0"
elif [[ "$CI_MODE" == "1" && -z "${SPARKLE_ED_PRIVATE_KEY:-}" ]]; then
    echo "Warning: SPARKLE_ED_PRIVATE_KEY is unset in --ci mode; skipping Sparkle EdDSA signing and appcast.xml generation." >&2
    DO_SPARKLE_SIGN="0"
fi

derive_pubkey_from_env() {
    SPARKLE_ED_PRIVATE_KEY="${1:-}" swift - <<'SWIFT'
import CryptoKit
import Foundation

guard let text = ProcessInfo.processInfo.environment["SPARKLE_ED_PRIVATE_KEY"]?
        .trimmingCharacters(in: .whitespacesAndNewlines),
      !text.isEmpty,
      let raw = Data(base64Encoded: text) else {
    fputs("error: invalid or empty base64 Sparkle EdDSA private key\n", stderr)
    exit(1)
}
if raw.count == 96 {
    // Legacy Sparkle 96-byte exported format stores the 32-byte Ed25519 public key in the last 32 bytes.
    print(Data(raw.suffix(32)).base64EncodedString())
    exit(0)
}
let seed: Data
if raw.count == 32 {
    seed = raw
} else if raw.count == 64 {
    seed = Data(raw.prefix(32))
} else {
    fputs("error: unexpected Sparkle EdDSA private key length (\(raw.count) bytes)\n", stderr)
    exit(1)
}
do {
    let key = try Curve25519.Signing.PrivateKey(rawRepresentation: seed)
    print(key.publicKey.rawRepresentation.base64EncodedString())
} catch {
    fputs("error: failed to parse Ed25519 key: \(error)\n", stderr)
    exit(1)
}
SWIFT
}

if [[ "$DO_SPARKLE_SIGN" == "1" ]]; then
    if [[ ! -x "$SIGN_UPDATE" || ! -x "$GENERATE_KEYS" ]]; then
        echo "Sparkle CLI tools not yet resolved at $SCRATCH_DIR/artifacts/sparkle; running swift package resolve…"
        SCRATCH_ARGS=()
        if [[ -n "${WOOZY_MAIL_SCRATCH:-}" ]]; then SCRATCH_ARGS=(--scratch-path "$WOOZY_MAIL_SCRATCH"); fi
        (cd "$ROOT" && swift package resolve ${SCRATCH_ARGS[@]+"${SCRATCH_ARGS[@]}"})
    fi
    if [[ ! -x "$SIGN_UPDATE" ]]; then
        echo "error: $SIGN_UPDATE is missing even after swift package resolve." >&2
        exit 1
    fi
    if [[ -z "$EXPECTED_PUBKEY" ]]; then
        echo "error: could not read PUBLIC_KEY from Scripts/package-app.sh" >&2
        exit 1
    fi
    if [[ -n "${SPARKLE_ED_PRIVATE_KEY:-}" ]]; then
        ACTUAL_PUBKEY="$(derive_pubkey_from_env "$SPARKLE_ED_PRIVATE_KEY")"
        if [[ "$ACTUAL_PUBKEY" != "$EXPECTED_PUBKEY" ]]; then
            echo "error: SPARKLE_ED_PRIVATE_KEY public key ($ACTUAL_PUBKEY) does not match SUPublicEDKey in Scripts/package-app.sh ($EXPECTED_PUBKEY)." >&2
            exit 1
        fi
    else
        KEYCHAIN_KEY="$("$GENERATE_KEYS" --account "$ACCOUNT" -p 2>&1)" || {
            echo "error: no Sparkle update key in login Keychain under account '$ACCOUNT': $KEYCHAIN_KEY" >&2
            echo "Run Scripts/doctor-release.sh or see RELEASING.md." >&2
            exit 1
        }
        if [[ "$KEYCHAIN_KEY" != "$EXPECTED_PUBKEY" ]]; then
            echo "error: Keychain Sparkle update key ($KEYCHAIN_KEY) does not match SUPublicEDKey in Scripts/package-app.sh ($EXPECTED_PUBKEY)." >&2
            exit 1
        fi
    fi
fi

# Backup version files (interactive mode) and manage temp dirs cleanly on EXIT/INT/TERM.
BACKUP_DIR="$(mktemp -d)"
VERIFY_ZIP_DIR=""
HAS_WIN_PKG_JSON="0"
HAS_WIN_PKG_LOCK="0"
MUTATED_VERSION="0"
if [[ "$CI_MODE" != "1" ]]; then
    cp "$VERSION_FILE" "$BACKUP_DIR/version.sh"
    if [[ -f "$WIN_PKG_JSON" ]]; then
        cp "$WIN_PKG_JSON" "$BACKUP_DIR/package.json"
        HAS_WIN_PKG_JSON="1"
    fi
    if [[ -f "$WIN_PKG_LOCK" ]]; then
        cp "$WIN_PKG_LOCK" "$BACKUP_DIR/package-lock.json"
        HAS_WIN_PKG_LOCK="1"
    fi
fi

RELEASE_COMPLETE="0"
VERSION_RESTORED="0"
WINDOWS_VERSION_SYNCED="0"

restore_version() {
    if [[ "$MUTATED_VERSION" != "1" || "$VERSION_RESTORED" == "1" ]]; then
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

cleanup_all() {
    if [[ "$RELEASE_COMPLETE" != "1" ]]; then
        restore_version
    elif [[ "$ALLOW_ADHOC" == "1" && "$KEEP_VERSION" != "1" ]]; then
        # Prevent accidental ad-hoc version bumps from being committed and published.
        restore_version
    fi
    if [[ -n "$VERIFY_ZIP_DIR" && -d "$VERIFY_ZIP_DIR" ]]; then
        rm -rf "$VERIFY_ZIP_DIR"
    fi
    if [[ -n "$BACKUP_DIR" && -d "$BACKUP_DIR" ]]; then
        rm -rf "$BACKUP_DIR"
    fi
}

trap restore_version ERR
trap cleanup_all EXIT
trap 'restore_version; exit 130' INT
trap 'restore_version; exit 143' TERM

# 1. Update version files in lockstep (interactive mode only).
if [[ "$CI_MODE" != "1" ]]; then
    MUTATED_VERSION="1"
    cat > "$VERSION_FILE" <<EOF
# The app's version, kept in one place: package-app.sh reads it and release.sh rewrites it. WOOZY_MAIL_VERSION and WOOZY_MAIL_BUILD override it for one build.
VERSION=$VERSION
BUILD=$BUILD
EOF
    (cd "$ROOT" && node "$SYNC_VERSION_SCRIPT")
    (cd "$ROOT" && node "$SYNC_VERSION_SCRIPT" --check)
    WINDOWS_VERSION_SYNCED="1"
fi

# 2. Only local tests and the explicit Sparkle-only channel use ad-hoc code signatures.
if [[ "$ALLOW_ADHOC" == "1" || -n "$PREVIOUS_APP" ]]; then
    WOOZY_MAIL_VERSION="$VERSION" \
    WOOZY_MAIL_BUILD="$BUILD" \
    WOOZY_ADHOC_SIGN=1 \
    WOOZY_REQUIRE_DEVELOPER_ID=0 \
    WOOZY_NOTARIZE=0 \
        "$ROOT/Scripts/make-dmg.sh"
else
    WOOZY_MAIL_VERSION="$VERSION" \
    WOOZY_MAIL_BUILD="$BUILD" \
    WOOZY_ADHOC_SIGN=0 \
    WOOZY_REQUIRE_DEVELOPER_ID=1 \
    WOOZY_CODESIGN_IDENTITY="$SIGN_HASH" \
    WOOZY_NOTARIZE=1 \
        "$ROOT/Scripts/make-dmg.sh" --require-developer-id
fi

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

# 3. Create the Sparkle zip. ditto preserves framework symlinks, Developer ID signatures, and stapled notarization ticket.
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

# 4. Strict post-notarization & Sparkle zip round-trip verification before generating appcast.xml.
if [[ "$NOTARIZE_FLAG" == "1" ]]; then
    echo "Verifying stapled tickets, Gatekeeper assessment, and Sparkle .zip round-trip…"
    xcrun stapler validate "$APP"
    xcrun stapler validate "$DMG"
    spctl -a -vvv -t exec "$APP"
    if [[ -d "$APP/Contents/Helpers/Woozy Todo.app" ]]; then
        spctl -a -vvv -t exec "$APP/Contents/Helpers/Woozy Todo.app"
    fi
    spctl -a -vvv -t open --context context:primary-signature "$DMG"

    VERIFY_ZIP_DIR="$(mktemp -d)"
    ditto -x -k "$ZIP" "$VERIFY_ZIP_DIR"
    EXTRACTED_APP="$VERIFY_ZIP_DIR/Woozy Mail.app"
    codesign --verify --deep --strict "$EXTRACTED_APP"
    xcrun stapler validate "$EXTRACTED_APP"
    spctl -a -vvv -t exec "$EXTRACTED_APP"
    rm -rf "$VERIFY_ZIP_DIR"
    VERIFY_ZIP_DIR=""
    echo "Verified Sparkle .zip round-trip integrity, notarization staple, and Gatekeeper trust."
elif [[ -n "$PREVIOUS_APP" ]]; then
    hdiutil verify "$DMG" >/dev/null
    VERIFY_ZIP_DIR="$(mktemp -d)"
    ditto -x -k "$ZIP" "$VERIFY_ZIP_DIR"
    EXTRACTED_APP="$VERIFY_ZIP_DIR/Woozy Mail.app"
    codesign --verify --deep --strict "$EXTRACTED_APP"
    codesign --verify --deep --strict "$EXTRACTED_APP/Contents/Helpers/Woozy Todo.app"
    cmp "$APP/Contents/Info.plist" "$EXTRACTED_APP/Contents/Info.plist"
    cmp "$APP/Contents/MacOS/WoozyMail" "$EXTRACTED_APP/Contents/MacOS/WoozyMail"
fi

# 5. Sign the update archive. Local --allow-adhoc builds never generate a feed.
APPCAST_GENERATED="0"
if [[ "$DO_SPARKLE_SIGN" == "1" ]]; then
    BUNDLE_PUBKEY="$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$APP/Contents/Info.plist")"
    if [[ "$BUNDLE_PUBKEY" != "$EXPECTED_PUBKEY" ]]; then
        echo "error: built bundle SUPublicEDKey ($BUNDLE_PUBKEY) differs from Scripts/package-app.sh ($EXPECTED_PUBKEY)." >&2
        exit 1
    fi
    if [[ -n "${SPARKLE_ED_PRIVATE_KEY:-}" ]]; then
        SIGNATURE="$(printf '%s' "$SPARKLE_ED_PRIVATE_KEY" | "$SIGN_UPDATE" --ed-key-file - "$ZIP" 2>&1)" || true
    else
        SIGNATURE="$("$SIGN_UPDATE" --account "$ACCOUNT" "$ZIP" 2>&1)" || true
    fi
    ATTRS="$(grep -oE 'sparkle:edSignature="[^"]+" length="[0-9]+"' <<<"$SIGNATURE" || true)"
    if [[ -z "$ATTRS" ]]; then
        echo "If macOS asked about the Keychain, run this again and click Always Allow." >&2
        echo "error: sign_update did not sign the zip: $SIGNATURE" >&2
        exit 1
    fi
    if [[ -n "$PREVIOUS_APP" ]]; then
        ED_SIGNATURE="$(cut -d '"' -f2 <<<"$ATTRS")"
        "$SIGN_UPDATE" --account "$ACCOUNT" --verify "$ZIP" "$ED_SIGNATURE"
        [[ "$(cut -d '"' -f4 <<<"$ATTRS")" == "$(stat -f %z "$ZIP")" ]] || {
            echo "error: signed enclosure length does not match the ZIP." >&2
            exit 1
        }
    fi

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
    APPCAST_GENERATED="1"
else
    # Ensure no stale appcast.xml from a previous run could be accidentally uploaded with an ad-hoc build.
    rm -f "$APPCAST"
fi

# 6. Write deterministic SHA-256 manifest.
SHA_TARGETS=("Woozy-Mail-$VERSION.dmg" "Woozy-Mail-$VERSION.zip")
if [[ "$APPCAST_GENERATED" == "1" ]]; then
    SHA_TARGETS+=("appcast.xml")
fi
(cd "$DIST" && shasum -a 256 "${SHA_TARGETS[@]}" > "$(basename "$SHA_FILE")")
DMG_SHA256="$(shasum -a 256 "$DMG" | awk '{print $1}')"

RELEASE_COMPLETE="1"

if [[ "$ALLOW_ADHOC" == "1" ]]; then
    cat >&2 <<BANNER

================================================================================
DO NOT PUBLISH AD-HOC BUILD TO GITHUB RELEASES
  Artifacts in $DIST were built with --allow-adhoc (unsigned/unnotarized).
  macOS Gatekeeper WILL BLOCK this DMG on other Macs.
  - appcast.xml was intentionally NOT generated.
  - Scripts/version.sh and windows/package*.json $([[ "$KEEP_VERSION" == "1" ]] && echo "were KEPT (--keep-version)." || echo "have been ROLLED BACK to their previous values.")
  - Local test DMG SHA-256: $DMG_SHA256
  - Install locally for testing with:
      Scripts/install.sh --dmg "$DMG" --sha256 "$DMG_SHA256" --allow-adhoc
================================================================================
BANNER
    exit 0
fi

echo
echo "Made in $DIST:"
if [[ -n "$PREVIOUS_APP" ]]; then
    echo "  Woozy-Mail-$VERSION.dmg           Ad-hoc, no Apple notarization. Gatekeeper may block new installs."
    echo "  Woozy-Mail-$VERSION.zip           Sparkle EdDSA signature and round-trip verified"
else
    echo "  Woozy-Mail-$VERSION.dmg           Developer ID signed, Apple notarized & stapled"
    echo "  Woozy-Mail-$VERSION.zip           Sparkle auto-update archive (staple & round-trip verified)"
fi
echo "  Woozy-Mail-$VERSION-macos.sha256  SHA-256 checksums"
if [[ "$APPCAST_GENERATED" == "1" ]]; then
    echo "  appcast.xml                       Sparkle update feed (EdDSA signed)"
fi
echo
echo "DMG SHA-256: $DMG_SHA256"
echo
if [[ "$NOTARIZE_FLAG" == "1" ]]; then
    echo "Homebrew Cask snippet (packaging/homebrew/woozy-mail.rb):"
    echo "  version \"$VERSION\""
    echo "  sha256 \"$DMG_SHA256\""
    echo
fi
if [[ "$CI_MODE" != "1" ]]; then
    echo "Version synced in:"
    echo "  Scripts/version.sh"
    if [[ "$WINDOWS_VERSION_SYNCED" == "1" ]]; then
        echo "  windows/package.json & windows/package-lock.json ($VERSION)"
    fi
    echo
    echo "Next, by hand (see RELEASING.md):"
    echo "  1. Commit the version bump:  git commit -am \"Release $VERSION\" && git push"
    echo "  2. Publish it (a full release, not a draft or prerelease, or Sparkle will not see it):"
    if [[ "$APPCAST_GENERATED" == "1" ]]; then
        echo "     gh release create $TAG \"$DMG\" \"$ZIP\" \"$SHA_FILE\" \"$APPCAST\" --repo SikeGottem/woozy-mail --title \"Woozy Mail $VERSION\" --notes \"…\""
    else
        echo "     gh release create $TAG \"$DMG\" \"$ZIP\" \"$SHA_FILE\" --repo SikeGottem/woozy-mail --title \"Woozy Mail $VERSION\" --notes \"…\""
    fi
    echo "  3. Windows builds automatically: publishing $TAG triggers .github/workflows/windows.yml,"
    echo "     which builds and attaches WoozyMail-Setup-$VERSION-x64.exe and"
    echo "     WoozyMail-Portable-$VERSION-x64.zip to that same release (leaving macOS files & appcast.xml untouched)."
fi
