<!-- How the owner builds, signs, notarizes, verifies, and publishes a new version of Woozy Mail for macOS and Windows so it opens cleanly and updates itself on both platforms. -->
# Releasing a new version

Installed copies of Woozy Mail check
`https://github.com/SikeGottem/woozy-mail/releases/latest/download/appcast.xml` on launch and every hour while open.
Every update archive must be signed with Woozy Mail's Sparkle EdDSA key. The default release process also signs the app with Developer ID and notarizes it with Apple.

## Continuing the existing Sparkle-only releases

For a manual GitHub release on the existing ad-hoc channel, use the **previous published app**, extracted from its verified ZIP outside the output directory. The following example continues from 0.15.0 to 0.15.1. Run it on the release Mac with the original `woozy-mail` signing key in the login Keychain.

```sh
previous="$(mktemp -d)"
gh release download v0.15.0 -D "$previous" -p 'Woozy-Mail-0.15.0.zip' -p 'appcast.xml'
signature="$(xmllint --xpath 'string(//enclosure/@*[local-name()="edSignature"])' "$previous/appcast.xml")"
.build/artifacts/sparkle/Sparkle/bin/sign_update --account woozy-mail --verify "$previous/Woozy-Mail-0.15.0.zip" "$signature"
ditto -x -k "$previous/Woozy-Mail-0.15.0.zip" "$previous"
WOOZY_MAIL_DIST="$previous/out" Scripts/release.sh --sparkle-only "$previous/Woozy Mail.app" 0.15.1 32
WOOZY_MAIL_DIST="$previous/out" Scripts/test-mac-packaging.sh --verify-dist
```

Stop on any error. The script checks the previous app's ad-hoc signature, bundle ID, version, build, feed and public key. It requires the matching Keychain key, verifies the new app after extracting it from the ZIP, and verifies the archive's signature before generating the feed. CI, Apple signing requirements and `--allow-adhoc` cannot select or be combined with this option.

After the usual tests and version commit, upload the DMG, ZIP, checksum file and appcast together to a draft targeting the verified commit. Check all four assets before publishing as the latest release. Tell users the ZIP has a Sparkle signature and the app lacks Apple notarization. Gatekeeper may block a fresh install. Do not promote this build through Homebrew.

## One-time setup (so any Mac opens Woozy Mail without Gatekeeper warnings)

macOS Gatekeeper blocks downloaded apps on macOS 15+ / macOS 26+ unless every nested binary and the disk image are signed with a **Developer ID Application** certificate (Hardened Runtime + secure timestamp) and **Notarized & Stapled** by Apple.

1. **Install your Developer ID Application certificate** (requires a paid Apple Developer Program membership):
   - Open **Xcode → Settings → Accounts**, select your Apple ID (Team `YR24FZ553G`), click **Manage Certificates…**, click **+**, and choose **Developer ID Application**.
   - Verify it is installed in your login Keychain (and confirm it is a `Developer ID Application:` cert, not `Apple Development:`):
     ```sh
     security find-identity -v -p codesigning | grep "Developer ID Application"
     ```
