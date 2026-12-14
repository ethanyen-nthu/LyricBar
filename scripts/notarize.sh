#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Ethanyen-nthu
# Sends build/LyricBar.app to Apple's notary service and staples the approval to it, so it
# opens without a warning, even offline. The app must already be signed with a Developer ID
# certificate (scripts/build-app.sh with SIGN_IDENTITY set). macOS only.
# Needs APPLE_ID, APPLE_TEAM_ID and APPLE_APP_PASSWORD in the environment. See docs/SIGNING.md.
set -euo pipefail

cd "$(dirname "$0")/.."

APP="build/LyricBar.app"
ZIP="build/notarize.zip"
[ -d "$APP" ] || { echo "Run scripts/build-app.sh first" >&2; exit 1; }
: "${APPLE_ID:?APPLE_ID is not set}"
: "${APPLE_TEAM_ID:?APPLE_TEAM_ID is not set}"
: "${APPLE_APP_PASSWORD:?APPLE_APP_PASSWORD is not set}"

ditto -c -k --keepParent "$APP" "$ZIP"

# notarytool can exit 0 even when Apple rejects the app, so read the verdict itself.
RESULT="$(xcrun notarytool submit "$ZIP" \
  --apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" --password "$APPLE_APP_PASSWORD" \
  --wait 2>&1)" || true
echo "$RESULT"
rm -f "$ZIP"

if ! echo "$RESULT" | grep -q "status: Accepted"; then
  echo "Apple did not accept the app. Run 'xcrun notarytool log <submission id>' for the reason." >&2
  exit 1
fi

xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl --assess --type execute --verbose "$APP"
echo "Notarized $APP"
