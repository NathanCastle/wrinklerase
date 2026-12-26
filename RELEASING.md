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

In the project's build settings, raise `MARKETING_VERSION` (what people see) and `CURRENT_PROJECT_VERSION` (must go up every time: Sparkle and the App Store both compare it). Test the app before publishing it.

### Direct download

1. Write `release-notes/<version>.md`, and add the same notes to the Release notes section of `docs/index.html`.
2. Run `scripts/make-dmg.sh`. It signs, notarizes, and staples the DMG, then writes `docs/appcast.xml`.
3. Commit everything except `docs/appcast.xml` and push, then run the `gh release create` command that the script prints.
4. Commit and push `docs/appcast.xml`. This is what offers the update to people, so it goes last. Don't change the DMG after this: the feed holds its signature.

To try the DMG without a certificate, run `scripts/make-dmg.sh --local`.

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
