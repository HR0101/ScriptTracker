#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

SWIFT_FLAGS=(--disable-sandbox)
if [ ! -w "${HOME}/Library/Caches" ]; then
  SWIFT_FLAGS+=(--cache-path /tmp/swiftpm-cache --config-path /tmp/swiftpm-config --security-path /tmp/swiftpm-security)
fi

APP_VERSION="${APP_VERSION:-}"
BUILD_NUMBER="${BUILD_NUMBER:-}"
COMMIT_SHA="${COMMIT_SHA:-$(git rev-parse --short=7 HEAD 2>/dev/null || echo "dev")}"
SIGNING_IDENTITY="${SIGNING_IDENTITY:-}"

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

PLIST_PATH="$APP_BUNDLE/Contents/Info.plist"
if [ -n "$APP_VERSION" ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $APP_VERSION" "$PLIST_PATH"
fi
if [ -n "$BUILD_NUMBER" ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$PLIST_PATH"
fi
if /usr/libexec/PlistBuddy -c "Print :ScriptTrackerCommitSHA" "$PLIST_PATH" >/dev/null 2>&1; then
  /usr/libexec/PlistBuddy -c "Set :ScriptTrackerCommitSHA $COMMIT_SHA" "$PLIST_PATH"
else
  /usr/libexec/PlistBuddy -c "Add :ScriptTrackerCommitSHA string $COMMIT_SHA" "$PLIST_PATH"
fi

plutil -lint "$PLIST_PATH"

if [ -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
  cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi

if [ -n "$SIGNING_IDENTITY" ]; then
  echo "Signing ScriptTracker.app with Developer ID ($SIGNING_IDENTITY)..."
  codesign --force --options runtime --timestamp --sign "$SIGNING_IDENTITY" --identifier com.rhara.ScriptTracker "$APP_BUNDLE"
else
  echo "Signing ScriptTracker.app (ad-hoc)..."
  codesign --force --sign - --identifier com.rhara.ScriptTracker "$APP_BUNDLE"
fi

codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

echo "Done! Launch with: open \"$APP_BUNDLE\""
