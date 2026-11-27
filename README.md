# Reelmark

A small, native screen recorder for the Mac menu bar. Record the full screen, one window or a part of the screen and save it as MP4 or MOV. Recording only: no uploads, no streaming, no accounts.

Requires **macOS 26 Tahoe or later** and **Xcode 26 or later** (Swift 6.2) to build.

## Build and run

```bash
cd Reelmark
chmod +x build.sh
./build.sh --install     # builds, copies to /Applications and opens it
```

Other options: `./build.sh` (build only, into `build/Reelmark.app`) and `./build.sh --run` (build and open without installing).

The first time it opens, Reelmark asks for **Screen Recording** permission. After you allow it, macOS may ask you to reopen the app.

### Keep permissions across rebuilds

macOS ties the Screen Recording permission to the app's signature. Ad-hoc signing makes a new signature on every build, so the permission stops applying, even though the switch in System Settings still looks on. A self-made signing certificate keeps the signature stable. It's free and takes a minute:

1. Open **Keychain Access**, then choose **Keychain Access → Certificate Assistant → Create a Certificate…**
2. Name: `Reelmark Local`. Identity Type: **Self Signed Root**. Certificate Type: **Code Signing**. Click **Create**.
3. Run `bash build.sh --install`. The script finds the certificate on its own.
4. Remove the old Reelmark entry and allow it once more (see below). After that the permission sticks.

**If Reelmark says permission isn't given although the switch is on:**

```bash
tccutil reset ScreenCapture dev.satheez.reelmark
```

Then open Reelmark, click **Allow**, turn it on in System Settings, and quit and reopen Reelmark.

To work on it in Xcode, open `Package.swift`. For running the app, use `build.sh` because it adds the Info.plist, icon and signature that macOS needs for permissions.

## Using it

| Action | Default shortcut |
|---|---|
| Record full screen (display under the pointer) | ⌃⇧1 |
| Record area | ⌃⇧2 |
| Record window | ⌃⇧3 |
| Stop recording | ⌃⇧0 (or any record shortcut) |

- **Area:** drag to select, drag inside to move, drag the edges or handles to resize. Press Return, double-click or click Record. Press Esc to cancel.
- **Window:** pick a window with the macOS window picker.
- **While recording:** a small bar at the bottom of the screen shows the time, with Stop and Discard buttons. The menu bar icon shows the time as well. Reelmark's own windows never appear in the video.
- **Afterwards:** a preview appears in the corner. Click it to open the video, drag it into another app, or use Show in Finder, Copy and Delete.

## Settings

| Section | What's there |
|---|---|
| General | Launch at login, countdown (off/3s/5s), sounds, permission status |
| Capture | Show pointer, highlight clicks, remember last area, border around the recording area |
| Video | Format (MP4/MOV), frame rate (24/30/60), quality (Standard/High/Max), resolution (Native/1080p/720p), live size estimate. Advanced: codec, manual bitrate |
| Audio | System audio, microphone, microphone choice, live input level |
| Output | Save folder, file name pattern (`{date}`, `{time}`), what happens after recording |
| Shortcuts | Change or clear the four global shortcuts |

### Defaults and why

- **30 fps.** Right for tutorials and demos. Switch to 60 for scrolling or animation.
- **Native resolution.** Text stays sharp on Retina displays.
- **MP4 with H.264.** Plays everywhere. MOV uses HEVC, which makes files about a third smaller.
- **Quality presets instead of bitrates.** The bitrate is worked out from the resolution and frame rate.
- **AAC audio, 48 kHz, 192 kbps.** System audio and microphone are mixed into one track so every player hears both.
- **Crash-safe files.** Video is written in 2-second fragments, so a crash loses at most the last couple of seconds.

## How it works

| File | Role |
|---|---|
| `Engine/CaptureEngine.swift` | ScreenCaptureKit stream → AVAssetWriter (H.264/HEVC + AAC), fragmented writing |
| `Engine/AudioMixer.swift` | Mixes the system audio and mic tracks into one after recording (video is copied, not re-encoded) |
| `Capture/RecorderController.swift` | Runs a recording: target selection, countdown, engine, controls, file delivery |
| `Capture/AreaSelector.swift` | Overlay for drawing, moving and resizing the recording area |
| `Capture/Overlays.swift` | Countdown, control bar, recording border, preview card |
| `Settings/` | Preferences model, encoding plan, settings window |
| `Support/Hotkeys.swift` | Global shortcuts (Carbon `RegisterEventHotKey`, no Accessibility permission needed) |

## Sharing it with others later

To give the app to other people without security warnings, sign it with a **Developer ID Application** certificate (paid Apple Developer Program) and notarize it:

```bash
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./build.sh
ditto -c -k --keepParent build/Reelmark.app Reelmark.zip
xcrun notarytool submit Reelmark.zip --keychain-profile "notary" --wait
xcrun stapler staple build/Reelmark.app
```
