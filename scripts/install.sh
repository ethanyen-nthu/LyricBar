#!/bin/bash
# Installs the latest LyricBar into /Applications and opens it.
#
#   curl -fsSL https://raw.githubusercontent.com/ethanyen-nthu/LyricBar/main/scripts/install.sh | bash
#
# A file downloaded with curl is not marked as "downloaded from the internet", so
# macOS does not show the "could not verify" warning for it. Nothing else is changed:
# the script downloads the release zip from GitHub, unpacks it, copies the app to
# /Applications and starts it. Read it first if you like; it is short.
set -euo pipefail

REPO="ethanyen-nthu/LyricBar"
APP="/Applications/LyricBar.app"

if [ "$(uname -s)" != "Darwin" ]; then
  echo "LyricBar is a macOS app." >&2
  exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

echo "Looking up the latest LyricBar release..."
url="$(curl -fsSL "https://api.github.com/repos/${REPO}/releases/latest" \
  | grep -o '"browser_download_url": *"[^"]*\.zip"' \
  | head -n 1 \
  | sed -E 's/.*"(https[^"]*)"$/\1/')"
if [ -z "$url" ]; then
  echo "Could not find a download. Get it from https://github.com/${REPO}/releases/latest" >&2
  exit 1
fi

echo "Downloading ${url##*/}..."
curl -fL --progress-bar "$url" -o "$work/LyricBar.zip"
ditto -x -k "$work/LyricBar.zip" "$work/unpacked"
if [ ! -d "$work/unpacked/LyricBar.app" ]; then
  echo "The download did not contain LyricBar.app." >&2
  exit 1
fi

# Quit a running copy so it can be replaced.
if pgrep -x LyricBar >/dev/null 2>&1; then
  osascript -e 'tell application "LyricBar" to quit' >/dev/null 2>&1 || pkill -x LyricBar || true
  sleep 1
fi

rm -rf "$APP"
ditto "$work/unpacked/LyricBar.app" "$APP"
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true

echo "Installed $(defaults read "$APP/Contents/Info" CFBundleShortVersionString 2>/dev/null || echo LyricBar) to /Applications."
open "$APP"
