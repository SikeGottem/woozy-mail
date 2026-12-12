#!/bin/bash
# Hermetic automated test suite verifying macOS packaging/release shell scripts, entitlements plists, fail-closed signing/notarization/release guards, security invariants, and optional dist artifact integrity.
# Usage: Scripts/test-mac-packaging.sh [--verify-dist]
set -euo pipefail

VERIFY_DIST="0"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --verify-dist)
            VERIFY_DIST="1"
            shift
            ;;
        -h|--help)
            echo "usage: Scripts/test-mac-packaging.sh [--verify-dist]"
            exit 0
            ;;
        *)
            echo "error: unknown option: $1" >&2
            exit 2
            ;;
    esac
done

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
source "$ROOT/Scripts/version.sh"
DIST="${WOOZY_MAIL_DIST:-$ROOT/dist}"

TMP_DIR="$(mktemp -d)"
cleanup() {
    if [[ -n "$TMP_DIR" && -d "$TMP_DIR" ]]; then rm -rf "$TMP_DIR"; fi
}
trap cleanup EXIT INT TERM

PASS_COUNT=0
FAIL_COUNT=0

pass() {
    PASS_COUNT=$((PASS_COUNT + 1))
    printf '[PASS] %s\n' "$1"
}

fail() {
    FAIL_COUNT=$((FAIL_COUNT + 1))
    printf '[FAIL] %s\n' "$1" >&2
}

assert_eq() {
    local expected="$1"
    local actual="$2"
    local label="$3"
    if [[ "$expected" == "$actual" ]]; then
        pass "$label"
    else
        fail "$label (expected '$expected', got '$actual')"
    fi
}

echo "=== Woozy Mail macOS Packaging Self-Test ==="

