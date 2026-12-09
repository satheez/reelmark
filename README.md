<p align="center">
  <img src="assets/AppIcon.png" width="128" height="128" alt="Reelmark icon">
</p>

<h1 align="center">Reelmark</h1>

<p align="center">
  A small, free screen recorder for Mac and Windows.<br>
  Record the whole screen, one window or part of the screen, with your voice and your computer's sound.<br>
  Recording only: no accounts, no uploads, no watermark.
</p>

<p align="center">
  <a href="https://github.com/satheez/reelmark/releases/latest"><img src="https://img.shields.io/github/v/release/satheez/reelmark?label=download" alt="Latest release"></a>
  <a href="https://github.com/satheez/reelmark/actions/workflows/ci.yml"><img src="https://github.com/satheez/reelmark/actions/workflows/ci.yml/badge.svg" alt="Build"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-black" alt="macOS 26 or later">
  <img src="https://img.shields.io/badge/Windows-10%20%7C%2011-0067C0" alt="Windows 10 or 11">
  <a href="LICENSE"><img src="https://img.shields.io/badge/licence-MIT-green" alt="MIT licence"></a>
</p>

<p align="center">
  <img src="docs/images/mac-area.png" width="760" alt="Choosing an area of the screen to record with Reelmark on a Mac">
</p>

## Why Reelmark

Most screen recorders are either a full studio you have to learn, or a website that wants an account and uploads your videos. Reelmark does one job: press a shortcut, record, and get an ordinary video file on your own computer, ready to drag into Slack, an email or a bug report.

- **Fast to start.** One shortcut records the screen. A 3-second countdown gives you time to get ready.
- **Stays out of the way.** It lives in the menu bar (Mac) or the system tray (Windows). Its own controls never appear in your videos.
- **Plain files.** MP4 videos in a folder you choose. No library to import into, nothing locked away.
- **Private.** Nothing leaves your computer. There's no account, no tracking and no internet connection needed.

## Features

| | Mac | Windows |
|---|:---:|:---:|
| Record the full screen, an area, or one window | ✓ | ✓ |
| System sound and microphone, mixed into one track | ✓ | ✓ |
| Recording bar with live sound waves; click to mute or unmute the mic or system sound | ✓ | ✓ |
| Drag the recording bar anywhere; it remembers the place | ✓ | ✓ |
| Countdown, blinking border around what's recorded | ✓ | ✓ |
| Camera in a corner of the video | ✓ | ✓ |
| Show the pointer, highlight clicks | ✓ | ✓ |
| Preview after recording: open, drag into another app, copy, delete | ✓ | ✓ |
| Recordings library with thumbnails, search, rename | ✓ | ✓ |
| 24, 30 or 60 fps; native, 1080p or 720p; H.264 or HEVC | ✓ | ✓ |
| Global shortcuts | ✓ | ✓ |
| Warns before the disk fills up, and saves what it has | ✓ | ✓ |
| Trim without re-encoding | ✓ | |
| Export a smaller MP4 (1080p or 720p) or a GIF for sharing | ✓ | |
| Show keystrokes in the video | ✓ | |
| Hide notifications and desktop icons while recording | ✓ | |
| Area presets: 16:9, 4:3, 1:1, 9:16, or an exact size in pixels | ✓ | |
| Camera bubble you can drag around the screen | ✓ | |

### Screenshots

