#!/bin/bash
# Builds MicPause.app (arm64, ad hoc signed) into a staging directory and validates it.
# Usage: scripts/build.sh [output-dir]      default: <project>/build
# Prints the path of the finished bundle on the last line.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-$ROOT/build}"
APP="$OUT/MicPause.app"
BUNDLE_ID="local.micpause.menubar"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "Compiling…"
xcrun swiftc -O -swift-version 5 -target arm64-apple-macos14.2 \
  $(find "$ROOT/Sources" -name '*.swift' | sort) \
  -o "$APP/Contents/MacOS/MicPause"

cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

echo "Signing (ad hoc, identifier $BUNDLE_ID)…"
codesign --force --sign - --identifier "$BUNDLE_ID" "$APP"

echo "Validating…"
plutil -lint "$APP/Contents/Info.plist" >/dev/null
[[ "$(plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist")" == "$BUNDLE_ID" ]]
[[ "$(plutil -extract CFBundleExecutable raw "$APP/Contents/Info.plist")" == "MicPause" ]]
[[ "$(plutil -extract LSUIElement raw "$APP/Contents/Info.plist")" == "true" ]]
[[ "$(plutil -extract LSMinimumSystemVersion raw "$APP/Contents/Info.plist")" == "14.2" ]]
[[ "$(plutil -extract CFBundleIconFile raw "$APP/Contents/Info.plist")" == "AppIcon" ]]
plutil -extract NSAppleEventsUsageDescription raw "$APP/Contents/Info.plist" >/dev/null
[[ -s "$APP/Contents/Resources/AppIcon.icns" ]]
codesign --verify --strict "$APP"
lipo -archs "$APP/Contents/MacOS/MicPause" | grep -qx arm64
# No entitlements, no network client code expected.
if codesign -d --entitlements - "$APP" 2>&1 | grep -q '<key>'; then echo "unexpected entitlements" >&2; exit 1; fi

echo "$APP"
