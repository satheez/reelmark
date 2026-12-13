# Reelmark for Mac: developer notes

These notes are for building and working on the Mac app. To install and use Reelmark, see the [main README](../README.md).

The Mac app is written in Swift 6.2 with SwiftUI and AppKit. It records with ScreenCaptureKit and writes MP4 or MOV files with AVFoundation. There are no third-party dependencies.

## Requirements

- macOS 26 Tahoe or later
- Xcode 26 or later (Swift 6.2)

## Build and run

```bash
cd mac
./build.sh --install     # builds, copies to /Applications and opens it
```

| Command | What it does |
|---|---|
| `./build.sh` | Builds `build/Reelmark.app` |
| `./build.sh --run` | Builds and opens it without installing |
| `./build.sh --install` | Builds, copies to `/Applications` and opens it |
| `./build.sh --zip` | Builds and makes `../dist/Reelmark-<version>-mac.zip` |

Environment variables:

| Variable | Effect |
|---|---|
| `SIGN_IDENTITY` | Signing identity. `-` signs ad hoc (used in CI). A `Developer ID Application: …` identity is needed for notarized releases. |
| `REELMARK_VERSION` | Sets the version shown in the app and used in the zip name |
| `REELMARK_UNIVERSAL=1` | Builds one app for both Apple silicon and Intel Macs (used for releases) |
| `REELMARK_SCREENSHOT_MODE=1` | At run time, lets Reelmark's own floating windows (control bar, preview) show up in screenshots, for the README images |
| `REELMARK_SCREENSHOTS=<folder>` | At run time, takes the README screenshots into that folder and quits (see below) |

To work on it in Xcode, open `Package.swift`. Run the app with `build.sh` though, because it adds the Info.plist, icon and signature that macOS needs for permissions.

## Keep permissions across rebuilds

macOS ties the Screen Recording and Microphone permissions to the app's signature. Ad-hoc signing makes a new signature on every build, so the permission stops applying, even though the switch in System Settings still looks on.

`build.sh` avoids this on its own. The first time it runs, it creates a self-signed certificate called `Reelmark Local` in your login keychain and signs with it from then on. If macOS asks whether `codesign` may use the key, choose **Always Allow**. When the signing identity changes (for example the first build with the new certificate), the script clears the old permission, so macOS asks once more. After that, rebuilds keep it.

The end of the build output says which signature was used:

- `Signed as "Reelmark Local": permissions survive rebuilds.` means everything is fine.
- `Ad-hoc signed` means the certificate couldn't be made or used. Create it by hand: in **Keychain Access**, choose **Certificate Assistant → Create a Certificate…**, name it `Reelmark Local`, Identity Type **Self Signed Root**, Certificate Type **Code Signing**.

If Reelmark still says permission isn't given although the switch is on:

```bash
tccutil reset ScreenCapture dev.satheez.reelmark
```

Then open Reelmark, click **Allow**, turn it on in System Settings, and quit and reopen Reelmark.

## How it works

| File | Role |
|---|---|
| `Engine/CaptureEngine.swift` | ScreenCaptureKit stream → AVAssetWriter (H.264/HEVC + AAC), fragmented writing |
| `Engine/AudioMixer.swift` | Mixes the system audio and mic tracks into one after recording (video is copied, not re-encoded) |
| `Engine/AudioLevelTap.swift` | Measures live audio levels for the control bar meters |
| `Capture/RecorderController.swift` | Runs a recording: target selection, countdown, engine, controls, file delivery |
| `Capture/AreaSelector.swift` | Overlay for drawing, moving and resizing the recording area, with ratio lock and exact sizes |
| `Capture/ShareExporter.swift` | Smaller MP4 copies and GIFs, with a progress card |
| `Capture/ControlBar.swift` | Recording control bar (draggable), live audio meters |
| `Capture/Overlays.swift` | Countdown, recording border, preview card |
| `Capture/CameraBubble.swift` | Camera bubble shown during recording, and the camera preview in Settings |
| `Capture/TrimWindow.swift` | Trim window and lossless export |
| `Capture/KeystrokeOverlay.swift` | Keystroke overlay: listen-only event tap, key formatting, on-screen pills |
| `UI/RecordingsStore.swift` | Watches the save folder; the list of recordings, thumbnails, rename and trash |
| `UI/LibraryWindow.swift` | The Recordings window |
| `Support/DiskSpace.swift` | Free-space checks before and during recording |
| `Support/Hotkeys.swift` | Global shortcuts (Carbon `RegisterEventHotKey`, no Accessibility permission needed) |
| `Settings/` | Preferences model, encoding plan, settings window |

### Defaults and why

- **30 fps.** Right for tutorials and demos. Switch to 60 for scrolling or animation.
- **Native resolution.** Text stays sharp on Retina displays.
- **MP4 with H.264.** Plays everywhere. MOV uses HEVC, which makes files about a third smaller.
- **Quality presets instead of bitrates.** The bitrate is worked out from the resolution and frame rate.
- **AAC audio, 48 kHz, 192 kbps.** System audio and microphone are mixed into one track so every player hears both.
- **Crash-safe files.** Video is written in 2-second fragments, so a crash loses at most the last couple of seconds.

## README screenshots

The GitHub build makes the Mac pictures for the README. It creates a few sample videos (`scripts/make-sample-recordings.sh`, needs ffmpeg), then starts Reelmark with `REELMARK_SCREENSHOTS=<folder>`, `REELMARK_SCREENSHOT_MODE=1` and `-saveFolder <sample folder>`. Reelmark then shows its Settings, Recordings window, recording bar and preview card one by one, saves each as a PNG and quits (see `Support/ScreenshotTour.swift`). Download the `reelmark-mac-screenshots` artifact and copy the PNG files into `docs/images`.

## Signed and notarized builds

To give the app to other people without the "unidentified developer" warning, sign it with a **Developer ID Application** certificate (paid Apple Developer Program) and notarize it:

```bash
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./build.sh
ditto -c -k --keepParent build/Reelmark.app Reelmark.zip
xcrun notarytool submit Reelmark.zip --keychain-profile "notary" --wait
xcrun stapler staple build/Reelmark.app
```
