#!/bin/bash
# Builds PromptBack.app from source. Needs only the Xcode Command Line Tools.
#
#   scripts/build-app.sh            build to build/PromptBack.app
#   scripts/build-app.sh --install  also copy to /Applications and open it
#
# Signing: if your keychain has an "Apple Development" certificate (free with an Apple ID
# in Xcode), the app is signed with it, so macOS keeps its Accessibility permission across
# rebuilds. Without one it is signed ad hoc and you re-grant Accessibility after each
# rebuild. Set PROMPTBACK_SIGN_IDENTITY to choose a different identity. See README.
set -euo pipefail

cd "$(dirname "$0")/.."
VERSION="$(cat VERSION 2>/dev/null || echo 0.1.0)"
APP="build/PromptBack.app"

swift build -c release --product PromptBack
BIN="$(swift build -c release --product PromptBack --show-bin-path 2>/dev/null)/PromptBack"
[ -x "$BIN" ] || { echo "Build failed: $BIN not found" >&2; exit 1; }

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/PromptBack"
cp "Resources/PromptBack.icns" "$APP/Contents/Resources/PromptBack.icns"
cp Resources/MenuBarIconTemplate.png Resources/MenuBarIconTemplate@2x.png "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>PromptBack</string>
  <key>CFBundleDisplayName</key><string>PromptBack</string>
  <key>CFBundleIdentifier</key><string>app.promptback.PromptBack</string>
  <key>CFBundleIconFile</key><string>PromptBack.icns</string>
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

IDENTITY="${PROMPTBACK_SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ] && security find-identity -v -p codesigning 2>/dev/null | grep -q "Apple Development"; then
  IDENTITY="Apple Development"
fi
if [ -n "$IDENTITY" ]; then
  codesign --force --deep --sign "$IDENTITY" "$APP" >/dev/null
  echo "Built $APP (signed with: $IDENTITY)"
else
  codesign --force --deep --sign - "$APP" >/dev/null
  echo "Built $APP (signed ad hoc: re-grant Accessibility after installing)"
fi

if [ "${1:-}" = "--install" ]; then
  DEST="/Applications"
  [ -w "$DEST" ] || DEST="$HOME/Applications" # fall back when /Applications isn't writable
  mkdir -p "$DEST"
  pkill -x PromptBack 2>/dev/null || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x PromptBack >/dev/null || break; sleep 0.3; done
  rm -rf "$DEST/PromptBack.app"
  cp -R "$APP" "$DEST/"
  # macOS can briefly refuse to relaunch an app that just quit (error -600), so retry.
  for _ in 1 2 3 4 5; do open "$DEST/PromptBack.app" 2>/dev/null && break; sleep 1; done
  echo "Installed to $DEST/PromptBack.app and opened it."
fi
