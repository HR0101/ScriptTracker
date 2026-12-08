#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

SWIFT_FLAGS=(--disable-sandbox)
if [ ! -w "${HOME}/Library/Caches" ]; then
  SWIFT_FLAGS+=(--cache-path /tmp/swiftpm-cache --config-path /tmp/swiftpm-config --security-path /tmp/swiftpm-security)
fi

echo "Building ScriptTracker (release)..."
swift build -c release "${SWIFT_FLAGS[@]}"

BIN_PATH="$(swift build -c release "${SWIFT_FLAGS[@]}" --show-bin-path)/ScriptTracker"
APP_BUNDLE="$ROOT_DIR/build/ScriptTracker.app"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/ScriptTracker"
chmod +x "$APP_BUNDLE/Contents/MacOS/ScriptTracker"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"

if [ -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
  cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi

echo "Signing ScriptTracker.app (ad-hoc)..."
codesign --force --sign - --identifier com.rhara.ScriptTracker "$APP_BUNDLE"

echo "Done! Launch with: open \"$APP_BUNDLE\""
