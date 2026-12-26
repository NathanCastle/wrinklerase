# Wrinklerase
Menu bar app to eliminate wrinkles by shaming you for having facial expressions

It checks the webcam three times a second with [MediaPipe Face Landmarker](https://developers.google.com/edge/mediapipe/solutions/vision/face_landmarker) and puts a banner on screen for as long as you hold an expression that forms lines:

| Toggle | Expression | Default |
| --- | --- | --- |
| Forehead lines | Raised eyebrows | On |
| 11s | Frowning | Off |
| Crow's feet | Squinting (including from smiling) | Off |

## Download

Get the latest DMG from [Releases](https://github.com/NathanCastle/wrinklerase/releases). Requires an Apple Silicon Mac with macOS 14 or later.

Allow camera access, then choose **Calibrate to My Face** from the menu bar icon. If it warns too often or not enough, watch the live meter and move the sensitivity slider: the tick is the level that triggers a warning.

## Build it yourself

Requires Xcode 26 or later. The first build downloads MediaPipe and Sparkle, which can take several minutes.

Open `Wrinklerase.xcodeproj` and press Run, or:

```sh
xcodebuild -project Wrinklerase.xcodeproj -scheme Wrinklerase -configuration Release \
  -derivedDataPath .build/xcode -destination 'platform=macOS,arch=arm64' build
open ".build/xcode/Build/Products/Release/Wrinklerase.app"
```

The project is signed to run locally, so macOS may ask for camera access again after a rebuild. Choosing your own team in Signing & Capabilities avoids that.

The `Wrinklerase App Store` scheme builds the same app without [Sparkle](https://sparkle-project.org), the updater.

## Privacy

Frames are analyzed in memory and discarded. The app is sandboxed without network access, which also blocks MediaPipe's usage telemetry. Update checks are optional and run in Sparkle's separate downloader process, which contacts GitHub. The camera turns off when monitoring is paused, the screen is locked, or the display sleeps.

## Code

- `Wrinklerase/Core`: MediaPipe wrapper, scoring, calibration, and hold detection. No UI or camera code.
- `Wrinklerase/App`: camera capture, menu, and warning banner.
- `scripts`: builds releases for direct download and the App Store. See [RELEASING.md](RELEASING.md).
- `docs`: the marketing page, a static site served by GitHub Pages. Preview it by opening `docs/index.html`.
- `WrinkleraseTests`: tests for Core. They never open the camera. Run them with `xcodebuild test` or ⌘U.

## License

[MIT](LICENSE). The app includes Google's MediaPipe, which has [its own license](Wrinklerase/Resources/MediaPipe-LICENSE.txt), and `face_landmarker.task` from [litert-community/MediaPipe-FaceLandmarker](https://huggingface.co/litert-community/MediaPipe-FaceLandmarker).
