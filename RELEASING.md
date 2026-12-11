<!-- How the owner builds, signs, notarizes, and publishes a new version of Woozy Mail for macOS and Windows so it opens cleanly and updates itself on both platforms. -->
# Releasing a new version

Installed copies of Woozy Mail check
`https://github.com/SikeGottem/woozy-mail/releases/latest/download/appcast.xml` once a day. Publishing a GitHub
release with the three files below is what makes them update.

## One-time setup (so any Mac opens Woozy Mail without Gatekeeper warnings)

macOS Gatekeeper blocks downloaded apps unless they are signed with a **Developer ID Application** certificate and **Notarized** by Apple.

1. **Install your Developer ID Application certificate** (requires a paid Apple Developer Program membership):
   - Open **Xcode → Settings → Accounts**, select your Apple ID (Team `YR24FZ553G`), click **Manage Certificates…**, click **+**, and choose **Developer ID Application**.
   - Verify it is installed in your login Keychain:
     ```sh
     security find-identity -v -p codesigning | grep "Developer ID Application"
     ```
2. **Save your Apple notarization credentials once in Keychain:**
   - Generate an app-specific password at [account.apple.com](https://account.apple.com) → Sign-In and Security → App-Specific Passwords.
   - Store it once under the keychain profile `woozy-notary`:
     ```sh
     xcrun notarytool store-credentials "woozy-notary" \
       --apple-id "ethanwu08@icloud.com" \
       --team-id "YR24FZ553G" \
       --password "<app-specific-password>"
     ```
3. **Google OAuth client for one-click "Continue with Google":**
   - `Scripts/package-app.sh` automatically embeds `GoogleOAuthClientID` and `GoogleOAuthClientSecret` into `Info.plist` at build time (never committed to git) from, in order:
     1. `WOOZY_GOOGLE_CLIENT_ID` / `WOOZY_GOOGLE_CLIENT_SECRET` env vars,
     2. `WOOZY_GOOGLE_OAUTH_FILE`,
     3. `Scripts/google-oauth.local.json` (gitignored), or
     4. `~/Library/Application Support/gogcli/credentials.json` (your existing Google Desktop OAuth client).
   - **Important for public launch (>100 users):** While your Google Cloud OAuth Consent Screen is in *Testing* mode, up to 100 test users can click **Continue with Google** immediately. Before publishing to unlimited external users, submit the app for Google OAuth verification (which includes CASA Tier 2 for `gmail.modify`).

## Each release

1. Pick the next version and build number. The build number is a whole number and must be higher than the last
   release's, or nobody is offered the update.

2. Build, sign, notarize, and staple the release files:

   ```sh
   Scripts/release.sh 0.2.1 3
   ```

   This writes the version into `Scripts/version.sh`, syncs `windows/package.json` and `windows/package-lock.json` in lockstep via `Scripts/sync-version.mjs` (automatically rolling back all three files if anything fails), builds `Woozy Mail.app` and `Woozy Todo.app`, embeds the Google OAuth client into `Info.plist`, signs every nested binary/framework with **Developer ID Application + Hardened Runtime**, notarizes & staples both `Woozy Mail.app` and `Woozy-Mail-0.2.1.dmg` via Apple's Notary Service, creates `Woozy-Mail-0.2.1.zip` (carrying the stapled ticket for Sparkle updates), signs the zip with your Sparkle EdDSA key, and writes `appcast.xml`.

   *(For an unnotarized local test build before installing a Developer ID cert, run `Scripts/release.sh --allow-adhoc 0.2.1 3`.)*

3. Commit the version bump (`Scripts/version.sh`, `windows/package.json`, and `windows/package-lock.json`) and push it.

4. Run the `gh release create` command the script prints. Make it a full release (not a draft or prerelease) so macOS Sparkle sees it under `releases/latest` and GitHub Actions automatically builds and attaches the matching Windows installers.

## Unified Mac + Windows Release Flow

macOS and Windows share a single version number and publish onto the same GitHub Release so both platforms stay in lockstep automatically:

1. **Automatic version lockstep (`Scripts/version.sh` -> `windows/package*.json`):**
   - `Scripts/version.sh` is the single source of truth for the release version.
   - `Scripts/release.sh` runs `node Scripts/sync-version.mjs` right after updating `Scripts/version.sh`, bumping `windows/package.json` and `windows/package-lock.json` together. If any step of the Mac build fails, the `ERR` / `EXIT` rollback restores all three files cleanly.
   - You can verify version lockstep and cross-platform parity locally at any time with:
     ```sh
     node Scripts/sync-version.mjs --check
     node Scripts/check-parity.mjs
     ```

2. **Automatic Windows installer attachment on every published Mac release (`v*`):**
   - Publishing a full GitHub Release (`gh release create v<VERSION> ...`) triggers [`.github/workflows/windows.yml`](.github/workflows/windows.yml) via the `release: [published]` event on the exact `v<VERSION>` tag.
   - GitHub Actions runs on `windows-latest`: verifies `Scripts/check-parity.mjs`, compiles and tests all 12 Swift backend targets and `WoozyMailCheck.exe`, bundles `WoozyMailBridge.exe` with the Swift runtime DLLs (including `_FoundationICU.dll`, verified via `dumpbin /dependents`), builds and tests the Electron + React app, and packages:
     - `WoozyMail-Setup-<VERSION>-x64.exe` (NSIS installer)
     - `WoozyMail-Portable-<VERSION>-x64.zip` (portable ZIP)
   - Once packaged, the workflow attaches **only** those two Windows files onto the `v<VERSION>` release via `gh release upload v<VERSION> ... --clobber`. Existing macOS assets (`Woozy-Mail-<VERSION>.dmg`, `Woozy-Mail-<VERSION>.zip`, and Sparkle's `appcast.xml`) are never modified or overwritten.
   - Installed Windows copies check GitHub Releases automatically (`windows/electron/updater.ts`) and offer the update once `WoozyMail-Setup-<VERSION>-x64.exe` is attached.

3. **Standalone Windows beta / pre-release builds (`windows-v*`):**
   - To publish a Windows-only beta or hotfix without affecting macOS releases or Sparkle (`releases/latest/download/appcast.xml`), either:
     - Push a tag matching `windows-v*`:
       ```sh
       git tag windows-v0.14.3-beta.1
       git push origin windows-v0.14.3-beta.1
       ```
     - Or trigger **Windows Build, Test & Package** manually via GitHub Actions (`workflow_dispatch`) with `publish_release = true` (and an optional custom `release_tag`).
   - Standalone Windows builds are always published with `--prerelease` so `releases/latest` continues to point exclusively at full unified releases.
   - *(Note: until a Windows Authenticode code-signing certificate is configured, Windows SmartScreen shows an unsigned-app prompt on first launch — click **More info -> Run anyway**.)*

4. **Continuous Mac -> Windows parity CI:**
   - Every push and PR to `main` touching `Sources/**`, `windows/**`, `Scripts/**`, `Package.swift`, or `parity/**` runs [`.github/workflows/mac-windows-parity.yml`](.github/workflows/mac-windows-parity.yml) on `ubuntu-latest` (<30 seconds) to enforce version lockstep, Swift portability, 20-theme & Bridge RPC parity, Windows UI copy hygiene, and flag any macOS UI changes missing corresponding `windows/` updates.

## The Sparkle update key

Updates are additionally verified by an EdDSA signature. The private key is in the login Keychain under the account `woozy-mail`; its public half is in `Scripts/package-app.sh` as `SUPublicEDKey`.

- Never put the private key in the repo or a file.
- Keep a backup once in a password manager:
  `.build/artifacts/sparkle/Sparkle/bin/generate_keys --account woozy-mail -x <file>`, then delete the file.
