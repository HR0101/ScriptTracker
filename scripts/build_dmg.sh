#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP="${1:-$ROOT_DIR/build/ScriptTracker.app}"
OUTPUT="${2:-$ROOT_DIR/build/ScriptTracker.dmg}"
FORMAT="${3:-UDZO}"

if [[ ! -d "$APP" || "${APP##*/}" != ScriptTracker.app ]]; then
  echo "Expected a ScriptTracker.app bundle at $APP." >&2
  exit 1
fi
if [[ "$FORMAT" != UDZO && "$FORMAT" != UDRW ]]; then
  echo "Use UDZO for a compressed image or UDRW for a writable signing image." >&2
  exit 1
fi
if ! command -v dmgbuild >/dev/null; then
  echo "dmgbuild 1.6.7 is required. See the installer build instructions in README.md." >&2
  exit 1
fi

APP="$(cd "$(dirname "$APP")" && pwd)/ScriptTracker.app"
mkdir -p "$(dirname "$OUTPUT")"
dmgbuild -s "$ROOT_DIR/scripts/dmg_settings.py" \
  -D "app=$APP" \
  -D "format=$FORMAT" \
  -D "background=$ROOT_DIR/Resources/ScriptTrackerInstaller.tiff" \
  "ScriptTracker" "$OUTPUT"