2. **Save your Apple Notary Service credentials once under Keychain profile `woozy-notary`:**
   - **Option A — App Store Connect API Key (recommended for both local releases and CI; no 2FA or app-password rotation):**
     1. Create an API key (Developer or Admin role) in App Store Connect → Users & Access → Integrations → App Store Connect API, and download `AuthKey_<KEY_ID>.p8`.
     2. Store it once in Keychain (then delete or securely archive the `.p8` file):
        ```sh
        xcrun notarytool store-credentials "woozy-notary" \
          --key /path/to/AuthKey_<KEY_ID>.p8 \
          --key-id "<KEY_ID>" \
          --issuer "<ISSUER_UUID>"
        ```
   - **Option B — Apple ID + app-specific password (fallback):**
     1. Generate an app-specific password at [account.apple.com](https://account.apple.com) → Sign-In and Security → App-Specific Passwords.
     2. Store it once:
        ```sh
        xcrun notarytool store-credentials "woozy-notary" \
          --apple-id "<your-apple-id>" \
          --team-id "YR24FZ553G" \
          --password "<app-specific-password>"
        ```
3. **Google OAuth client for one-click "Continue with Google":**
   - `Scripts/package-app.sh` automatically embeds `GoogleOAuthClientID` and `GoogleOAuthClientSecret` into `Info.plist` safely via `plutil -replace` (never committed to git) from, in order:
     1. `WOOZY_GOOGLE_CLIENT_ID` / `WOOZY_GOOGLE_CLIENT_SECRET` env vars,
     2. `WOOZY_GOOGLE_OAUTH_FILE`,
     3. `Scripts/google-oauth.local.json` (gitignored), or
     4. `~/Library/Application Support/gogcli/credentials.json`.
   - **Important for public launch (>100 users):** While your Google Cloud OAuth Consent Screen is in *Testing* mode, up to 100 test users can click **Continue with Google** immediately. Before publishing to unlimited external users, submit the app for Google OAuth verification (which includes CASA Tier 2 for `gmail.modify`).
4. **Run the preflight release doctor before cutting any release:**
   ```sh
   Scripts/doctor-release.sh
   ```
   This verifies in seconds: macOS 26 / `arm64` / Xcode / Node / `gh` toolchain, valid `Developer ID Application` 40-char SHA-1 identity + Apple Developer ID G2 intermediate, working `woozy-notary` Keychain profile, Sparkle EdDSA key matching `SUPublicEDKey` in `Scripts/package-app.sh`, redacted Google OAuth availability (and ensures `Scripts/google-oauth.local.json` is not git-tracked), minimal entitlements plists, version lockstep (`Scripts/sync-version.mjs --check`), and Mac-to-Windows parity (`Scripts/check-parity.mjs`).

## Each local release

1. Pick the next 3-part SemVer version (`X.Y.Z`) and build number. The build number is a whole number and must be strictly higher than the previous `BUILD` in `Scripts/version.sh`.

2. Run preflight + build, sign, notarize, staple, and verify:
   ```sh
   Scripts/doctor-release.sh
   Scripts/release.sh 0.15.1 32
   ```
   What `Scripts/release.sh` enforces:
   - **Fail-closed preflight BEFORE mutating files or compiling:** validates 3-part SemVer, `BUILD > PREV_BUILD`, `node`, `Scripts/check-parity.mjs`, a valid `Developer ID Application` SHA-1 cert (rejecting `Apple Development:` certs), working `woozy-notary` profile, and matching Sparkle EdDSA key.
   - **Version lockstep with rollback:** updates `Scripts/version.sh`, syncs `windows/package.json` and `windows/package-lock.json` via `node Scripts/sync-version.mjs`, and restores all three files automatically on any error or interrupt.
   - **Hardened inside-out signing & notarization:** strips unused Sparkle `Headers`/`PrivateHeaders`/`Modules` and xattr detritus, signs every nested binary/framework, Sparkle XPCs/Autoupdate/Updater.app, `Contents/Helpers/Woozy Todo.app`, and `Woozy Mail.app` with Hardened Runtime + secure timestamp, creates a styled drag-to-Applications DMG, and notarizes + staples both `.app` and `.dmg`.
   - **Sparkle `.zip` round-trip verification:** extracts `Woozy-Mail-<ver>.zip` into a clean temp dir via `ditto -x -k` and verifies `codesign --verify --deep --strict`, `xcrun stapler validate`, and `spctl --assess` on the extracted app **before** generating `appcast.xml`.
   - **Outputs in `dist/`:** `Woozy-Mail-<ver>.dmg`, `Woozy-Mail-<ver>.zip`, `Woozy-Mail-<ver>-macos.sha256`, and `appcast.xml`, plus prints the DMG SHA-256 and a ready-to-paste `packaging/homebrew/woozy-mail.rb` (`version` + `sha256`) update snippet.

   > **Ad-hoc local testing guardrail (`--allow-adhoc`):** `Scripts/release.sh --allow-adhoc <ver> <build>` builds a local-only DMG without Developer ID signing, intentionally **skips** generating `dist/appcast.xml`, rolls back `Scripts/version.sh` and `windows/package*.json` by default (pass `--keep-version` to retain locally), and prints a `DO NOT PUBLISH AD-HOC BUILD TO GITHUB RELEASES` banner instead of a `gh release create` command so an unsigned build can never be published by accident.

3. Optionally run post-build verification:
   ```sh
   Scripts/doctor-release.sh --verify-dist
   Scripts/test-mac-packaging.sh --verify-dist
   ```

4. Commit the version bump (`Scripts/version.sh`, `windows/package.json`, and `windows/package-lock.json`) and push it.

5. Publish the release using the `gh release create` command printed by `Scripts/release.sh` (full release, not a draft or prerelease, so Sparkle sees `releases/latest/download/appcast.xml` and `.github/workflows/windows.yml` triggers automatically).

6. *(Once Developer ID releases are live)* update `Casks/woozy-mail.rb` in your Homebrew tap using the `version` + `sha256` snippet printed by `Scripts/release.sh` (template at [`packaging/homebrew/woozy-mail.rb`](packaging/homebrew/woozy-mail.rb)).

## Migrating users from ad-hoc builds to Developer ID

> [!IMPORTANT]
> Existing installations from Sparkle-only releases carry an ad-hoc signature with no Apple Team ID. Test the transition to the first Developer ID release with the existing Sparkle key. macOS may ask for Keychain access again after the signing identity changes.
> Include a short release-note callout on the first Developer-ID-signed release telling existing ad-hoc users to download `Woozy-Mail-<ver>.dmg` and drag **Woozy Mail** into **Applications** once; every subsequent signed release updates seamlessly through Sparkle 2 with stable Keychain ACLs.

## Automated macOS CI/CD (`.github/workflows/macos.yml`)

[`.github/workflows/macos.yml`](.github/workflows/macos.yml) runs exclusively on `macos-26` (Apple Silicon `arm64`, Xcode 26 / Swift 6.2+) with SHA-pinned actions and least-privilege `contents: read` at the top level:

1. **Continuous `verify` job (every push to `main`, PR touching macOS/Swift/packaging paths, `v*` tag, or `workflow_dispatch`):**
   - Runs `bash -n Scripts/*.sh`, `plutil -lint Scripts/entitlements/*.entitlements`, `node Scripts/sync-version.mjs --check`, and `Scripts/test-mac-packaging.sh`.
   - Runs the full 14-target macOS Swift test suite (`swift test`) plus `WoozyMailCheck` against compiled `WoozyMailBridge`.
   - Runs a headless ad-hoc packaging smoke test (`Scripts/make-dmg.sh` + `Scripts/test-mac-packaging.sh --verify-dist`) and uploads a clearly labeled CI-only artifact `woozy-mail-macos-UNSIGNED-adhoc-<sha>` (never attached to a GitHub Release).
2. **Signed & notarized `release` job (`v*` tags or `workflow_dispatch` with `publish_release=true`, `environment: macos-release`):**
   - **Graceful fallback when secrets are absent:** if signing or notarization secrets are not configured, logs a `::notice::` and `$GITHUB_STEP_SUMMARY`, does **not** create/edit any GitHub Release or `appcast.xml`, optionally uploads a CI-only `UNSIGNED` workflow artifact, and exits `0` cleanly.
   - **Ephemeral locked Keychain & headless release:** creates a random-password locked Keychain in `$RUNNER_TEMP` (password masked with `::add-mask::`), imports the `.p12` cert and immediately deletes it, configures `notarytool` (`.p8` API key preferred, immediately deleted), runs `Scripts/release.sh --ci` with `SPARKLE_ED_PRIVATE_KEY` piped on stdin, independently verifies `.app`, `Woozy Todo.app`, `.dmg`, round-trip extracted `.zip`, and `appcast.xml`, and tears down the Keychain + temp files in `if: always()`.
   - **Draft Release → Publish unified Mac + Windows flow:** attaches strictly whitelisted macOS assets (`Woozy-Mail-<ver>.dmg`, `Woozy-Mail-<ver>.zip`, `Woozy-Mail-<ver>-macos.sha256`, and `appcast.xml`) to a **DRAFT** GitHub Release (`--draft`). When you review and publish the draft release (via GitHub UI or `gh release edit v<ver> --draft=false`), two critical problems are solved at once:
     1. Zero Sparkle `appcast.xml` 404 window (`appcast.xml`, `.zip`, and `.dmg` are already uploaded before `releases/latest` updates).
     2. No `GITHUB_TOKEN` trigger suppression: publishing the draft as a maintainer fires the `release: [published]` event that automatically triggers [`.github/workflows/windows.yml`](.github/workflows/windows.yml) to build and attach the Windows installers to that exact same release.

### GitHub Secrets for `.github/workflows/macos.yml` (`macos-release` environment)

| Secret Name | Required For | Format / Source |
|---|---|---|
| `MACOS_CERT_P12_BASE64` | Signed Release | `base64 -i DevID.p12 \| tr -d '\n'` (Developer ID Application cert + private key) |
| `MACOS_CERT_PASSWORD` | Signed Release | Password used when exporting `.p12` |
| `MACOS_SIGN_IDENTITY` | Signed Release | `Developer ID Application: <Name> (YR24FZ553G)` or 40-char SHA-1 hash |
| `APPLE_NOTARY_KEY_P8_BASE64` | Notarization (Preferred) | `base64 -i AuthKey_<ID>.p8 \| tr -d '\n'` |
| `APPLE_NOTARY_KEY_ID` | Notarization (Preferred) | 10-char App Store Connect Key ID |
| `APPLE_NOTARY_ISSUER_ID` | Notarization (Preferred) | App Store Connect Issuer UUID |
| `APPLE_ID` | Notarization (Fallback) | Apple ID email (used only if API key trio is unset) |
| `APPLE_TEAM_ID` | Notarization (Fallback) | Apple Developer Team ID (`YR24FZ553G`) |
| `APPLE_APP_PASSWORD` | Notarization (Fallback) | App-specific password from `account.apple.com` |
| `SPARKLE_ED_PRIVATE_KEY` | Sparkle Auto-Update | Base64 EdDSA private key exported once via `generate_keys --account woozy-mail -x` |
| `GOOGLE_OAUTH_CLIENT_ID` | Optional OAuth Bundle | `*.apps.googleusercontent.com` embedded into `Info.plist` |
| `GOOGLE_OAUTH_CLIENT_SECRET` | Optional OAuth Bundle | Desktop OAuth client secret embedded into `Info.plist` |

## Unified Mac + Windows Release Flow

macOS and Windows share a single version number and publish onto the same GitHub Release so both platforms stay in lockstep automatically:

1. **Automatic version lockstep (`Scripts/version.sh` -> `windows/package*.json`):**
   - `Scripts/version.sh` is the single source of truth for the release version.
   - `Scripts/release.sh` runs `node Scripts/sync-version.mjs` right after updating `Scripts/version.sh`, bumping `windows/package.json` and `windows/package-lock.json` together. If any step of the Mac build fails, the `ERR` / `EXIT` rollback restores all three files cleanly.
   - Verify version lockstep and cross-platform parity locally at any time with:
     ```sh
     node Scripts/sync-version.mjs --check
     node Scripts/check-parity.mjs
     ```

2. **Automatic Windows installer attachment on every published Mac release (`v*`):**
   - Publishing a full GitHub Release (`gh release create v<VERSION> ...` or publishing the draft created by `macos.yml`) triggers [`.github/workflows/windows.yml`](.github/workflows/windows.yml) via `release: [published]` on the exact `v<VERSION>` tag.
   - GitHub Actions runs on `windows-latest`: verifies `Scripts/check-parity.mjs`, compiles and tests all 12 Swift backend targets and `WoozyMailCheck.exe`, bundles `WoozyMailBridge.exe` with the Swift runtime DLLs (verified via `dumpbin /dependents`), builds and tests the Electron + React app, and attaches **only** `WoozyMail-Setup-<VERSION>-x64.exe` and `WoozyMail-Portable-<VERSION>-x64.zip` via `--clobber` (leaving macOS `.dmg`, `.zip`, `.sha256`, and `appcast.xml` untouched).

3. **Standalone Windows beta / pre-release builds (`windows-v*`):**
   - Push a tag matching `windows-v*` (e.g., `windows-v0.14.3-beta.1`) or trigger **Windows Build, Test & Package** via `workflow_dispatch` with `publish_release = true`. Standalone Windows builds always pass `--prerelease` so `releases/latest` continues to point exclusively at full unified releases.

4. **Continuous Mac -> Windows parity CI:**
   - Every push and PR to `main` touching `Sources/**`, `windows/**`, `Scripts/**`, `Package.swift`, or `parity/**` runs [`.github/workflows/mac-windows-parity.yml`](.github/workflows/mac-windows-parity.yml) on `ubuntu-latest` (<30 seconds).

## The Sparkle update key

Updates are additionally verified by an EdDSA signature. The private key is in the login Keychain under the account `woozy-mail`; its public half is in `Scripts/package-app.sh` as `SUPublicEDKey`.

- Never put the private key in the repo or a committed file.
- Keep an encrypted backup once in a password manager:
  `.build/artifacts/sparkle/Sparkle/bin/generate_keys --account woozy-mail -x <file>`, then securely delete `<file>`.
