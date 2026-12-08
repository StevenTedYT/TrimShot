#!/usr/bin/env bash
# Builds TrimShot.app from the Swift package and signs it.
# A stable signing identity keeps the Screen Recording permission across rebuilds.
set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME="TrimShot"
CONFIG="${CONFIG:-release}"
OUT_DIR="build"
APP="$OUT_DIR/$APP_NAME.app"

swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
cp Resources/Info.plist "$APP/Contents/Info.plist"
for catalog in Resources/*.xcstrings; do
  xcrun xcstringstool compile "$catalog" --output-directory "$APP/Contents/Resources"
done
# App icon: compile the Icon Composer document (Liquid Glass layers + dark, clear and tinted variants)
# into Assets.car, plus AppIcon.icns for older systems. Info.plist already names it (CFBundleIconName).
if [ -d Resources/AppIcon.icon ]; then
  xcrun actool Resources/AppIcon.icon --compile "$APP/Contents/Resources" --app-icon AppIcon \
    --platform macosx --minimum-deployment-target 26.0 \
    --output-partial-info-plist "$OUT_DIR/AppIcon-partial.plist" >/dev/null
fi

IDENTITY="${SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
  IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
    | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')"
fi

if [ -n "$IDENTITY" ]; then
  codesign --force --sign "$IDENTITY" "$APP"
  echo "Signed with: $IDENTITY"
else
  codesign --force --sign - "$APP"
  echo "Signed ad-hoc (Screen Recording permission may be asked again after each rebuild)"
fi

echo "Built $APP"