<table>
  <tr>
    <td width="50%"><img src="docs/images/mac-recording-bar.png" alt="The recording bar on the Mac, with live sound waves"><br><sub>Mac: the recording bar, with live sound waves</sub></td>
    <td width="50%"><img src="docs/images/mac-preview.png" alt="The preview card after recording on the Mac"><br><sub>Mac: the preview card after recording</sub></td>
  </tr>
  <tr>
    <td><img src="docs/images/mac-library.png" alt="The Recordings window on the Mac"><br><sub>Mac: your recordings, grouped by day</sub></td>
    <td><img src="docs/images/mac-settings.png" alt="Reelmark settings on the Mac"><br><sub>Mac: settings</sub></td>
  </tr>
  <tr>
    <td><img src="docs/images/windows-library.png" alt="The Recordings window on Windows"><br><sub>Windows: your recordings</sub></td>
    <td><img src="docs/images/windows-settings-video.png" alt="Reelmark settings on Windows"><br><sub>Windows: settings</sub></td>
  </tr>
  <tr>
    <td><img src="docs/images/windows-recording-bar.png" alt="The recording bar on Windows"><br><sub>Windows: the recording bar</sub></td>
    <td><img src="docs/images/windows-preview.png" alt="The preview card after recording on Windows"><br><sub>Windows: the preview card</sub></td>
  </tr>
</table>

## Install

