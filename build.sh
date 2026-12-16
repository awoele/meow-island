#!/bin/zsh
# Local native build. The destination is replaced only after compilation and signature verification.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
DEST="${MEOW_APP_OUTPUT:-$ROOT/build/喵岛.app}"
[[ "$DEST" == *.app ]] || { echo "Output must be an .app bundle" >&2; exit 1; }
APP="$DEST.building-$$.app"
CACHE="${MEOW_MODULE_CACHE:-${TMPDIR:-/tmp}/meowisland-module-cache}"
IDENTITY="${MEOW_SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" && -f "$ROOT/.signing-identity" ]]; then IDENTITY="$(cat "$ROOT/.signing-identity")"; fi
IDENTITY="${IDENTITY:--}"
export CLANG_MODULE_CACHE_PATH="$CACHE"
trap 'rm -rf "$APP"' EXIT
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$CACHE" "$(dirname "$DEST")"
swiftc -swift-version 5 "${MEOW_SWIFT_OPT:--O}" -parse-as-library -target arm64-apple-macos14.0 \
  -module-cache-path "$CACHE" \
  -framework AppKit -framework SwiftUI -framework Vision -framework ServiceManagement \
  -framework CoreImage -framework ImageIO -framework IOKit -framework CoreAudio \
  -framework AudioToolbox -framework EventKit -framework AVFoundation -framework Speech \
  -framework ApplicationServices -framework CryptoKit \
  -o "$APP/Contents/MacOS/MeowIsland" "$ROOT"/Sources/*.swift
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
ditto "$ROOT/Resources/Characters" "$APP/Contents/Resources/Characters"
codesign --force --sign "$IDENTITY" --timestamp=none "$APP"
codesign --verify --deep --strict "$APP"
rm -rf "$DEST"
mv "$APP" "$DEST"
echo "Built and verified: $DEST"
