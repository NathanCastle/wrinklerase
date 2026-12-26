# Shared by the release scripts. Sourced from the repository root.
packages=.build/xcode/SourcePackages

fail() { echo "error: $*" >&2; exit 1; }

# Sets `identity` and `team` from the Developer ID certificate in the keychain.
find_team() {
  local line
  line=$(security find-identity -v -p codesigning | grep 'Developer ID Application:' | head -1) ||
    fail "no Developer ID Application certificate in your keychain. See RELEASING.md."
  identity=$(awk '{print $2}' <<<"$line")
  team=$(sed -E 's/.*\(([A-Z0-9]{10})\)".*/\1/' <<<"$line")
}

# archive_and_export <scheme> <derived data> <export method> <output directory>
archive_and_export() {
  local archive="$4/Wrinklerase.xcarchive" options="$4/ExportOptions.plist"
  rm -rf "$4"
  mkdir -p "$4"
  xcodebuild -project Wrinklerase.xcodeproj -scheme "$1" -configuration Release \
    -derivedDataPath "$2" -clonedSourcePackagesDirPath "$packages" \
    -destination 'generic/platform=macOS' -archivePath "$archive" -quiet -allowProvisioningUpdates \
    DEVELOPMENT_TEAM="$team" CODE_SIGN_IDENTITY="Apple Development" archive
  plutil -create xml1 "$options"
  plutil -insert method -string "$3" "$options"
  plutil -insert teamID -string "$team" "$options"
  plutil -insert signingStyle -string automatic "$options"
  plutil -insert destination -string export "$options"
  # Keep the build number from the project, which Sparkle also relies on.
  plutil -insert manageAppVersionAndBuildNumber -bool NO "$options"
  xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$options" \
    -exportPath "$4/export" -allowProvisioningUpdates -quiet
}
