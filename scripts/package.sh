#!/bin/bash
# Builds the app and packages it as a DMG and a ZIP with checksums in dist/.
set -euo pipefail
cd "$(dirname "$0")/.."

scripts/build-app.sh
VERSION="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

ditto build/NotchClip.app "$STAGE/NotchClip.app"
cp LICENSE "$STAGE/LICENSE.txt"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname NotchClip -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "dist/NotchClip-$VERSION.dmg"
rm -f "dist/NotchClip-$VERSION.zip"
ditto -c -k --norsrc --keepParent build/NotchClip.app "dist/NotchClip-$VERSION.zip"
(cd dist && shasum -a 256 "NotchClip-$VERSION.dmg" "NotchClip-$VERSION.zip" > SHA256SUMS.txt)
