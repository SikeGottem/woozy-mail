<!-- How the owner builds, signs, notarizes, and publishes a new version of Woozy Mail so it opens cleanly on any Mac and updates itself. -->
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

   This writes the version into `Scripts/version.sh`, builds `Woozy Mail.app` and `Woozy Todo.app`, embeds the Google OAuth client into `Info.plist`, signs every nested binary/framework with **Developer ID Application + Hardened Runtime**, notarizes & staples both `Woozy Mail.app` and `Woozy-Mail-0.2.1.dmg` via Apple's Notary Service, creates `Woozy-Mail-0.2.1.zip` (carrying the stapled ticket for Sparkle updates), signs the zip with your Sparkle EdDSA key, and writes `appcast.xml`.

   *(For an unnotarized local test build before installing a Developer ID cert, run `Scripts/release.sh --allow-adhoc 0.2.1 3`.)*

3. Commit the version bump and push it.

4. Run the `gh release create` command the script prints. Make it a full release (not a draft or prerelease) so Sparkle sees it under `releases/latest`.

## The Sparkle update key

Updates are additionally verified by an EdDSA signature. The private key is in the login Keychain under the account `woozy-mail`; its public half is in `Scripts/package-app.sh` as `SUPublicEDKey`.

- Never put the private key in the repo or a file.
- Keep a backup once in a password manager:
  `.build/artifacts/sparkle/Sparkle/bin/generate_keys --account woozy-mail -x <file>`, then delete the file.
