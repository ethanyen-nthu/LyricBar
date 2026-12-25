#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Ethanyen-nthu
# Builds a universal LyricBar.app into ./build (macOS only).
# Usage: scripts/build-app.sh [version]
set -euo pipefail

cd "$(dirname "$0")/.."

VERSION="${1:-${VERSION:-0.0.0}}"
VERSION="${VERSION#v}"
APP="build/LyricBar.app"

swift build -c release --arch arm64 --arch x86_64
BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"

rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN_DIR/LyricBar" "$APP/Contents/MacOS/LyricBar"
sed "s/__VERSION__/${VERSION}/g" Resources/Info.plist > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# The networks that hear when each word is sung (scripts/word-model).
cp Resources/words.model "$APP/Contents/Resources/words.model"
cp Resources/words.sounds "$APP/Contents/Resources/words.sounds"
cp THIRD-PARTY.md "$APP/Contents/Resources/THIRD-PARTY.md"

# App icon: Resources/AppIcon.png (1024x1024) -> AppIcon.icns
ICONSET="build/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z "$((size * 2))" "$((size * 2))" Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

# The icon for macOS 26 and later: Resources/AppIcon.icon -> Assets.car. From macOS 26 an app
# without it has its icon put inside a grey plate by the system, and then it no longer looks like
# the logo in the app. Compiling it needs Xcode 26's actool; with an older Xcode, or if actool
# refuses it for any reason, this is skipped and the app keeps the .icns above, which is what
# macOS 25 and earlier show anyway. Nothing here may stop the build.
build_tahoe_icon() {
  [ -d Resources/AppIcon.icon ] || return 1
  local dev="" candidate
  for candidate in $(ls -d /Applications/Xcode_26*.app /Applications/Xcode.app 2>/dev/null | sort -r); do
    if DEVELOPER_DIR="$candidate/Contents/Developer" xcrun --find actool >/dev/null 2>&1 &&
       [ "$(DEVELOPER_DIR="$candidate/Contents/Developer" xcodebuild -version 2>/dev/null | sed -n '1s/[^0-9]*\([0-9]*\).*/\1/p')" -ge 26 ] 2>/dev/null; then
      dev="$candidate/Contents/Developer"
      break
    fi
  done
  [ -n "$dev" ] || { echo "icon: no Xcode 26 here, keeping the .icns only"; return 1; }
  local out="build/icon-out" target attempt
  # actool is not always ready the first time on a fresh build machine, so it is tried a few
  # times, and whatever it says is kept (without the dyld noise) for the build log.
  DEVELOPER_DIR="$dev" xcrun simctl list devices >/dev/null 2>&1 || true
  for attempt in 1 2 3 4 5 6 7 8 9 10 11 12; do
    for target in 26.0 13.0; do
      rm -rf "$out"; mkdir -p "$out"
      # On some build machines actool finishes its work and then exits with an error status (the
      # log is only dyld noise), so what counts is what it made: an Assets.car that holds icon images.
      DEVELOPER_DIR="$dev" xcrun actool Resources/AppIcon.icon --compile "$out" \
           --output-format human-readable-text --notices --warnings --errors \
           --output-partial-info-plist "$out/partial.plist" \
           --app-icon AppIcon --include-all-app-icons --enable-on-demand-resources NO \
           --development-region en --target-device mac \
           --minimum-deployment-target "$target" --platform macosx >"$out/actool.log" 2>&1 && local status=0 || local status=$?
      if [ -s "$out/Assets.car" ] &&
         [ "$(xcrun assetutil --info "$out/Assets.car" 2>/dev/null | grep -c '"AssetType" : "Icon Image"')" -ge 5 ]; then
        cp "$out/Assets.car" "$APP/Contents/Resources/Assets.car"
        /usr/libexec/PlistBuddy -c "Add :CFBundleIconName string AppIcon" "$APP/Contents/Info.plist" 2>/dev/null ||
          /usr/libexec/PlistBuddy -c "Set :CFBundleIconName AppIcon" "$APP/Contents/Info.plist"
        echo "icon: macOS 26 icon compiled (deployment target $target, attempt $attempt)"
        xcrun assetutil --info "$APP/Contents/Resources/Assets.car" 2>/dev/null | grep -E '"(Name|AssetType|Icon)' | sort | uniq -c | head -12 || true
        return 0
      fi
      echo "icon: actool did not accept the icon (attempt $attempt, target $target, exit $status, log $(wc -l <"$out/actool.log" | tr -d ' ') lines):"
      grep -v '^dyld' "$out/actool.log" | sed -n '1,14p' || true
      tail -n 2 "$out/actool.log" | cut -c1-200 || true
      ls "$out" 2>/dev/null | tr '\n' ' ' || true
    done
    sleep 5
  done
  return 1
}
build_tahoe_icon || echo "icon: the macOS 26 icon was not built; the .icns is used"
rm -rf build/icon-out

# Signing. Without SIGN_IDENTITY this is an ad-hoc signature: enough for the app to run and
# to receive the Automation permission prompt, but not notarized, so macOS warns on first
# launch. With SIGN_IDENTITY set to a "Developer ID Application: ..." certificate, the app is
# signed for notarization (hardened runtime and a secure timestamp). See docs/SIGNING.md.
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
if [ "$SIGN_IDENTITY" = "-" ]; then
  # An ad-hoc signature's usual designated requirement names this exact build, so macOS
  # treats every update as a different app and asks for the Automation permission (and
  # forgets the one it was given) again. Naming the bundle identifier instead lets the
  # permission carry over from one version to the next.
  codesign --force --deep --sign - \
    -r='designated => identifier "io.github.ethanyen-nthu.LyricBar"' "$APP"
  codesign --verify --strict --verbose=2 "$APP"
else
  codesign --force --options runtime --timestamp \
    --entitlements Resources/LyricBar.entitlements --sign "$SIGN_IDENTITY" "$APP"
  codesign --verify --strict --verbose=2 "$APP"
fi

echo "Built $APP (version $VERSION)"
