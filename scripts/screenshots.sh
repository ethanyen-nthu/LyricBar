#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Ethanyen-nthu
# Launches the built app in screenshot mode and renders every settings page and
# overlay theme to PNGs. macOS only; run after scripts/build-app.sh.
# Usage: scripts/screenshots.sh [output-folder]
set -euo pipefail

cd "$(dirname "$0")/.."
OUT="${1:-build/screenshots}"
APP="build/LyricBar.app/Contents/MacOS/LyricBar"

rm -rf "$OUT" "$(dirname "$OUT")/frames"
mkdir -p "$OUT"

"$APP" --screenshots "$OUT" &
PID=$!

# The app quits itself when it has finished; give it up to seven minutes.
for _ in $(seq 1 420); do
  kill -0 "$PID" 2>/dev/null || break
  sleep 1
done
if kill -0 "$PID" 2>/dev/null; then
  echo "App did not finish in time; stopping it."
  kill "$PID" || true
fi

ls -la "$OUT"
