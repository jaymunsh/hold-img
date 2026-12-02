#!/bin/bash
set -euo pipefail

APP_NAME="HoldImg"
CONFIG="${1:-release}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT/build"
APP_DIR="$BUILD_DIR/$APP_NAME.app"

cd "$ROOT"
swift build -c "$CONFIG"

BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
BIN_PATH="$BIN_DIR/$APP_NAME"

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/$APP_NAME"
cp "$ROOT/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
# Preserve .lproj directory structure for localizations.
rsync -a --exclude 'Info.plist' "$ROOT/Resources/" "$APP_DIR/Contents/Resources/"

# Bundle dependency localizations inside Resources so codesign can seal them.
for RESOURCE_BUNDLE in "$BIN_DIR"/*.bundle; do
  [ -d "$RESOURCE_BUNDLE" ] || continue
  cp -R "$RESOURCE_BUNDLE" "$APP_DIR/Contents/Resources/"
done

# Sign with a stable dev identity when available so TCC grants survive rebuilds
# (ad-hoc signatures are cdhash-based and invalidate TCC on every rebuild).
KC="$HOME/.local/share/holdimg-dev/holdimg.keychain-db"
if security find-certificate -c "HoldImg Local Dev" "$KC" >/dev/null 2>&1; then
  # Unlock the dev keychain so codesign doesn't block on a prompt.
  # The password lives in an env var or an untracked local file — never in this repo.
  KPW="${HOLDIMG_KEYCHAIN_PASSWORD:-$(cat "$HOME/.local/share/holdimg-dev/keychain-password" 2>/dev/null)}"
  if [ -n "$KPW" ]; then
    security unlock-keychain -p "$KPW" "$KC" 2>/dev/null || true
  fi
  codesign --force --keychain "$KC" --sign "HoldImg Local Dev" "$APP_DIR"
else
  codesign --force --sign - "$APP_DIR"
fi

codesign --verify --strict "$APP_DIR"

echo "Built $APP_DIR"
