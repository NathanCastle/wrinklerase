#!/bin/bash
# Builds Wrinklerase in Release and packages it as .build/Wrinklerase.dmg.
set -euo pipefail
cd "$(dirname "$0")/.."

# Without injected base entitlements, the app isn't left open to debuggers.
xcodebuild -project Wrinklerase.xcodeproj -scheme Wrinklerase -configuration Release \
  -derivedDataPath .build/xcode -destination 'platform=macOS,arch=arm64' -quiet \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build

staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT
ditto .build/xcode/Build/Products/Release/Wrinklerase.app "$staging/Wrinklerase.app"
ln -s /Applications "$staging/Applications"
codesign --verify --deep --strict "$staging/Wrinklerase.app"
hdiutil create -quiet -ov -volname Wrinklerase -srcfolder "$staging" -format UDZO .build/Wrinklerase.dmg
echo ".build/Wrinklerase.dmg"
