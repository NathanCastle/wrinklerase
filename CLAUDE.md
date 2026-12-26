# Wrinklerase

A macOS menu bar app that warns people about wrinkle-forming expressions. README.md covers the code layout and how to build. RELEASING.md covers releases, which only happen when the user runs `/release`.

## Camera

macOS shares the camera's format and frame rate between every app using it, so a careless setting here degrades people's video calls. Each of these does:

- a session preset
- a width or height in the video output's `videoSettings`
- the device's `activeVideoMinFrameDuration`, which stays in effect after the app that set it stops

`videoMinFrameDuration` on the output's connection is safe, because it limits only this app's feed. When changing capture settings, test with another process capturing 1080p at 30 fps, and check that it keeps both.

## CPU use

- The app runs all day, so measure changes to capture, analysis, or the menu. Use Instruments' Time Profiler (`xcrun xctrace record --template 'Time Profiler' --attach <pid>`). `sample` counts waiting threads as busy, so its proportions are misleading.
- SwiftUI keeps rendering the menu after it closes. Don't publish frequently changing state unless the menu is visible.
- About 15% of a core is macOS's own processing of the camera feed, including face and hand detection. It runs at the camera's full frame rate, even with gestures turned off in Control Center.

## Face analysis

- The models are MediaPipe's, converted by `scripts/convert-models.py`. Don't add the MediaPipe library itself: it has telemetry built in.
- `FaceFinder` finds a face first, and Vision is the fallback for small ones. Vision alone misses many people wearing masks, so test changes to either with masked faces.
- Saved calibrations depend on the scores. If a change to `FaceAnalyzer` or its helpers shifts them, people have to recalibrate, so compare scores before and after on the same frames.

## Conventions

- Two targets share the source. Keep Sparkle code inside `#if SPARKLE`, because App Store apps can't include an updater.
- The app has no network entitlement, on purpose. Don't add one.
- The Release notes section of `docs/index.html` is generated. Edit `release-notes/*.md` and run `scripts/site-notes.py`.
