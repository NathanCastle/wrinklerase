# Releasing

There are two builds of the same code:

| | Direct download | App Store |
| --- | --- | --- |
| Scheme | `Wrinklerase` | `Wrinklerase App Store` |
| Updates | Sparkle, from `docs/appcast.xml` | App Store |
| Certificate | Developer ID Application | Apple Distribution (Xcode manages it) |
| Checked by | Notarization: automated, usually minutes | App Review: people, usually days |
| Script | `scripts/make-dmg.sh` | `scripts/make-app-store-pkg.sh` |

## One-time setup

1. **Sign in to Xcode.** Xcode > Settings > Accounts > **+** > Apple Account, using the account with the paid membership.
2. **Create the certificate.** In the same place, select your team, then **Manage Certificates** > **+** > **Developer ID Application**. Only the Account Holder can do this. Check that it worked with `security find-identity -v -p codesigning`.
3. **Save a login for notarization.** Create an app-specific password at [account.apple.com](https://account.apple.com) under Sign-In and Security. Your team ID is in the [developer account](https://developer.apple.com/account) under Membership details. This prompts for the password and keeps it in your keychain:

   ```sh
   xcrun notarytool store-credentials wrinklerase --apple-id YOUR_APPLE_ID --team-id YOUR_TEAM_ID
   ```

4. **Back up two private keys** in a password manager:
   - The Developer ID certificate: in Keychain Access, export it as a `.p12`.
   - The Sparkle key, which signs updates. Export it with the command below, store the contents, then delete the file.

   ```sh
   .build/xcode/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys -x sparkle-private-key.txt
   ```

   Losing both would leave installed copies unable to update.

## Every release

In Claude Code, type `/release`. It drafts the version and notes, runs the steps below, and waits for your approval before publishing.

To do it by hand:

### Direct download

1. In the project's build settings, raise `MARKETING_VERSION` (what people see) and `CURRENT_PROJECT_VERSION` (must go up every time: Sparkle and the App Store both compare it).
2. Write `release-notes/<version>.md`, then run `scripts/site-notes.py` to copy the notes to the website.
3. Commit, but don't push yet.
4. Run `scripts/release.sh build`. It checks that everything is ready, runs the tests, then signs, notarizes, and staples the DMG and writes `docs/appcast.xml`. Nothing is published.
5. Install the DMG and try it.
6. Run `scripts/release.sh publish`. It pushes the source, creates the GitHub release, checks that the public download is the DMG you tried, then pushes the feed. The feed goes last because it is what offers the update to people. If it stops partway, run it again.

Never replace the DMG on a published release: the feed holds its signature. Ship a fix as a new version.

`scripts/release.sh check` reports what would block a release. To try the DMG without a certificate, run `scripts/make-dmg.sh --local`.

### Testing an update

Do this before publishing if Sparkle, signing, entitlements, or the bundle ID changed. A broken updater can't be fixed by an update.

1. Install the previous version from [Releases](https://github.com/NathanCastle/wrinklerase/releases), open it once, and quit.
2. After `scripts/release.sh build`, make a feed that points to this Mac, and serve it. Changing the URL doesn't affect the signature, which covers only the DMG:

   ```sh
   sed 's|https://github.com/[^"]*/Wrinklerase.dmg|http://localhost:8788/Wrinklerase.dmg|' docs/appcast.xml > .build/release/updates/appcast.xml
   python3 -m http.server 8788 --bind 127.0.0.1 --directory .build/release/updates
   ```

3. In another terminal, point the installed app at it, then choose **Check for Updates…** in the menu:

   ```sh
   defaults write com.nathancastle.wrinklerase SUFeedURL http://localhost:8788/appcast.xml
   ```

4. Afterwards, go back to the real feed with `defaults delete com.nathancastle.wrinklerase SUFeedURL`.

### App Store

First time only, in [App Store Connect](https://appstoreconnect.apple.com):

1. Register `com.nathancastle.wrinklerase` under [Identifiers](https://developer.apple.com/account/resources/identifiers) if Xcode hasn't already.
2. Apps > **+** > New App: macOS, that bundle ID, and any SKU. This is where you find out whether the name is free.
3. Fill in the listing:
   - **Privacy policy URL:** `https://nathancastle.github.io/wrinklerase/privacy.html`. It has to be live before you submit.
   - **App Privacy:** Data Not Collected.
   - **Category:** match `INFOPLIST_KEY_LSApplicationCategoryType`, currently Health & Fitness.
   - **Screenshots:** at least one, at 1280×800, 1440×900, 2560×1600, or 2880×1800.
   - A support URL (GitHub issues works), description, age rating, and price.

Then, for each version:

1. Run `scripts/make-app-store-pkg.sh` and upload the result with [Transporter](https://apps.apple.com/app/transporter/id1450874784).
2. When it finishes processing, install it through TestFlight and test it.
3. Select the build, fill in the review notes, and submit.

Suggested review notes:

> Wrinklerase is a menu bar app with no Dock icon or main window. After launch, click the face icon in the menu bar. Allow camera access, sit facing the camera, and click Calibrate to My Face. Then raise your eyebrows for a second: a red banner appears at the top of the screen.
>
> Face data: camera frames are analyzed in memory on the Mac to estimate facial expression, then discarded. They are never stored, transmitted, or shared, and are not used to identify anyone. The app has no network entitlement. The only face-derived data saved is the calibration (three expression scores and two head angles), kept locally in the app's preferences.

Likely objections:

- **Health claims (guideline 1.4.1).** Describe what it does ("reminds you when you raise your eyebrows"), not what it prevents. Don't carry over the site's before-and-after pictures or its line about getting rid of laugh lines. Lifestyle is a safer category than Health & Fitness.
- **Joke apps (1.1.6) and minimal apps (4.2).** Present it as a working expression reminder with calibration and sensitivity controls.
- **Trademarks.** Don't use "Botox" in the name, keywords, or description.

## Troubleshooting

- **"0 valid identities found", but the certificate is in Keychain Access.** Apple's intermediate certificate is probably missing. Download [Developer ID - G2](https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer) and open it to add it to your login keychain. Don't change its trust settings.
- **A stream of keychain prompts during the build.** Every framework and helper is signed separately, and each asks to use your key. Check that the prompt names `codesign`, or `generate_appcast` for the Sparkle key, then enter your login password and click **Always Allow**. The tradeoff is that anything running as you can then use that tool to sign with the key.
- **People upgrading from 1.0 are asked about data from a previous version, and about the camera again.** Expected: 1.0 wasn't signed with a certificate. Later versions share a signature, so it shouldn't happen again.
