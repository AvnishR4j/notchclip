#!/bin/bash
# Builds NotchClip with Swift Package Manager and wraps it in a signed .app bundle.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP="build/NotchClip.app"

# Universal: Apple silicon and Intel.
swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/NotchClip"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/NotchClip"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [ -f Resources/AppIcon.icns ]; then cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"; fi
cp Resources/MenuBarIconTemplate.pdf "$APP/Contents/Resources/MenuBarIconTemplate.pdf"

# Ad-hoc signature for local runs. Proper signing needs Xcode and a Developer ID.
codesign --force --sign - --entitlements Resources/NotchClip.entitlements "$APP"

echo "Built $ROOT/$APP"
