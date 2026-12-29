#!/bin/bash
set -euo pipefail
export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="${EASYBOT_APP_DIR:-$HOME/Applications/EasyBot.app}"

echo "=== 1. Building easybot-core (Rust release staticlib) ==="
cd "$SRC_DIR/easybot-core"
cargo build --release

echo "=== 2. Compiling EasyBot (Swift -O + libeasybot_core.a) ==="
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$SRC_DIR/macos/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$SRC_DIR/characters/ghost.svg" "$APP_DIR/Contents/Resources/ghost.svg"

swiftc -module-cache-path "$SRC_DIR/easybot-core/target/swift-module-cache" -O -whole-module-optimization \
  -import-objc-header "$SRC_DIR/macos/EasyBot-Bridging-Header.h" \
  -I "$SRC_DIR/easybot-core/include" \
  -L "$SRC_DIR/easybot-core/target/release" \
  -leasybot_core \
  -Xlinker -dead_strip \
  -framework ScreenCaptureKit -framework AppKit -framework QuartzCore -framework UniformTypeIdentifiers -framework ApplicationServices -framework LocalAuthentication \
  "$SRC_DIR/macos/Models.swift" \
  "$SRC_DIR/macos/RigRenderer.swift" \
  "$SRC_DIR/macos/VaultManager.swift" \
  "$SRC_DIR/macos/PermissionsWindowController.swift" \
  "$SRC_DIR/macos/VaultOverlayController.swift" \
  "$SRC_DIR/macos/ShotFXWindow.swift" \
  "$SRC_DIR/macos/QuickPanelController.swift" \
  "$SRC_DIR/macos/SettingsWindowController.swift" \
  "$SRC_DIR/macos/BotPanelController.swift" \
  "$SRC_DIR/macos/AppDelegate.swift" \
  "$SRC_DIR/macos/main.swift" \
  -o "$APP_DIR/Contents/MacOS/EasyBot"

strip -x "$APP_DIR/Contents/MacOS/EasyBot" 2>/dev/null || true
# Stable local signing identity so macOS Accessibility/Screen Recording grants survive rebuilds.
SIGN_KC="$HOME/.easybot-signing/easybot-signing.keychain-db"
if [ -f "$SIGN_KC" ] && security find-identity -p codesigning "$SIGN_KC" 2>/dev/null | grep -q "EasyBot Local Signing"; then
  if [ -n "${EASYBOT_SIGNING_PASSWORD:-}" ]; then
    security unlock-keychain -p "$EASYBOT_SIGNING_PASSWORD" "$SIGN_KC" 2>/dev/null || true
  fi
  codesign --force --deep --keychain "$SIGN_KC" --sign "EasyBot Local Signing" "$APP_DIR"
  echo "Signed with stable identity: EasyBot Local Signing"
else
  codesign --force --deep --sign - "$APP_DIR" 2>/dev/null || true
  echo "Signed ad-hoc (stable identity unavailable)"
fi
ls -lh "$APP_DIR/Contents/MacOS/EasyBot"
echo "=== Build complete: $APP_DIR ==="
