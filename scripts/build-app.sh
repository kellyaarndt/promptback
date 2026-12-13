#!/bin/bash
# Builds PromptBack.app from source. Needs only the Xcode Command Line Tools.
#
#   scripts/build-app.sh            build to build/PromptBack.app
#   scripts/build-app.sh --install  also copy to /Applications and open it
#
# Signing: by default the app is signed ad hoc, which macOS treats as a new app on every
# rebuild, so you re-grant Accessibility each time. To avoid that, set
# PROMPTBACK_SIGN_IDENTITY to a code-signing identity in your keychain (an "Apple
# Development" cert from a free Apple ID in Xcode works). See README.
set -euo pipefail

cd "$(dirname "$0")/.."
VERSION="$(cat VERSION 2>/dev/null || echo 0.1.0)"
APP="build/PromptBack.app"

swift build -c release --product PromptBack 2>&1 | grep -vE "XCTest|PlatformPath|xcrun: error" || true
BIN="$(swift build -c release --product PromptBack --show-bin-path 2>/dev/null)/PromptBack"
[ -x "$BIN" ] || { echo "Build failed: $BIN not found" >&2; exit 1; }

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/PromptBack"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>PromptBack</string>
  <key>CFBundleDisplayName</key><string>PromptBack</string>
  <key>CFBundleIdentifier</key><string>app.promptback.PromptBack</string>
  <key>CFBundleExecutable</key><string>PromptBack</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>PromptBack brings the Terminal tab running a Claude Code session to the front when you press Play.</string>
</dict>
</plist>
PLIST

IDENTITY="${PROMPTBACK_SIGN_IDENTITY:--}"
codesign --force --deep --sign "$IDENTITY" "$APP" >/dev/null
echo "Built $APP (signed with: ${IDENTITY/-/ad hoc})"

if [ "${1:-}" = "--install" ]; then
  DEST="/Applications"
  [ -w "$DEST" ] || DEST="$HOME/Applications" # fall back when /Applications isn't writable
  mkdir -p "$DEST"
  pkill -x PromptBack 2>/dev/null || true
  rm -rf "$DEST/PromptBack.app"
  cp -R "$APP" "$DEST/"
  open "$DEST/PromptBack.app"
  echo "Installed to $DEST/PromptBack.app and opened it."
fi
