#!/bin/bash
# Wraps the SwiftPM binary into build/DesktopFriends.app and signs it for this Mac only.
# Usage: scripts/bundle.sh <debug|release> [extra swift build flags...]
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
CONFIG=${1:-debug}
shift || true

cd "$ROOT"
swift build -c "$CONFIG" "$@"
BIN_DIR=$(swift build -c "$CONFIG" "$@" --show-bin-path)

APP="$ROOT/build/DesktopFriends.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/DesktopFriends" "$APP/Contents/MacOS/DesktopFriends"
cp "$ROOT/Support/Info.plist" "$APP/Contents/Info.plist"
# Only the app's own data: pet definitions and models. The old Quaternius model is no longer used
# by any dog; it stays in the repo for tests only.
rsync -a --delete --exclude '.DS_Store' --exclude 'quaternius-*' "$ROOT/Resources/" "$APP/Contents/Resources/"

# Local development signing only. No notarization.
# If a self-signed certificate named "Desktop Friends Dev" exists in the login keychain, use
# it: macOS then remembers the Automation permission across rebuilds. Otherwise sign ad hoc
# ("-"), which works but makes macOS ask again after every rebuild.
IDENTITY="-"
if security find-identity -p codesigning 2>/dev/null | grep -q '"Desktop Friends Dev"'; then
  IDENTITY="Desktop Friends Dev"
fi
if ! codesign --force --sign "$IDENTITY" "$APP" >/dev/null; then
  echo "could not sign with '$IDENTITY', using ad hoc signing"
  IDENTITY="-"
  codesign --force --sign "$IDENTITY" "$APP" >/dev/null
fi
echo "built $APP ($CONFIG, signed: $IDENTITY)"
