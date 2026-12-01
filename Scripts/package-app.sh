#!/bin/bash
# Builds a release "Woozy Mail.app" (a normal Dock app, ad-hoc signed, with the icon from Assets/AppIcon.icns) into dist/. Does not install, open or launch anything.
# WOOZY_MAIL_DIST builds the bundle somewhere else; WOOZY_MAIL_SCRATCH uses another build folder (e.g. while others build in .build).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${WOOZY_MAIL_DIST:-$ROOT/dist}/Woozy Mail.app"
SCRATCH=()
if [[ -n "${WOOZY_MAIL_SCRATCH:-}" ]]; then SCRATCH=(--scratch-path "$WOOZY_MAIL_SCRATCH"); fi

cd "$ROOT"
swift build -c release --product WoozyMail ${SCRATCH[@]+"${SCRATCH[@]}"}
BIN="$(swift build -c release --show-bin-path ${SCRATCH[@]+"${SCRATCH[@]}"})/WoozyMail"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/WoozyMail"

# The icon is drawn by Scripts/make-icon.swift and checked in as Assets/AppIcon.icns (its header says how to regenerate it).
cp "$ROOT/Assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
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
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP" >/dev/null 2>&1 || echo "warning: ad-hoc codesign failed" >&2
plutil -lint "$APP/Contents/Info.plist"
echo "Built: $APP"
