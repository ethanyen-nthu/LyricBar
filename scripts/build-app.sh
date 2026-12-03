#!/usr/bin/env bash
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

# App icon: Resources/AppIcon.png (1024x1024) -> AppIcon.icns
ICONSET="build/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z "$((size * 2))" "$((size * 2))" Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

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
