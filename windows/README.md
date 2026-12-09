# Reelmark for Windows: developer notes

These notes are for building and working on the Windows app. To install and use Reelmark, see the [main README](../README.md).

## Stack

| Part | Choice | Why |
|---|---|---|
| UI | WPF on .NET Framework 4.8 | .NET Framework 4.8 ships with Windows 10 and 11, so people don't install a runtime, and the app starts fast and stays small. |
| Capture and encoding | [ScreenRecorderLib](https://github.com/sskodje/ScreenRecorderLib) 7.0.1 (MIT) | Desktop Duplication and Windows Graphics Capture with hardware H.264/HEVC encoding through Media Foundation, plus system audio, microphone, mouse click highlights and a webcam overlay. |
| Audio meters | [NAudio.Wasapi](https://github.com/naudio/NAudio) 2.2.1 (MIT) | Live peak levels for the microphone and system sound waves in the control bar. |
| Tray icon, folder picker | Windows Forms (`NotifyIcon`, `FolderBrowserDialog`) | Built into .NET Framework. |

Reelmark is x64 only, because ScreenRecorderLib ships native x64 code. Windows on Arm PCs run it through emulation.

## Requirements

- Windows 10 version 2004 or later, or Windows 11
- The [.NET SDK](https://dotnet.microsoft.com/download) (any recent version; it builds .NET Framework 4.8 apps)
- Visual Studio 2022 or the Visual Studio Build Tools with the **Desktop development with C++** workload, so `build.ps1` can bundle the Visual C++ runtime. Without it, the build still works but the PC needs the [Visual C++ Redistributable](https://aka.ms/vs/17/release/vc_redist.x64.exe).

## Build and run

From PowerShell in this folder:

```powershell
.\build.ps1 -Run               # build windows\out\x64\Reelmark.exe and start it
.\build.ps1 -Zip               # also make dist\Reelmark-<version>-windows-x64.zip
.\build.ps1 -Version 1.2.0     # build with that version number
```

If PowerShell refuses to run the script, allow it for this session: `Set-ExecutionPolicy -Scope Process Bypass`.

You can also open `Reelmark.sln` in Visual Studio 2022 and press F5. Pick the **x64** platform.

## Test modes

`Reelmark.exe` has two switches for testing without clicking through the app. CI runs both on every push.

| Command | What it does |
|---|---|
| `Reelmark.exe --self-test [folder]` | Records the main display for 3 seconds, checks that a real video file was written, writes `self-test.log` and exits with code 0 on success. |
| `Reelmark.exe --screenshots [folder]` | Draws the settings pages, recording bar, recordings library and preview card with sample data and saves them as PNG files at 2× size. These are the images in the README: download the `reelmark-windows-screenshots` artifact from a GitHub build and copy the `windows-*.png` files into `docs/images`. |

Other switches: `--background` starts in the tray without the welcome tip (used by "Start with Windows").

## How it works

| File | Role |
|---|---|
| `App.xaml.cs` | Start-up: single instance, command-line modes, tray icon, global shortcuts |
| `Core/RecorderController.cs` | Runs a recording: target choice, countdown, session, control bar, border, finishing |
| `Core/RecordingSession.cs` | Wraps ScreenRecorderLib: sources, encoder settings, audio, mute, camera overlay |
| `Core/AudioMeters.cs` | Live microphone and system audio levels, and the wave model (the mic wave ignores steady background sound) |
| `Core/Recordings.cs` | File naming, the list of recordings, thumbnails, durations, Recycle Bin, disk space checks |
| `Core/AppSettings.cs` | Settings, saved as XML in `%APPDATA%\Reelmark\settings.xml` |
| `Core/HotkeyManager.cs` | Global shortcuts (`RegisterHotKey`) |
| `Core/Native.cs` | Win32 helpers: window placement, hiding Reelmark's own windows from capture, rounded corners, DPI |
| `UI/ControlBarWindow` | The recording bar: time, mic and system sound waves (click to mute), discard and stop. Drag it anywhere; the position is remembered. |
| `UI/AreaSelectorWindow` | Drawing, moving and resizing the recording area on every screen |
| `UI/WindowPickerWindow` | Choosing a window to record |
| `UI/PreviewToast` | The card shown after a recording |
| `UI/LibraryWindow` | The Recordings window |
| `UI/SettingsWindow` | Settings |
| `UI/TrayIcon.cs` | The notification area icon and its menu |
| `Testing/` | The `--self-test` and `--screenshots` modes |

Reelmark's own windows (control bar, border, countdown) use `SetWindowDisplayAffinity(WDA_EXCLUDEFROMCAPTURE)`, so they never appear in recordings. Settings and errors are kept in `%APPDATA%\Reelmark`.
