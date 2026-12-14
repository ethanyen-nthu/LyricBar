#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Ethanyen-nthu
# Installs the latest LyricBar into Applications and opens it.
#
#   curl -fsSL https://raw.githubusercontent.com/ethanyen-nthu/LyricBar/main/scripts/install.sh | bash
#
# A file downloaded with curl is not marked as "downloaded from the internet", so
# macOS does not show the "could not verify" warning for it. Nothing else is changed:
# the script downloads the release zip from GitHub, unpacks it, copies the app to
# /Applications (or ~/Applications if this account can't write there) and starts it.
# Read it first if you like; it is short.
set -euo pipefail

REPO="ethanyen-nthu/LyricBar"

fail() {
  echo "$1" >&2
  exit 1
}

[ "$(uname -s)" = "Darwin" ] || fail "LyricBar is a macOS app."

macos="$(sw_vers -productVersion 2>/dev/null || echo 0)"
if [ "${macos%%.*}" -lt 13 ]; then
  fail "LyricBar needs macOS 13 (Ventura) or newer. This Mac has macOS ${macos}."
fi

# Applications for everyone; the account's own Applications folder if it can't write there.
if [ -w /Applications ]; then
  dest="/Applications"
else
  dest="$HOME/Applications"
  mkdir -p "$dest"
  echo "This account can't write to /Applications, so LyricBar goes in ${dest}."
fi
APP="${dest}/LyricBar.app"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

echo "Looking up the latest LyricBar release..."
# The `|| true`s keep one failed step from ending the script before the helpful message below.
url="$(curl -fsSL "https://api.github.com/repos/${REPO}/releases/latest" 2>/dev/null \
  | grep -o '"browser_download_url": *"[^"]*\.zip"' \
  | head -n 1 \
  | sed -E 's/.*"(https[^"]*)"$/\1/' || true)"
if [ -z "$url" ]; then
  # GitHub's API only answers 60 times an hour per network, so a busy network can be told
  # "no" even though the download is fine. The "latest" page always points at the newest tag.
  tag="$(curl -fsSI "https://github.com/${REPO}/releases/latest" 2>/dev/null \
    | tr -d '\r' \
    | awk 'tolower($1) == "location:" { n = split($2, parts, "/"); last = parts[n] } END { print last }' || true)"
  if [ -n "$tag" ]; then
    url="https://github.com/${REPO}/releases/download/${tag}/LyricBar-${tag#v}.zip"
  fi
fi
[ -n "$url" ] || fail "Could not find a download. Get it from https://github.com/${REPO}/releases/latest"

echo "Downloading ${url##*/}..."
curl -fL --progress-bar "$url" -o "$work/LyricBar.zip" \
  || fail "The download failed. Check your internet connection, then run this again."
ditto -x -k "$work/LyricBar.zip" "$work/unpacked"
[ -d "$work/unpacked/LyricBar.app" ] || fail "The download did not contain LyricBar.app."

# Quit a running copy so it can be replaced.
if pgrep -x LyricBar >/dev/null 2>&1; then
  osascript -e 'tell application "LyricBar" to quit' >/dev/null 2>&1 || pkill -x LyricBar || true
  sleep 1
fi

rm -rf "$APP"
ditto "$work/unpacked/LyricBar.app" "$APP"
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true

echo "Installed $(defaults read "$APP/Contents/Info" CFBundleShortVersionString 2>/dev/null || echo LyricBar) to ${dest}."
open "$APP"
echo "Play a song in Spotify. When macOS asks whether LyricBar may control Spotify, click OK."
