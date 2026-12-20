#!/bin/zsh
# Builds Nexus.app (release) and installs it to /Applications.
# Pass --clean-build-cache to remove SwiftPM build artifacts after installing.
set -euo pipefail
cd "${0:A:h}/.."

if ! xcrun --find swift >/dev/null 2>&1; then
  echo "Swift not found. Install Apple's Command Line Tools (xcode-select --install) or Xcode, then run this again." >&2
  exit 1
fi
if [[ "$(sw_vers -productVersion | cut -d. -f1)" -lt 14 ]]; then
  echo "Nexus needs macOS 14 (Sonoma) or newer." >&2
  exit 1
fi
source scripts/env.sh

swift build -c release
BIN=$(swift build -c release --show-bin-path)

APP=build/Nexus.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Nexus" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"

# macOS puts a second white tile behind the 16/32 px bitmaps in System
# Settings. Let it scale the 64 px representation for these small slots.
ICONSET=build/Nexus.iconset
rm -rf "$ICONSET"; mkdir -p "$ICONSET"
swift scripts/make-icon.swift build/icon-1024.png
sips -z 64 64 build/icon-1024.png --out "$ICONSET/icon_32x32@2x.png" >/dev/null
for s in 128 256 512; do
  sips -z $s $s build/icon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) build/icon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Nexus.icns"

# Sign with the local certificate when there is one (scripts/make-signing-cert.sh), so every
# rebuild keeps one identity and macOS keeps Nexus's permissions (microphone, folders).
if security find-certificate -c "Nexus Local Signing" >/dev/null 2>&1; then
  codesign --force -s "Nexus Local Signing" "$APP"
elif security find-certificate -c "Onyx Local Signing" >/dev/null 2>&1; then
  codesign --force -s "Onyx Local Signing" "$APP"
else
  codesign --force -s - "$APP"
fi
INSTALL_PATH="${NEXUS_INSTALL_PATH:-/Applications/Nexus.app}"
rm -rf "$INSTALL_PATH"
ditto "$APP" "$INSTALL_PATH"
# Leave only the installed copy, so Spotlight and launchers list one Nexus.
rm -rf build
echo "Installed $INSTALL_PATH"

if [[ "${1:-}" == --clean-build-cache ]]; then
  swift package clean
fi

# Pin to the Dock once (skip with NEXUS_NO_DOCK=1); never adds a second icon.
if [[ -z "${NEXUS_NO_DOCK:-}" ]] && ! defaults read com.apple.dock persistent-apps 2>/dev/null | grep -q "file:///Applications/Nexus.app/"; then
  defaults write com.apple.dock persistent-apps -array-add \
    '<dict><key>tile-data</key><dict><key>file-data</key><dict><key>_CFURLString</key><string>file:///Applications/Nexus.app/</string><key>_CFURLStringType</key><integer>15</integer></dict></dict><key>tile-type</key><string>file-tile</string></dict>'
  killall Dock
  echo "Pinned Nexus to the Dock"
fi
