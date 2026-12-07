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
  - **Aspect ratio and size:** the toolbar's ratio menu locks the area to 16:9, 4:3, 1:1 or 9:16 (remembered for next time), or picks a common size: 1920×1080, 1280×720, 1080×1080 or 1080×1920. You can also type an exact width and height in pixels and press Return. Sizes are the video's size at full resolution; an area too big for the screen is shrunk to fit, keeping its shape.
  - **Arrow keys** move the area by a point, or by 10 with ⇧.
- **Window:** pick a window with the macOS window picker.
- **Quick switches:** the menu bar menu has Microphone, System Audio, Camera and Keystrokes toggles for the next recording.
- **Camera:** turn it on to show a round video of you in full-screen and area recordings. It appears before the countdown so you can drag it into place; double-click it to change its size. Window recordings don't include it.
- **While recording:** a small bar at the bottom of the screen shows the time, a live sound wave for the microphone and for system audio, and Stop and Discard buttons. Click the mic or speaker icon to mute or unmute that source at any point; muted parts are recorded as silence. Both can be switched on mid-recording even if they were off at the start (the mic needs microphone access, and while Reelmark has it, macOS shows its orange mic dot during recordings). The mic wave follows your voice: it ignores steady background sound such as a fan or music from the speakers, so it rises when you talk and drops when you stop. The microphone still hears speaker sound; use headphones to keep it out of the recording. Discard asks for a second click so a stray click can't lose a recording. The menu bar icon shows the time as well. Reelmark's own windows never appear in the video.
- **Afterwards:** a preview appears in the corner. Click it to open the video, drag it into another app, or use Trim, Export, Show in Finder, Copy and Delete. Trim uses the same handles as QuickTime Player and copies the video without re-encoding, so it's quick and loses no quality.
- **Export for sharing:** the Export button (also in the library's right-click menu) saves a copy next to the original:
  - **Smaller Copy (1080p or 720p):** an H.264 MP4 that plays everywhere, including Slack, email and browsers.
  - **GIF:** a looping GIF at 15 fps, up to 720 pixels on the longest side, for clips under a minute (trim longer ones first).
  The new file then gets its own preview card, ready to drag or copy.
- **Keystrokes:** turn on Show keystrokes (Settings → Capture, or the menu) to show the keys you press at the bottom of the video, like ⌘C or esc. "Shortcuts only" leaves out normal typing; "All keys" shows everything. Reelmark's own shortcuts and anything typed into password fields never appear. Needs Input Monitoring access, and works in full-screen and area recordings.
- **Notifications:** banners that pop up while you record are left out of the video (Settings → Capture → Hide notifications, on by default). You still see them on screen.
- **Recordings library:** choose **Recordings…** in the menu to see every recording, grouped by day, with thumbnails and search. Double-click to open, drag into another app, or right-click to trim, rename, copy, show in Finder or move to the Trash. The menu's **Recent** submenu opens the last five.
- **Disk space:** Reelmark warns before starting if free space would only last a few minutes, and stops and saves the recording if the disk is about to fill up.

## Settings

| Section | What's there |
|---|---|
| General | Launch at login, countdown (off/3s/5s), sounds, permission status (screen, microphone, camera, input monitoring) |
| Capture | Show pointer, highlight clicks, hide notifications, hide desktop icons, show keystrokes (shortcuts only or all keys), remember last area, border around the recording area |
| Video | Format (MP4/MOV), frame rate (24/30/60), quality (Standard/High/Max), resolution (Native/1080p/720p), live size estimate. Advanced: codec, manual bitrate |
| Audio | System audio, microphone, microphone choice, live input level |
| Camera | Show camera, camera choice, size (Small/Medium/Large), mirror, live preview |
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
| `Capture/AreaSelector.swift` | Overlay for drawing, moving and resizing the recording area, with ratio lock and exact sizes |
| `Capture/ShareExporter.swift` | Smaller MP4 copies and GIFs, with a progress card |
| `Capture/ControlBar.swift` | Recording control bar and live audio meters |
| `Capture/Overlays.swift` | Countdown, recording border, preview card |
| `Capture/CameraBubble.swift` | Camera bubble shown during recording, and the camera preview in Settings |
| `Capture/TrimWindow.swift` | Trim window and lossless export |
| `Capture/KeystrokeOverlay.swift` | Keystroke overlay: listen-only event tap, key formatting, on-screen pills |
| `UI/RecordingsStore.swift` | Watches the save folder; the list of recordings, thumbnails, rename and trash |
| `UI/LibraryWindow.swift` | The Recordings window |
| `Support/DiskSpace.swift` | Free-space checks before and during recording |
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
