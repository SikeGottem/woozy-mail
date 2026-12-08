#!/bin/bash
# Builds a release "Woozy Mail.app" (a normal Dock app with Sparkle embedded for updates and the to-do bar, Woozy Todo.app, as a helper in Contents/Helpers; ad-hoc signed, with the icon from Assets/AppIcon.icns) into dist/. Does not install, open or launch anything.
# WOOZY_MAIL_DIST builds the bundle somewhere else; WOOZY_MAIL_SCRATCH uses another build folder (e.g. while others build in .build).
# The version comes from Scripts/version.sh; WOOZY_MAIL_VERSION and WOOZY_MAIL_BUILD override it for one build.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/Scripts/version.sh"
VERSION="${WOOZY_MAIL_VERSION:-$VERSION}"
BUILD="${WOOZY_MAIL_BUILD:-$BUILD}"
# Updates are trusted by this key's signature, not by Apple: the private half is in the owner's login Keychain (account woozy-mail).
PUBLIC_KEY="6egZ6NyUhHvhnqjRj556IVcABRLG20VOWLhl7y51Qoo="
FEED="https://github.com/SikeGottem/woozy-mail/releases/latest/download/appcast.xml"
APP="${WOOZY_MAIL_DIST:-$ROOT/dist}/Woozy Mail.app"
SCRATCH=()
if [[ -n "${WOOZY_MAIL_SCRATCH:-}" ]]; then SCRATCH=(--scratch-path "$WOOZY_MAIL_SCRATCH"); fi

cd "$ROOT"
swift build -c release --product WoozyMail ${SCRATCH[@]+"${SCRATCH[@]}"}
swift build -c release --product WoozyTodo ${SCRATCH[@]+"${SCRATCH[@]}"}
BIN_DIR="$(swift build -c release --show-bin-path ${SCRATCH[@]+"${SCRATCH[@]}"})"
BIN="$BIN_DIR/WoozyMail"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN" "$APP/Contents/MacOS/WoozyMail"

# Sparkle goes in Contents/Frameworks. ditto keeps the framework's symlinks, which signing needs.
ditto "$BIN_DIR/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
if ! otool -l "$APP/Contents/MacOS/WoozyMail" | grep -q "@executable_path/../Frameworks"; then
    install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/WoozyMail"
fi

# The icon is drawn by Scripts/make-icon.swift and checked in as Assets/AppIcon.icns (its header says how to regenerate it).
cp "$ROOT/Assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleExecutable</key><string>WoozyMail</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>com.woozy.mail</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>Woozy Mail</string>
    <key>CFBundleDisplayName</key><string>Woozy Mail</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>SUFeedURL</key><string>$FEED</string>
    <key>SUPublicEDKey</key><string>$PUBLIC_KEY</string>
    <key>SUEnableAutomaticChecks</key><true/>
    <key>SUScheduledCheckInterval</key><integer>3600</integer>
</dict>
</plist>
PLIST

plutil -lint "$APP/Contents/Info.plist"

# The to-do bar: Woozy Todo's floating panel, a menu-bar-only helper that Mail starts as it opens (see TodoBarLauncher.swift). It has its
# own bundle id, so its preferences and its single-copy lock are its own, and it carries Mail's version so an update can tell it apart.
HELPER="$APP/Contents/Helpers/Woozy Todo.app"
mkdir -p "$HELPER/Contents/MacOS" "$HELPER/Contents/Resources"
cp "$BIN_DIR/WoozyTodo" "$HELPER/Contents/MacOS/WoozyTodo"
# Its icon shows in Login Items and privacy prompts. Drawn here so there is no binary asset to keep in step.
ICONSET="$(mktemp -d)/AppIcon.iconset"
swift "$ROOT/Scripts/make-todo-icon.swift" "$ICONSET"
iconutil -c icns "$ICONSET" -o "$HELPER/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$ICONSET")"
cat > "$HELPER/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleExecutable</key><string>WoozyTodo</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>com.woozy.todo-panel</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>Woozy Todo</string>
    <key>CFBundleDisplayName</key><string>Woozy Todo</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
plutil -lint "$HELPER/Contents/Info.plist"

# Ad-hoc signing, inside out: Sparkle's helpers, then the framework, then the to-do bar, then the app. No --deep, which would sign them wrongly.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
codesign --force --sign - "$SPARKLE/Versions/B/XPCServices/Installer.xpc"
codesign --force --sign - --preserve-metadata=entitlements "$SPARKLE/Versions/B/XPCServices/Downloader.xpc"
codesign --force --sign - "$SPARKLE/Versions/B/Autoupdate"
codesign --force --sign - "$SPARKLE/Versions/B/Updater.app"
codesign --force --sign - "$SPARKLE"
codesign --force --sign - "$HELPER"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
echo "Built: $APP ($VERSION, build $BUILD)"
