---
name: release
description: Release a new version of Wrinklerase as a notarized DMG with a Sparkle update.
argument-hint: "[version]"
disable-model-invocation: true
---

Release Wrinklerase $ARGUMENTS. `scripts/release.sh` does the mechanical steps in a safe order, so use it instead of running them by hand. RELEASING.md explains the process and has a Troubleshooting section.

## 1. Prepare

1. Look at `git status` and everything since the last tag: `git log` and `git diff` from `git describe --tags --abbrev=0`. If there are uncommitted changes, ask whether they belong in this release.
2. Choose the version, unless one was given: a new minor version for features or changed behavior, a patch version for fixes only. In the project's build settings, set `MARKETING_VERSION` and raise `CURRENT_PROJECT_VERSION` by one, in every configuration.
3. Write `release-notes/<version>.md` as a flat list of `- ` items, then run `scripts/site-notes.py` to update the website.
   - Write for people who use the app: what changed for them, not how. Leave out internal changes.
   - Check each claim against the code or a measurement. Say "up to" when a result depends on conditions.
   - Mention anything they will notice when upgrading, such as a new permission prompt.
   - Match the voice of the earlier notes: plain, with an occasional dry joke.
4. Show the user the version and notes, and wait for their approval. Then commit everything as `Release <version>: <summary>`. Don't push.

## 2. Build

Tell the user that macOS may ask for access to their signing keys, then run `scripts/release.sh build` in the background. It checks everything first, and publishes nothing. If a check fails, fix the cause rather than working around the check.

## 3. Let the user try it

Give them the path to the DMG and ask them to:

- Install it, open the menu, and check that the meters move.
- Hold an expression this release can detect, and check that the banner appears.
- Try whatever this release changed.

If the update process itself changed (Sparkle, signing, entitlements, or the bundle ID), also test an update from the previous version, as described in RELEASING.md.

**Stop here until the user says to publish.** Approving the notes isn't approval to publish. If anything changes after the build, commit it and build again.

## 4. Publish

Run `scripts/release.sh publish`. If it stops partway, fix the cause and run it again: it picks up where it left off. Never replace the DMG on a published release, because the feed holds its signature. Ship a fix as a new version.

Finish with the release link, and suggest checking for updates from the previous version.