# 1. Syntax, executable bits, headers, Ruby cask, and GitHub Actions YAML
echo "--- 1. Syntax, Executables & Header Hygiene ---"
for sh_file in "$ROOT"/Scripts/*.sh; do
    if bash -n "$sh_file"; then
        pass "bash -n: Scripts/$(basename "$sh_file")"
    else
        fail "bash -n failed: Scripts/$(basename "$sh_file")"
    fi
done

for exec_sh in \
    package-app.sh \
    notarize.sh \
    make-dmg.sh \
    release.sh \
    doctor-release.sh \
    install.sh \
    test-mac-packaging.sh; do
    if [[ -x "$ROOT/Scripts/$exec_sh" ]]; then
        pass "executable (+x): Scripts/$exec_sh"
    else
        fail "not executable (+x): Scripts/$exec_sh"
    fi
    LINE1="$(sed -n '1p' "$ROOT/Scripts/$exec_sh")"
    LINE2="$(sed -n '2p' "$ROOT/Scripts/$exec_sh")"
    if [[ "$LINE1" == "#!/bin/bash" && "$LINE2" == "# "* ]]; then
        pass "shebang + line-2 summary comment: Scripts/$exec_sh"
    else
        fail "header convention violation in Scripts/$exec_sh (line1='$LINE1', line2='$LINE2')"
    fi
done

for commented_file in \
    "packaging/homebrew/woozy-mail.rb" \
    ".github/workflows/macos.yml"; do
    FULL="$ROOT/$commented_file"
    if [[ -f "$FULL" ]]; then
        LINE1="$(sed -n '1p' "$FULL")"
        if [[ "$LINE1" == "# "* ]]; then
            pass "line-1 summary comment: $commented_file"
        else
            fail "line-1 summary comment missing: $commented_file"
        fi
    else
        fail "missing expected file: $commented_file"
    fi
done

if command -v ruby >/dev/null 2>&1; then
    if ruby -c "$ROOT/packaging/homebrew/woozy-mail.rb" >/dev/null 2>&1; then
        pass "ruby -c: packaging/homebrew/woozy-mail.rb"
    else
        fail "ruby -c failed: packaging/homebrew/woozy-mail.rb"
    fi
fi

if python3 -c 'import yaml' >/dev/null 2>&1; then
    if python3 -c 'import sys, yaml; yaml.safe_load(open(sys.argv[1]))' "$ROOT/.github/workflows/macos.yml" >/dev/null 2>&1; then
        pass "YAML parse: .github/workflows/macos.yml"
    else
        fail "YAML parse failed: .github/workflows/macos.yml"
    fi
fi

# 2. Entitlements plist verification
echo "--- 2. Entitlements Plist Verification ---"
for ent in WoozyMail.entitlements WoozyTodo.entitlements; do
    ENT_PATH="$ROOT/Scripts/entitlements/$ent"
    if plutil -lint "$ENT_PATH" >/dev/null 2>&1; then
        pass "plutil -lint: Scripts/entitlements/$ent"
    else
        fail "plutil -lint failed: Scripts/entitlements/$ent"
    fi
    if grep -q "com.apple.security.get-task-allow" "$ENT_PATH"; then
        fail "forbidden get-task-allow present in $ent"
    else
        pass "no com.apple.security.get-task-allow in $ent"
    fi
    if grep -Eq "com\.apple\.security\.(app-sandbox|network\.client|network\.server)" "$ENT_PATH"; then
        fail "misplaced App Sandbox key present in $ent"
    else
        pass "no misplaced App Sandbox keys in $ent"
    fi
done

# 3. Static security invariants across Scripts/*.sh
echo "--- 3. Static Security Invariants ---"
# Ensure no script executes spctl --master-disable (excluding comments and this test file).
SPCTL_BAD="0"
for sh_file in "$ROOT"/Scripts/*.sh; do
    [[ "$(basename "$sh_file")" == "test-mac-packaging.sh" ]] && continue
    if grep -Ev '^[[:space:]]*#' "$sh_file" | grep -q 'spctl[[:space:]]\+--master-disable'; then
        fail "forbidden spctl --master-disable found in Scripts/$(basename "$sh_file")"
        SPCTL_BAD="1"
    fi
done
if [[ "$SPCTL_BAD" == "0" ]]; then
    pass "no script executes spctl --master-disable"
fi

if grep -E 'PlistBuddy.*GoogleOAuthClient(ID|Secret)' "$ROOT/Scripts/package-app.sh" >/dev/null 2>&1; then
    fail "Scripts/package-app.sh still uses PlistBuddy for GoogleOAuthClientID/Secret"
else
    pass "Scripts/package-app.sh does not interpolate OAuth credentials via PlistBuddy"
fi

if grep -Ev '^[[:space:]]*#' "$ROOT/Scripts/make-dmg.sh" | grep -E '(^|[[:space:]])codesign[[:space:]].*\|\|[[:space:]]*true' >/dev/null 2>&1; then
    fail "Scripts/make-dmg.sh contains silent codesign ... || true fallback"
else
    pass "Scripts/make-dmg.sh has no silent codesign ... || true fallback"
fi

# 4. package-app.sh fail-closed tests
echo "--- 4. Scripts/package-app.sh Fail-Closed Guards ---"
set +e
OUT="$(WOOZY_ADHOC_SIGN=1 "$ROOT/Scripts/package-app.sh" --require-developer-id 2>&1)"
RC=$?
set -e
if [[ $RC -ne 0 ]]; then
    pass "package-app.sh refuses --require-developer-id + WOOZY_ADHOC_SIGN=1 (exit $RC)"
else
    fail "package-app.sh accepted --require-developer-id + WOOZY_ADHOC_SIGN=1"
fi

set +e
OUT="$(WOOZY_ADHOC_SIGN=0 WOOZY_CODESIGN_IDENTITY="Apple Development: Fake (12345)" "$ROOT/Scripts/package-app.sh" 2>&1)"
RC=$?
set -e
if [[ $RC -ne 0 ]] && grep -qi "Apple Development" <<<"$OUT"; then
    pass "package-app.sh rejects Apple Development identity upfront (exit $RC)"
else
    fail "package-app.sh did not reject Apple Development identity upfront (rc=$RC)"
fi

# 5. notarize.sh contract tests (trailing slash normalization & unsigned/missing refusal)
echo "--- 5. Scripts/notarize.sh Contract Guards ---"
FAKE_APP="$TMP_DIR/Fake.app"
mkdir -p "$FAKE_APP/Contents/MacOS"
set +e
OUT="$("$ROOT/Scripts/notarize.sh" "$FAKE_APP/" 2>&1)"
RC=$?
set -e
if [[ $RC -ne 0 ]] && ! grep -q "Submitting" <<<"$OUT"; then
    pass "notarize.sh normalizes trailing slash and rejects unsigned .app before submit (exit $RC)"
else
    fail "notarize.sh failed unsigned trailing-slash contract test (rc=$RC, out=$OUT)"
fi

set +e
OUT="$("$ROOT/Scripts/notarize.sh" "$TMP_DIR/missing.app/" 2>&1)"
RC=$?
set -e
if [[ $RC -ne 0 ]] && grep -qi "not found" <<<"$OUT"; then
    pass "notarize.sh rejects missing path cleanly (exit $RC)"
else
    fail "notarize.sh did not report missing path cleanly (rc=$RC)"
fi

FAKE_TXT="$TMP_DIR/not-a-dmg.txt"
touch "$FAKE_TXT"
set +e
OUT="$("$ROOT/Scripts/notarize.sh" "$FAKE_TXT" 2>&1)"
RC=$?
set -e
if [[ $RC -ne 0 ]] && grep -qi "unsupported target" <<<"$OUT"; then
    pass "notarize.sh rejects unsupported file extension cleanly (exit $RC)"
else
    fail "notarize.sh did not reject unsupported extension (rc=$RC)"
fi

# 6. release.sh preflight & rollback tests (hermetic, zero repo mutation)
echo "--- 6. Scripts/release.sh Preflight & Rollback Guards ---"
sha_of() {
    shasum -a 256 "$1" | awk '{print $1}'
}
VER_SHA_BEFORE="$(sha_of "$ROOT/Scripts/version.sh")"
PKG_SHA_BEFORE="$(sha_of "$ROOT/windows/package.json")"
LOCK_SHA_BEFORE="$(sha_of "$ROOT/windows/package-lock.json")"

set +e
"$ROOT/Scripts/release.sh" 0.15 999 >/dev/null 2>&1
RC=$?
set -e
assert_eq "2" "$RC" "release.sh rejects 2-part version '0.15' with exit 2"

set +e
"$ROOT/Scripts/release.sh" 9.9.9 1 >/dev/null 2>&1
RC=$?
set -e
assert_eq "2" "$RC" "release.sh rejects BUILD <= PREV_BUILD with exit 2"

set +e
OUT="$(WOOZY_TEAM_ID="0000000000" "$ROOT/Scripts/release.sh" 9.9.9 999 2>&1)"
RC=$?
set -e
assert_eq "1" "$RC" "release.sh still requires Developer ID by default"

check_sparkle_refusal() {
    local expected="$1" label="$2" result=0
    shift 2
    # Exercise the interactive parser even on Actions, without accessing a real signing key.
    CI="" "$ROOT/Scripts/release.sh" "$@" >"$TMP_DIR/refusal.log" 2>&1 || result=$?
    assert_eq "$expected" "$result" "$label"
}
check_sparkle_refusal 2 "Sparkle-only requires a previous release" --sparkle-only
check_sparkle_refusal 2 "CI cannot use Sparkle-only signing" --ci --sparkle-only "$TMP_DIR"
check_sparkle_refusal 2 "Local tests cannot emit a Sparkle feed" --allow-adhoc --sparkle-only "$TMP_DIR" 9.9.9 999
check_sparkle_refusal 1 "Sparkle-only rejects an invalid previous bundle" --sparkle-only "$TMP_DIR" 9.9.9 999
if ! grep -q 'expected the previous ad-hoc Woozy Mail' "$TMP_DIR/refusal.log"; then
    fail "Sparkle-only did not reach the previous bundle check"
fi

assert_eq "$VER_SHA_BEFORE" "$(sha_of "$ROOT/Scripts/version.sh")" "Scripts/version.sh unchanged after failed release.sh preflights"
assert_eq "$PKG_SHA_BEFORE" "$(sha_of "$ROOT/windows/package.json")" "windows/package.json unchanged after failed release.sh preflights"
assert_eq "$LOCK_SHA_BEFORE" "$(sha_of "$ROOT/windows/package-lock.json")" "windows/package-lock.json unchanged after failed release.sh preflights"

# 7. install.sh argument validation & SHA-256 mismatch refusal test
echo "--- 7. Scripts/install.sh Validation & SHA-256 Guards ---"
set +e
"$ROOT/Scripts/install.sh" --bogus-flag >/dev/null 2>&1
RC=$?
set -e
assert_eq "2" "$RC" "install.sh rejects unknown flag with exit 2"

set +e
"$ROOT/Scripts/install.sh" --sha256 0000000000000000000000000000000000000000000000000000000000000000 >/dev/null 2>&1
RC=$?
set -e
assert_eq "2" "$RC" "install.sh rejects --sha256 without --dmg with exit 2"

FAKE_DMG="$TMP_DIR/fake.dmg"
printf 'not-a-real-dmg\n' > "$FAKE_DMG"
set +e
OUT="$("$ROOT/Scripts/install.sh" --dmg "$FAKE_DMG" --sha256 0000000000000000000000000000000000000000000000000000000000000000 2>&1)"
RC=$?
set -e
if [[ $RC -eq 1 ]] && grep -qi "SHA-256 checksum mismatch" <<<"$OUT" && ! grep -qi "Mounting" <<<"$OUT"; then
    pass "install.sh refuses DMG with mismatched SHA-256 before mounting (exit 1)"
else
    fail "install.sh SHA-256 mismatch guard failed (rc=$RC, out=$OUT)"
fi

# 8. doctor-release.sh smoke test
echo "--- 8. Scripts/doctor-release.sh Smoke Test ---"
set +e
DOC_OUT="$("$ROOT/Scripts/doctor-release.sh" --allow-adhoc 2>&1)"
DOC_RC=$?
set -e
if [[ $DOC_RC -eq 0 ]] && grep -q '\[PASS\]' <<<"$DOC_OUT"; then
    pass "doctor-release.sh --allow-adhoc runs cleanly (exit 0)"
else
    fail "doctor-release.sh --allow-adhoc failed (exit $DOC_RC)"
    echo "$DOC_OUT" >&2
fi
if grep -q 'GOCSPX-' <<<"$DOC_OUT"; then
    fail "doctor-release.sh leaked a Google OAuth client secret!"
else
    pass "doctor-release.sh output contains no leaked OAuth client secret"
fi

# Reproduce Sparkle's stdout and exit status without changing the developer's Keychain.
KEY_PROBE_BIN="$TMP_DIR/key-probe/artifacts/sparkle/Sparkle/bin"
mkdir -p "$KEY_PROBE_BIN"
ln -s /usr/bin/false "$KEY_PROBE_BIN/sign_update"
cat >"$KEY_PROBE_BIN/generate_keys" <<'SH'
#!/bin/bash
# Simulate the public-key query on a clean CI runner or a misconfigured signing Mac.
case "$TEST_KEY_QUERY" in
    missing) echo 'ERROR: No existing signing key found!'; exit 1 ;;
    mismatch) echo 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=' ;;
    *) exit 2 ;;
esac
SH
chmod +x "$KEY_PROBE_BIN/generate_keys"
check_key_query() {
    local scenario="$1" expected="$2" message="$3" output rc=0
    shift 3
    output="$(TEST_KEY_QUERY="$scenario" WOOZY_MAIL_SCRATCH="$TMP_DIR/key-probe" \
        "$ROOT/Scripts/doctor-release.sh" "$@" 2>&1)" || rc=$?
    if [[ "$rc" == "$expected" ]] && grep -Fq "$message" <<<"$output"; then
        pass "Sparkle key query: $message"
    else
        fail "Unexpected Sparkle diagnostic for $scenario (exit $rc, expected $expected and $message)"
    fi
}
check_key_query missing 0 "[WARN] No Sparkle EdDSA key found" --allow-adhoc
check_key_query missing 1 "[FAIL] No Sparkle EdDSA key found"
check_key_query mismatch 1 "[FAIL] Sparkle EdDSA key MISMATCH" --allow-adhoc
check_key_query unreadable 1 "[FAIL] Could not read the Sparkle public key" --allow-adhoc

# 8b. Regression tests for Sparkle EdDSA env derivation, install.sh pre-install refusal, and SHA-1 deduplication
echo "--- 8b. Regression Tests (Sparkle Key Derivation, Pre-Install Guard, SHA-1 Dedup) ---"
if grep -q 'FileHandle.standardInput' "$ROOT/Scripts/release.sh" "$ROOT/Scripts/doctor-release.sh"; then
    fail "release.sh or doctor-release.sh still reads FileHandle.standardInput inside swift - heredoc"
else
    pass "release.sh and doctor-release.sh read SPARKLE_ED_PRIVATE_KEY via env (zero stdin collision)"
fi

THROWAWAY_PAIR="$(swift - <<'SWIFT'
import CryptoKit
import Foundation
let priv = Curve25519.Signing.PrivateKey()
let privB64 = priv.rawRepresentation.base64EncodedString()
let pubB64 = priv.publicKey.rawRepresentation.base64EncodedString()
var legacy96 = Data(repeating: 0x42, count: 64)
legacy96.append(priv.publicKey.rawRepresentation)
print(privB64)
print(pubB64)
print(legacy96.base64EncodedString())
SWIFT
)"
TEST_PRIV_32="$(sed -n '1p' <<<"$THROWAWAY_PAIR")"
TEST_PUB_EXPECTED="$(sed -n '2p' <<<"$THROWAWAY_PAIR")"
TEST_PRIV_96="$(sed -n '3p' <<<"$THROWAWAY_PAIR")"

# Extract and invoke derive_pubkey_from_env directly from Scripts/release.sh
DERIVE_FN="$(awk '
    /^derive_pubkey_from_env\(\)/ { p=1 }
    p { print }
    p && /^SWIFT$/ { done_swift=1; next }
    done_swift && /^}$/ { exit }
' "$ROOT/Scripts/release.sh")"
DERIVED_32="$(bash -c "$DERIVE_FN"$'\n'"derive_pubkey_from_env \"\$1\"" _ "$TEST_PRIV_32")"
assert_eq "$TEST_PUB_EXPECTED" "$DERIVED_32" "release.sh derive_pubkey_from_env derives exact public key from 32-byte key"

DERIVED_96="$(bash -c "$DERIVE_FN"$'\n'"derive_pubkey_from_env \"\$1\"" _ "$TEST_PRIV_96")"
assert_eq "$TEST_PUB_EXPECTED" "$DERIVED_96" "release.sh derive_pubkey_from_env derives exact public key from 96-byte legacy key"

if [[ -x "$ROOT/.build/artifacts/sparkle/Sparkle/bin/sign_update" ]]; then
    set +e
    DOC_CI_OUT="$(SPARKLE_ED_PRIVATE_KEY="$TEST_PRIV_32" "$ROOT/Scripts/doctor-release.sh" --ci --allow-adhoc 2>&1)"
    set -e
    if grep -q "Derived public key: $TEST_PUB_EXPECTED" <<<"$DOC_CI_OUT"; then
        pass "doctor-release.sh --ci derives throwaway SPARKLE_ED_PRIVATE_KEY via env without stdin EOF"
    else
        fail "doctor-release.sh --ci did not derive throwaway SPARKLE_ED_PRIVATE_KEY properly"
    fi
fi

# Verify install.sh --dmg refuses unnotarized DMG BEFORE touching existing destination bundle
SENTINEL_DIR="$TMP_DIR/apps"
mkdir -p "$SENTINEL_DIR/Woozy Mail.app/Contents"
printf 'keep-me-intact\n' > "$SENTINEL_DIR/Woozy Mail.app/Contents/sentinel.txt"

ADHOC_STAGE="$TMP_DIR/adhoc-dmg-stage"
mkdir -p "$ADHOC_STAGE/Woozy Mail.app/Contents/MacOS"
cp /usr/bin/true "$ADHOC_STAGE/Woozy Mail.app/Contents/MacOS/WoozyMail"
cat > "$ADHOC_STAGE/Woozy Mail.app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>WoozyMail</string>
<key>CFBundleIdentifier</key><string>com.woozy.mail.test</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
codesign --force --sign - "$ADHOC_STAGE/Woozy Mail.app" >/dev/null 2>&1
ADHOC_DMG="$TMP_DIR/adhoc-test.dmg"
hdiutil create -fs HFS+ -volname "Woozy Test" -srcfolder "$ADHOC_STAGE" -ov -format UDZO "$ADHOC_DMG" >/dev/null

set +e
INST_OUT="$(WOOZY_INSTALL_DIR="$SENTINEL_DIR" "$ROOT/Scripts/install.sh" --dmg "$ADHOC_DMG" </dev/null 2>&1)"
INST_RC=$?
set -e
assert_eq "1" "$INST_RC" "install.sh --dmg refuses unnotarized DMG non-interactively without --allow-adhoc (exit 1)"
if [[ -f "$SENTINEL_DIR/Woozy Mail.app/Contents/sentinel.txt" ]] && [[ "$(cat "$SENTINEL_DIR/Woozy Mail.app/Contents/sentinel.txt")" == "keep-me-intact" ]]; then
    pass "install.sh --dmg leaves existing Woozy Mail.app untouched when unnotarized DMG is declined"
else
    fail "install.sh --dmg overwrote existing Woozy Mail.app before receiving consent!"
fi

# Verify SHA-1 deduplication across all 4 scripts
DEDUP_OK="1"
for s in package-app.sh make-dmg.sh release.sh doctor-release.sh; do
    if ! grep -q '!seen\[sha\]++' "$ROOT/Scripts/$s"; then
        fail "Scripts/$s missing SHA-1 deduplication in identity parser"
        DEDUP_OK="0"
    fi
done
if [[ "$DEDUP_OK" == "1" ]]; then
    pass "all 4 signing/doctor scripts deduplicate Developer ID identities by SHA-1"
fi

DUP_SAMPLE=$'  1) AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA "Developer ID Application: Test (TEAM123456)"\n  2) AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA "Developer ID Application: Test (TEAM123456)"'
DEDUP_COUNT="$(awk '
    match($0, /[0-9A-Fa-f]{40}/) {
        sha = toupper(substr($0, RSTART, RLENGTH))
        if (match($0, /"Developer ID Application: [^"]+"/)) {
            label = substr($0, RSTART + 1, RLENGTH - 2)
            if (!seen[sha]++) { print sha "\t" label }
        }
    }
' <<<"$DUP_SAMPLE" | awk 'NF { c++ } END { print c+0 }')"
assert_eq "1" "$DEDUP_COUNT" "SHA-1 identity parser collapses duplicate keychain entries to 1"

# Guard against macOS bash 3.2 set -u unbound-variable bug when unbraced $var precedes non-ASCII bytes (e.g. ellipsis)
UTF8_VAR_HITS="$(python3 - "$ROOT" <<'PY'
import glob, os, re, sys
root = sys.argv[1]
hits = []
for p in sorted(glob.glob(os.path.join(root, "Scripts", "*.sh"))):
    with open(p, "rb") as f:
        for i, line in enumerate(f, 1):
            if re.search(rb"\$[A-Za-z_][A-Za-z0-9_]*[\x80-\xff]", line):
                hits.append(f"{os.path.relpath(p, root)}:{i}")
print("\n".join(hits))
PY
)"
if [[ -z "$UTF8_VAR_HITS" ]]; then
    pass "no Scripts/*.sh has unbraced \$var before non-ASCII UTF-8 bytes (bash 3.2 safe)"
else
    fail "unbraced \$var before non-ASCII UTF-8 bytes in: $UTF8_VAR_HITS"
fi

# 9. Optional --verify-dist checks
if [[ "$VERIFY_DIST" == "1" ]]; then
    echo "--- 9. Dist Artifact Verification ($DIST) ---"
    DIST_APP="$DIST/Woozy Mail.app"
    DIST_HELPER="$DIST_APP/Contents/Helpers/Woozy Todo.app"
    DIST_SPARKLE="$DIST_APP/Contents/Frameworks/Sparkle.framework"
    DIST_DMG="$DIST/Woozy-Mail-$VERSION.dmg"

    if plutil -lint "$DIST_APP/Contents/Info.plist" >/dev/null 2>&1; then
        pass "plutil -lint: dist/Woozy Mail.app/Contents/Info.plist"
    else
        fail "plutil -lint failed: dist/Woozy Mail.app/Contents/Info.plist"
    fi

    if plutil -lint "$DIST_HELPER/Contents/Info.plist" >/dev/null 2>&1; then
        pass "plutil -lint: dist/Woozy Mail.app/Contents/Helpers/Woozy Todo.app/Contents/Info.plist"
    else
        fail "plutil -lint failed: dist/Woozy Mail.app/Contents/Helpers/Woozy Todo.app/Contents/Info.plist"
    fi

    SPARKLE_STRIPPED_OK="1"
    for bad_dir in \
        "$DIST_SPARKLE/Headers" \
        "$DIST_SPARKLE/PrivateHeaders" \
        "$DIST_SPARKLE/Modules" \
        "$DIST_SPARKLE/Versions/Current/Headers" \
        "$DIST_SPARKLE/Versions/Current/PrivateHeaders" \
        "$DIST_SPARKLE/Versions/Current/Modules"; do
        if [[ -e "$bad_dir" || -L "$bad_dir" ]]; then
            fail "Sparkle.framework still contains development artifact: $bad_dir"
            SPARKLE_STRIPPED_OK="0"
        fi
    done
    if [[ "$SPARKLE_STRIPPED_OK" == "1" ]]; then
        pass "Sparkle.framework stripped of Headers, PrivateHeaders, and Modules"
    fi

    if codesign --verify --deep --strict "$DIST_APP" >/dev/null 2>&1; then
        pass "codesign --verify --deep --strict: dist/Woozy Mail.app"
    else
        fail "codesign --verify --deep --strict failed: dist/Woozy Mail.app"
    fi

    if [[ -f "$DIST_DMG" ]] && hdiutil verify "$DIST_DMG" >/dev/null 2>&1; then
        pass "hdiutil verify: dist/$(basename "$DIST_DMG")"
    else
        fail "hdiutil verify failed or missing DMG: $DIST_DMG"
    fi

    # Use only the public key carried by the app. No access to the signing Keychain is needed.
    if [[ -f "$DIST/appcast.xml" ]]; then
        if swift - "$DIST" "$VERSION" "$BUILD" <<'SWIFT'
import CryptoKit
import Foundation
let root = URL(fileURLWithPath: CommandLine.arguments[1])
let version = CommandLine.arguments[2]
let build = CommandLine.arguments[3]
let zip = "Woozy-Mail-\(version).zip"
let archive = try Data(contentsOf: root.appendingPathComponent(zip))
let feed = try XMLDocument(contentsOf: root.appendingPathComponent("appcast.xml"))
let item = try feed.nodes(forXPath: "/rss/channel/item")
guard let app = Bundle(url: root.appendingPathComponent("Woozy Mail.app")),
      app.infoDictionary?["CFBundleVersion"] as? String == build,
      app.infoDictionary?["CFBundleShortVersionString"] as? String == version,
      let key = app.infoDictionary?["SUPublicEDKey"] as? String,
      let publicKey = Data(base64Encoded: key),
      item.count == 1, let entry = item.first as? XMLElement,
      entry.elements(forName: "sparkle:version").first?.stringValue == build,
      entry.elements(forName: "sparkle:shortVersionString").first?.stringValue == version,
      let enclosure = entry.elements(forName: "enclosure").first,
      enclosure.attribute(forName: "url")?.stringValue == "https://github.com/SikeGottem/woozy-mail/releases/download/v\(version)/\(zip)",
      enclosure.attribute(forName: "length")?.stringValue == String(archive.count),
      let encoded = enclosure.attribute(forName: "sparkle:edSignature")?.stringValue,
      let signature = Data(base64Encoded: encoded),
      try Curve25519.Signing.PublicKey(rawRepresentation: publicKey).isValidSignature(signature, for: archive)
else { exit(1) }
SWIFT
        then
            pass "Sparkle appcast matches the bundle, URL, archive length and EdDSA signature"
        else
            fail "Sparkle appcast or update archive does not match the packaged app"
        fi
    fi
fi

echo
echo "Self-test summary: $PASS_COUNT passed, $FAIL_COUNT failed"
if (( FAIL_COUNT > 0 )); then
    exit 1
fi
exit 0
