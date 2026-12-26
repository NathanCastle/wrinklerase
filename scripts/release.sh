#!/bin/bash
# Releases the direct download. See RELEASING.md.
#   scripts/release.sh check    report anything that would block a release
#   scripts/release.sh build    test, then build the notarized DMG; publishes nothing
#   scripts/release.sh publish  publish the DMG that `build` made, then the update feed
# `publish` can be run again if it stops partway.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/common.sh

repo=NathanCastle/wrinklerase
site=https://nathancastle.github.io/wrinklerase
out=.build/release
dmg=$out/Wrinklerase.dmg
feed=docs/appcast.xml
built_commit=$out/commit
sign_update=$packages/artifacts/sparkle/Sparkle/bin/sign_update

# The project's value for a build setting, which every configuration must agree on.
setting() {
  local values
  values=$(sed -n "s/^[[:space:]]*$1 = \(.*\);/\1/p" Wrinklerase.xcodeproj/project.pbxproj | sort -u)
  [ "$(wc -l <<<"$values")" -eq 1 ] && [ -n "$values" ] || fail "$1 isn't the same everywhere in the project"
  echo "$values"
}

# feed_value <feed file> <element>
feed_value() { sed -n "s/.*<sparkle:$2>\(.*\)<\/sparkle:$2>.*/\1/p" "$1" | head -1; }

# Uncommitted changes, other than the feed, which `build` writes and `publish` commits.
changes() { git status --porcelain -- . ":!$feed"; }

version=$(setting MARKETING_VERSION)
build=$(setting CURRENT_PROJECT_VERSION)
notes=release-notes/$version.md
tag=v$version

temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT

check() {
  local problems=0 live
  problem() { echo "  ✗ $*"; problems=$((problems + 1)); }
  echo "Checking $version (build $build)"

  security find-identity -v -p codesigning | grep -q 'Developer ID Application:' ||
    problem "no valid Developer ID certificate. See Troubleshooting in RELEASING.md."
  xcrun notarytool history --keychain-profile "${NOTARY_PROFILE:-wrinklerase}" >/dev/null 2>&1 ||
    problem "notarytool can't sign in with the saved credentials"
  if gh auth status >/dev/null 2>&1; then
    ! gh release view "$tag" --repo "$repo" >/dev/null 2>&1 || problem "$tag is already released"
  else
    problem "gh isn't signed in to GitHub"
  fi

  if curl -sSfL -o "$temp/live.xml" "$site/appcast.xml"; then
    live=$(feed_value "$temp/live.xml" version)
    [ -n "$live" ] && [ "$build" -gt "$live" ] ||
      problem "CURRENT_PROJECT_VERSION is $build, but must be higher than the live feed's ${live:-unknown build}"
  else
    problem "can't read the live update feed"
  fi

  [ "$(git branch --show-current)" = main ] || problem "not on main"
  if git fetch -q origin main; then
    git merge-base --is-ancestor origin/main HEAD || problem "origin/main has commits that aren't here"
  else
    problem "can't fetch from GitHub"
  fi
  [ -z "$(changes)" ] || problem "there are uncommitted changes"
  [ -f "$notes" ] || problem "$notes is missing"
  scripts/site-notes.py --check || problem "the website's release notes aren't ready"

  [ "$problems" -eq 0 ] || fail "$problems to fix before releasing"
  echo "  ✓ Ready"
}

build() {
  check
  echo "Testing"
  xcodebuild -project Wrinklerase.xcodeproj -scheme Wrinklerase -derivedDataPath .build/xcode-test \
    -clonedSourcePackagesDirPath "$packages" -destination 'platform=macOS,arch=arm64' -quiet test
  echo "Building and notarizing"
  scripts/make-dmg.sh
  [ -z "$(changes)" ] || fail "files changed during the build. Commit or undo them, then build again."
  git rev-parse HEAD >"$built_commit"
  echo
  echo "Not published yet. Try the app in $dmg, then run: scripts/release.sh publish"
}

# Refuses to publish anything but the DMG that was built, and tried, from this commit.
verify_build() {
  local commit signature
  [ -f "$built_commit" ] && [ -f "$dmg" ] || fail "nothing to publish. Run scripts/release.sh build first."
  commit=$(cat "$built_commit")
  [ "$(git branch --show-current)" = main ] || fail "not on main"
  [ -z "$(changes)" ] || fail "there are uncommitted changes"
  # The commit that publishes the feed is the only one allowed on top.
  git merge-base --is-ancestor "$commit" HEAD && git diff --quiet "$commit" HEAD -- . ":!$feed" ||
    fail "the source changed since the DMG was built. Build again."
  [ "$(feed_value "$feed" version)" = "$build" ] && [ "$(feed_value "$feed" shortVersionString)" = "$version" ] ||
    fail "$feed isn't for $version (build $build)"
  signature=$(sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p' "$feed" | head -1)
  "$sign_update" --verify "$dmg" "$signature" || fail "$feed doesn't match the DMG"
  xcrun stapler validate -q "$dmg" || fail "the DMG isn't notarized"
}

# The feed goes last because it is what offers the update to people.
publish() {
  verify_build
  local commit attempt
  commit=$(cat "$built_commit")

  echo "Pushing the source"
  git push -q origin "$commit:refs/heads/main" 2>"$temp/push" || {
    # Already pushed, along with the feed, by an earlier run.
    git fetch -q origin main
    git merge-base --is-ancestor "$commit" origin/main || { cat "$temp/push" >&2; fail "couldn't push"; }
  }

  if gh release view "$tag" --repo "$repo" >/dev/null 2>&1; then
    echo "$tag already exists"
  else
    echo "Creating the release"
    gh release create "$tag" "$dmg" --repo "$repo" --title "Wrinklerase $version" \
      --notes-file "$notes" --target "$commit"
  fi

  echo "Checking the public download"
  curl -sSfL --retry 5 --retry-all-errors --retry-delay 3 -o "$temp/public.dmg" \
    "https://github.com/$repo/releases/download/$tag/Wrinklerase.dmg"
  cmp "$temp/public.dmg" "$dmg" ||
    fail "the public DMG isn't the one that was built. The update feed was not published."

  echo "Publishing the update feed"
  if [ -n "$(git status --porcelain -- "$feed")" ]; then
    git add "$feed"
    git commit -q -m "Publish the $version update feed" -- "$feed"
  fi
  git push -q origin main

  for attempt in $(seq 45); do
    if curl -sfL -o "$temp/live.xml" "$site/appcast.xml" && cmp -s "$temp/live.xml" "$feed"; then
      echo "Wrinklerase $version is live: https://github.com/$repo/releases/tag/$tag"
      return
    fi
    sleep 4
  done
  fail "the feed is pushed, but isn't live yet. Check the repository's Pages deployment, then run publish again."
}

case "${1:-}" in
  check | build | publish) "$1" ;;
  *) sed -n '2,6s/^# *//p' "$0" >&2; exit 2 ;;
esac
