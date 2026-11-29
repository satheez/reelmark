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

macOS ties the Screen Recording and Microphone permissions to the app's signature. Ad-hoc signing makes a new signature on every build, so the permission stops applying, even though the switch in System Settings still looks on.

`build.sh` avoids this on its own. The first time it runs, it creates a self-signed certificate called `Reelmark Local` in your login keychain and signs with it from then on. If macOS asks whether `codesign` may use the key, choose **Always Allow**. When the signing identity changes (for example the first build with the new certificate), the script clears the old permission, so macOS asks once more. After that, rebuilds keep it.

The end of the build output says which signature was used:

- `Signed as "Reelmark Local": permissions survive rebuilds.` means everything is fine.
- `Ad-hoc signed` means the certificate couldn't be made or used. Create it by hand: in **Keychain Access**, choose **Certificate Assistant → Create a Certificate…**, name it `Reelmark Local`, Identity Type **Self Signed Root**, Certificate Type **Code Signing**.

**If Reelmark still says permission isn't given although the switch is on:**

```bash
tccutil reset ScreenCapture dev.satheez.reelmark
```

Then open Reelmark, click **Allow**, turn it on in System Settings, and quit and reopen Reelmark.

To sign with your own Apple certificate instead (needed for notarized releases), run `SIGN_IDENTITY="Developer ID Application: …" bash build.sh`.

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
- **While recording:** a small bar at the bottom of the screen shows the time, a live sound wave for the microphone and for system audio (a crossed-out icon means that source isn't being recorded), and Stop and Discard buttons. Discard asks for a second click so a stray click can't lose a recording. The menu bar icon shows the time as well. Reelmark's own windows never appear in the video.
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
| `Engine/AudioLevelTap.swift` | Measures live audio levels for the control bar meters |
| `Capture/RecorderController.swift` | Runs a recording: target selection, countdown, engine, controls, file delivery |
| `Capture/AreaSelector.swift` | Overlay for drawing, moving and resizing the recording area |
| `Capture/ControlBar.swift` | Recording control bar and live audio meters |
| `Capture/Overlays.swift` | Countdown, recording border, preview card |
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
