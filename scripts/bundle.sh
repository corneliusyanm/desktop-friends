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
# Only the app's own data: pet definitions and converted models.
rsync -a --delete --exclude '.DS_Store' "$ROOT/Resources/" "$APP/Contents/Resources/"

# Local development signing only ("-" = ad-hoc). No notarization.
codesign --force --sign - "$APP" >/dev/null
echo "built $APP ($CONFIG)"
