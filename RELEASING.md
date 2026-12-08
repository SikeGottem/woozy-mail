<!-- How the owner publishes a new version of Woozy Mail so installed copies update themselves. -->
# Releasing a new version

Installed copies of Woozy Mail check
`https://github.com/SikeGottem/woozy-mail/releases/latest/download/appcast.xml` once a day. Publishing a GitHub
release with the three files below is what makes them update.

## Each release

1. Pick the next version and build number. The build number is a whole number and must be higher than the last
   release's (0.2.0 was build 2), or nobody is offered the update.

2. Make the files:

   ```sh
   Scripts/release.sh 0.2.1 3
   ```

   This writes the version into `Scripts/version.sh`, builds the app, and puts three files in `dist/`:
   `Woozy-Mail-0.2.1.dmg`, `Woozy-Mail-0.2.1.zip` (what the app downloads) and `appcast.xml` (the feed). It signs the
   zip with the update key in your login Keychain. The first time, macOS asks whether `sign_update` may use the key
   "Private key for signing Sparkle updates": enter your Mac password and click **Always Allow**.

   It publishes nothing.

   The app carries the to-do bar (`Contents/Helpers/Woozy Todo.app`, built by `package-app.sh` at the same version and
   build), so the dmg and the zip include it with no extra step. Installed copies quit the old to-do bar and start the
   new one the first time the updated app opens.

3. Commit the version bump and push it.

4. Run the `gh release create` command the script prints. It attaches the dmg, the zip and `appcast.xml` to a release
   tagged `v0.2.1`. Make it a full release: a draft or a prerelease is not "latest", so the app would not see it.

Copies of the app pick it up at their next daily check, or straight away with **Check for updates…**.

## The update key

Updates are trusted by an EdDSA signature, not by Apple (the app is signed for this Mac only). The private key is in
the login Keychain under the account `woozy-mail`. Its public half is in `Scripts/package-app.sh` as `SUPublicEDKey`.

- Never put the private key in the repo or a file. Releases can only be signed on a Mac whose Keychain holds it.
- If it is lost, installed copies cannot be updated again: everyone would have to download a new version by hand.
  To keep a backup, export it once to somewhere safe (a password manager), never into this folder:
  `.build/artifacts/sparkle/Sparkle/bin/generate_keys --account woozy-mail -x <file>`, then delete the file.

## People on 0.1.0

Version 0.1.0 was made before updates existed, so it never checks. Anyone on it downloads 0.2.0 (or newer) by hand
from the latest release once. Every version after that updates itself.