Download the latest version from the [Releases page](https://github.com/satheez/reelmark/releases/latest). Each release has one file for Mac and one for Windows.

Reelmark isn't signed with a paid Apple or Microsoft certificate yet, so both systems show a warning the first time you open it. The steps below get past it. The full source code is here, so you can also build it yourself.

### On a Mac

Needs **macOS 26 Tahoe or later**. Works on Apple silicon and Intel Macs.

1. Download `Reelmark-<version>-mac.zip` and double-click it to unzip.
2. Drag **Reelmark** into your **Applications** folder.
3. Open Reelmark. macOS says it can't check the app for malicious software. Click **Done**.
4. Open **System Settings → Privacy & Security**, scroll down to the message about Reelmark, and click **Open Anyway**. Confirm with your password or Touch ID.
5. Reelmark appears in the menu bar at the top of the screen. The first time you record, macOS asks for **Screen Recording** permission: allow it, then quit and reopen Reelmark if asked.

If step 4 doesn't show **Open Anyway**, you can remove the download warning in Terminal instead:

```bash
xattr -dr com.apple.quarantine /Applications/Reelmark.app
```

After installing a new version, macOS may ask for Screen Recording permission again.

### On Windows

Needs **Windows 10 (version 2004 or later) or Windows 11**, 64-bit. Nothing else to install: Reelmark brings everything it needs.

1. Download `Reelmark-<version>-windows-x64.zip`.
2. Right-click the zip and choose **Extract All…**. Put the folder somewhere permanent, for example your Documents folder.
3. Open the **Reelmark** folder and double-click **Reelmark.exe**.
4. If Windows says "Windows protected your PC", click **More info**, then **Run anyway**.
5. Reelmark appears in the system tray, near the clock. If you can't see it, click the **^** arrow next to the tray icons. You can drag it onto the taskbar to keep it visible.

To start Reelmark every time you sign in, turn on **Settings → General → Launch at login**. To add it to the Start menu, right-click **Reelmark.exe** and choose **Pin to Start**.

> **Windows N editions** (sold in Europe without media features) need the free [Media Feature Pack](https://support.microsoft.com/topic/media-feature-pack-list-for-windows-n-editions-c1c6fffa-d052-8338-7a79-a4bb980a700a) to record video.

**Windows on Arm:** Reelmark runs through Windows 11's built-in x64 emulation.

### Checking the download

Each release includes `SHA256SUMS.txt` with a checksum for each file. To compare, run `shasum -a 256 Reelmark-*.zip` on a Mac, or `Get-FileHash Reelmark-*.zip` in PowerShell on Windows.

## Getting started

### Recording

| | Mac | Windows |
|---|---|---|
| Record the full screen | ⌃⇧1 | Ctrl+Shift+1 |
| Record an area | ⌃⇧2 | Ctrl+Shift+2 |
| Record a window | ⌃⇧3 | Ctrl+Shift+3 |
| Stop and save | ⌃⇧0 (or any record shortcut) | Ctrl+Shift+0 (or any record shortcut) |

You can also click Reelmark's icon in the menu bar or tray and pick what to record. On a Mac you can change the shortcuts in Settings → Shortcuts.

- **Full screen** records the display the pointer is on.
- **Area:** drag to select part of the screen. Drag inside the selection to move it, or drag its edges and corners to resize it. Arrow keys nudge it. Press **Enter** or click **Record** to start, **Esc** to cancel. Reelmark remembers the last area.
- **Window:** pick a window (on a Mac, click it; on Windows, choose it from a list). Only that window is recorded, even if something covers it.

A countdown appears first. Press **Esc** or click it to cancel.

### While recording

A small bar shows the time, a live sound wave for the microphone and one for your computer's sound, and two buttons:

- **Click the microphone or speaker** to mute or unmute it at any moment. Muted parts are recorded as silence. The mic wave follows your voice and ignores steady background noise.
- **Discard** (bin icon) needs a second click, so a stray click can't lose your recording.
- **Stop** (red button) saves the video.

**Drag the bar** by its empty space to move it out of the way. It reappears in the same place next time. The bar, the countdown and the blinking border never appear in your video.

### After recording

A preview card appears in the corner. Click it to play the video, or drag it straight into Slack, an email or a folder. Its buttons show the file in its folder, copy it (paste it anywhere you'd paste a file) or delete it. On a Mac you can also **trim** the video and **export** a smaller copy or a GIF.

All your videos are in **Recordings…** in the menu, grouped by day, with search. Double-click to open, drag to share, or right-click to rename, copy, show in the folder or delete.

Videos are saved to `Movies/Reelmark` on a Mac and `Videos\Reelmark` on Windows. Change this in **Settings → Output**.

### Microphone and camera access

Both systems ask before an app can use the microphone or camera.

- **Mac:** System Settings → Privacy & Security → Microphone (and Camera, Screen Recording).
- **Windows:** Settings → Privacy & security → Microphone (and Camera). Make sure **Let desktop apps access your microphone** is on. Reelmark's Settings → General has buttons that open these pages.

Reelmark listens to the microphone only while recording. Windows and macOS show their usual microphone indicator during recordings, even with the mic muted in Reelmark, because muted parts are still recorded (as silence) so you can unmute mid-recording.

### Good to know

- Speaker sound also reaches your microphone. Wear headphones to keep it out of your voice track.
- 30 fps suits most recordings. Choose 60 fps for games or lots of scrolling.
- H.264 plays everywhere. HEVC makes smaller files, but some websites and older PCs can't play it.
- If a recording stops with an error on Windows, updating the graphics driver usually fixes it.

## Building from source

The apps live side by side in this repository:

```
mac/        Swift and SwiftUI app (ScreenCaptureKit, AVFoundation)
windows/    C# and WPF app on .NET Framework 4.8 (ScreenRecorderLib, NAudio)
assets/     App icon
docs/       Screenshots
scripts/    Helper scripts, such as taking the Mac screenshots
```

- **Mac:** needs Xcode 26. Run `cd mac && ./build.sh --install`. See [mac/README.md](mac/README.md).
- **Windows:** needs the .NET SDK and Visual Studio 2022 (or its Build Tools) with C++. Run `cd windows; .\build.ps1 -Run`. See [windows/README.md](windows/README.md).

Every push is built on GitHub for both systems. Pushing a tag such as `v1.0.0` builds both apps and creates a draft release with the zip files and checksums.

## Help and feedback

Found a bug or have an idea? [Open an issue](https://github.com/satheez/reelmark/issues). Please include your system version and what you were recording. On Windows, any error details are in `%APPDATA%\Reelmark\errors.log`.

Contributions are welcome: see [CONTRIBUTING.md](CONTRIBUTING.md). To report a security problem privately, see [SECURITY.md](SECURITY.md).

## Licence

Reelmark is free and open source under the [MIT licence](LICENSE). The Windows app uses open source libraries listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
