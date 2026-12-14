#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Ethanyen-nthu
# Packages build/LyricBar.app into a .dmg and a .zip (macOS only).
# Usage: scripts/make-dmg.sh [version]
set -euo pipefail

cd "$(dirname "$0")/.."

VERSION="${1:-${VERSION:-0.0.0}}"
VERSION="${VERSION#v}"
APP="build/LyricBar.app"
[ -d "$APP" ] || { echo "Run scripts/build-app.sh first" >&2; exit 1; }

STAGE="build/dmg"
rm -rf "$STAGE"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

hdiutil create -volname "LyricBar" -srcfolder "$STAGE" -ov -format UDZO "build/LyricBar-${VERSION}.dmg"
ditto -c -k --keepParent "$APP" "build/LyricBar-${VERSION}.zip"
rm -rf "$STAGE"

echo "Created build/LyricBar-${VERSION}.dmg and build/LyricBar-${VERSION}.zip"
