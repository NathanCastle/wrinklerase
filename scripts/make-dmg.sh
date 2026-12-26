#!/bin/bash
# Builds the notarized DMG and the Sparkle feed for a release. See RELEASING.md.
#   scripts/make-dmg.sh          signed and notarized; updates docs/appcast.xml
#   scripts/make-dmg.sh --local  ad hoc signed, for trying the DMG on this Mac
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/common.sh

out=.build/release
dmg=$out/Wrinklerase.dmg
profile=${NOTARY_PROFILE:-wrinklerase}

case "${1:-}" in
  --local) local_only=1 ;;
  "") local_only= ;;
  *) fail "unknown option $1" ;;
esac

if [ -n "$local_only" ]; then
  rm -rf "$out"
  mkdir -p "$out"
  # Without injected base entitlements, the app isn't left open to debuggers.
  xcodebuild -project Wrinklerase.xcodeproj -scheme Wrinklerase -configuration Release \
    -derivedDataPath .build/xcode -destination 'platform=macOS,arch=arm64' -quiet \
    CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build
  app=.build/xcode/Build/Products/Release/Wrinklerase.app
else
  find_team
  # Fail now rather than after the build.
  xcrun notarytool history --keychain-profile "$profile" >/dev/null ||
    fail "notarytool can't use the saved credentials \"$profile\". See RELEASING.md."
  archive_and_export Wrinklerase .build/xcode developer-id "$out"
  app=$out/export/Wrinklerase.app
fi

version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
notes=release-notes/$version.md
[ -n "$local_only" ] || [ -f "$notes" ] || fail "write $notes first"
codesign --verify --deep --strict "$app"

staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT
ditto "$app" "$staging/Wrinklerase.app"
ln -s /Applications "$staging/Applications"
hdiutil create -quiet -ov -volname Wrinklerase -srcfolder "$staging" -format UDZO "$dmg"

if [ -n "$local_only" ]; then
  echo "$dmg (ad hoc signed: don't release this one)"
  exit
fi

codesign --sign "$identity" --timestamp "$dmg"
result=$(xcrun notarytool submit "$dmg" --keychain-profile "$profile" --wait --output-format json)
if [ "$(plutil -extract status raw - <<<"$result")" != Accepted ]; then
  xcrun notarytool log "$(plutil -extract id raw - <<<"$result")" --keychain-profile "$profile" >&2 || true
  fail "Apple rejected the DMG"
fi
xcrun stapler staple "$dmg"
spctl --assess --type open --context context:primary-signature --verbose "$dmg"
spctl --assess --type execute --verbose "$app"

# After stapling, because the feed records the final file's size and signature.
updates=$out/updates
mkdir "$updates"
cp "$dmg" "$updates/"
cp "$notes" "$updates/Wrinklerase.md"
"$packages/artifacts/sparkle/Sparkle/bin/generate_appcast" --embed-release-notes \
  --download-url-prefix "https://github.com/NathanCastle/wrinklerase/releases/download/v$version/" \
  --link https://nathancastle.github.io/wrinklerase/ "$updates"
grep -q 'sparkle:edSignature' "$updates/appcast.xml" || fail "the feed isn't signed"
cp "$updates/appcast.xml" docs/appcast.xml

echo "Built $dmg and docs/appcast.xml. Publish the release before pushing the feed:"
echo "  gh release create v$version $dmg --title 'Wrinklerase $version' --notes-file $notes"
