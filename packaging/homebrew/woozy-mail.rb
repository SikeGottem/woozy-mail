# Homebrew Cask template for installing signed and notarized macOS releases of Woozy Mail.
# Copy into a SikeGottem/homebrew-tap repository under Casks/woozy-mail.rb and update
# `version` + `sha256` from the snippet printed by Scripts/release.sh.
# NOTE: Advertise `brew install --cask` publicly only once Developer ID signing + Apple
# notarization are active so installation succeeds cleanly without `--no-quarantine`.
cask "woozy-mail" do
  version "0.14.3"
  sha256 "REPLACE_WITH_SIGNED_RELEASE_DMG_SHA256"

  url "https://github.com/SikeGottem/woozy-mail/releases/download/v#{version}/Woozy-Mail-#{version}.dmg"
  name "Woozy Mail"
  desc "Calm native macOS mail, calendar, and task client"
  homepage "https://github.com/SikeGottem/woozy-mail"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on arch: :arm64
  # Matches LSMinimumSystemVersion = 26.0 (macOS 26 Tahoe) in Woozy Mail.app.
  depends_on macos: ">= :tahoe"

  app "Woozy Mail.app"

  uninstall quit: [
    "com.woozy.mail",
    "com.woozy.todo-panel",
  ]

  # Intentionally excludes ~/.openclaw/workspace/woozy.db because it is shared
  # with the standalone Woozy Todo app.
  zap trash: [
    "~/.woozy-mail",
    "~/Library/Preferences/com.woozy.mail.plist",
    "~/Library/Preferences/com.woozy.todo-panel.plist",
    "~/Library/Caches/com.woozy.mail",
    "~/Library/HTTPStorages/com.woozy.mail",
  ]
end
