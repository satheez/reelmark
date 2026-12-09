import AppKit
import AVFoundation
import Combine
import ServiceManagement
import SwiftUI

// MARK: - General

struct GeneralPane: View {
    @AppStorage(Keys.countdown) private var countdown: Countdown = .three
    @AppStorage(Keys.playSounds) private var playSounds = true
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var screenGranted = Permissions.hasScreenRecording
    @State private var micStatus = Permissions.microphoneStatus
    @State private var cameraStatus = Permissions.cameraStatus
    @State private var inputMonitoring = Permissions.hasInputMonitoring

    var body: some View {
        Form {
            Section {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        do {
                            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch {
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
            }

            Section("Recording") {
                Picker(selection: $countdown) {
                    ForEach(Countdown.allCases) { Text($0.label).tag($0) }
                } label: {
                    Text("Countdown")
                    Text("A moment to get ready before recording starts.")
                }
                .pickerStyle(.segmented)

                Toggle(isOn: $playSounds) {
                    Text("Play sounds")
                    Text("A short sound when recording starts and stops.")
                }
            }

            Section("Permissions") {
                PermissionStatusRow(title: "Screen Recording", granted: screenGranted,
                                    action: Permissions.openScreenRecordingSettings)
                PermissionStatusRow(title: "Microphone", granted: micStatus == .authorized,
                                    action: Permissions.openMicrophoneSettings)
                PermissionStatusRow(title: "Camera", granted: cameraStatus == .authorized,
                                    action: Permissions.openCameraSettings)
                PermissionStatusRow(title: "Input Monitoring (keystrokes)", granted: inputMonitoring,
                                    action: Permissions.openInputMonitoringSettings)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            screenGranted = Permissions.hasScreenRecording
            micStatus = Permissions.microphoneStatus
            cameraStatus = Permissions.cameraStatus
            inputMonitoring = Permissions.hasInputMonitoring
        }
    }
}

private struct PermissionStatusRow: View {
    let title: String
    let granted: Bool
    let action: () -> Void

    var body: some View {
        LabeledContent(title) {
            if granted {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Button("Open System Settings", action: action)
            }
        }
    }
}

// MARK: - Capture

struct CapturePane: View {
    @AppStorage(Keys.showCursor) private var showCursor = true
    @AppStorage(Keys.highlightClicks) private var highlightClicks = false
    @AppStorage(Keys.showAreaBorder) private var showAreaBorder = true
    @AppStorage(Keys.rememberArea) private var rememberArea = true
    @AppStorage(Keys.hideDesktopIcons) private var hideDesktopIcons = false
    @AppStorage(Keys.hideNotifications) private var hideNotifications = true
    @AppStorage(Keys.showKeystrokes) private var showKeystrokes = false
    @AppStorage(Keys.keystrokeMode) private var keystrokeMode: KeystrokeMode = .shortcuts
    @State private var inputMonitoring = Permissions.hasInputMonitoring
    private let refresh = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section("Pointer") {
                Toggle("Show pointer", isOn: $showCursor)
                Toggle(isOn: $highlightClicks) {
                    Text("Highlight clicks")
                    Text("Draws a circle wherever you click.")
                }
                .disabled(!showCursor)
            }

            Section("Desktop") {
                Toggle(isOn: $hideNotifications) {
                    Text("Hide notifications")
                    Text("Notification banners don't appear in the video. You still see them on screen.")
                }
                Toggle(isOn: $hideDesktopIcons) {
                    Text("Hide desktop icons")
                    Text("Keeps files and widgets on your desktop out of the video. Your wallpaper still shows.")
                }
            }

            Section {
                Toggle(isOn: $showKeystrokes) {
                    Text("Show keystrokes")
                    Text("Shows the keys you press at the bottom of full-screen and area recordings.")
                }
                .onChange(of: showKeystrokes) { _, enabled in
                    if enabled { Permissions.requestInputMonitoring() }
                }
                if showKeystrokes {
                    Picker("Show", selection: $keystrokeMode) {
                        ForEach(KeystrokeMode.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if !inputMonitoring {
                        LabeledContent {
                            Button("Allow…", action: Permissions.requestInputMonitoring)
                        } label: {
                            Text("Input Monitoring access needed")
                            Text("Turn on Reelmark in System Settings, then quit and reopen Reelmark.")
                        }
                    }
                }
            } header: {
                Text("Keystrokes")
            } footer: {
                Text("“Shortcuts only” shows combinations like ⌘C and keys like esc or the arrows, but not your typing. Passwords never appear: macOS keeps them from other apps.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Area recording") {
                Toggle(isOn: $rememberArea) {
                    Text("Remember last area")
                    Text("Starts with the area you used last time. Press Return to record it.")
                }
            }

            Section("While recording") {
                Toggle(isOn: $showAreaBorder) {
                    Text("Blinking border")
                    Text("Outlines the screen or area being recorded. It isn't included in the video.")
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(refresh) { _ in
            if showKeystrokes { inputMonitoring = Permissions.hasInputMonitoring }
        }
    }
}

// MARK: - Video

struct VideoPane: View {
    @AppStorage(Keys.format) private var format: VideoFormat = .mp4
    @AppStorage(Keys.frameRate) private var frameRate: FrameRate = .fps30
    @AppStorage(Keys.quality) private var quality: Quality = .high
    @AppStorage(Keys.resolution) private var resolution: Resolution = .native
    @AppStorage(Keys.codec) private var codec: CodecChoice = .auto
    @AppStorage(Keys.useCustomBitrate) private var useCustomBitrate = false
    @AppStorage(Keys.customBitrateMbps) private var customBitrateMbps = 20
    @State private var showAdvanced = false

    private var plan: EncodingPlan {
        let screen = NSScreen.main ?? NSScreen.screens[0]
        return EncodingPlan(sourcePoints: screen.frame.size, scale: screen.backingScaleFactor,
                            format: format, fps: frameRate, quality: quality, resolution: resolution,
                            codecChoice: codec, customBitrateMbps: useCustomBitrate ? customBitrateMbps : nil)
    }

    var body: some View {
        Form {
            Section {
                Picker(selection: $format) {
                    ForEach(VideoFormat.allCases) { Text($0.label).tag($0) }
                } label: {
                    Text("Format")
                    Text(format == .mp4 ? "Plays everywhere." : "Smaller files. Best for Apple apps.")
                }
                .pickerStyle(.segmented)

                Picker(selection: $frameRate) {
                    ForEach(FrameRate.allCases) { Text("\($0.label) fps").tag($0) }
                } label: {
                    Text("Frame rate")
                    Text(frameRate == .fps60 ? "Smooth scrolling and animation." : "Right for tutorials and demos.")
                }
                .pickerStyle(.segmented)

                Picker(selection: $quality) {
                    ForEach(Quality.allCases) { Text($0.label).tag($0) }
                } label: {
                    Text("Quality")
                    Text("Higher quality makes bigger files.")
                }
                .pickerStyle(.segmented)
                .disabled(useCustomBitrate)

                Picker(selection: $resolution) {
                    ForEach(Resolution.allCases) { Text($0.label).tag($0) }
                } label: {
                    Text("Resolution")
                    Text(resolution == .native ? "Keeps text sharp on Retina displays." : "Scales down to save space.")
                }
                .pickerStyle(.segmented)
            } footer: {
                estimate
            }

            Section {
                DisclosureGroup("Advanced", isExpanded: $showAdvanced) {
                    Picker("Codec", selection: $codec) {
                        ForEach(CodecChoice.allCases) { Text($0.label).tag($0) }
                    }
                    Toggle("Set bitrate manually", isOn: $useCustomBitrate)
                    if useCustomBitrate {
                        Stepper(value: $customBitrateMbps, in: 1...150, step: 1) {
                            LabeledContent("Bitrate", value: "\(customBitrateMbps) Mbps")
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var estimate: some View {
        let p = plan
        let codecName = p.codec == .hevc ? "HEVC" : "H.264"
        let mbps = Double(p.bitrate) / 1_000_000
        let size = ByteCountFormatter.string(fromByteCount: p.estimatedBytesPer10Minutes, countStyle: .file)
        return VStack(alignment: .leading, spacing: 2) {
            Text("Full screen: \(Int(p.pixelSize.width)) × \(Int(p.pixelSize.height)) · \(codecName) · \(mbps, specifier: "%.0f") Mbps")
            Text("Up to about \(size) per 10 minutes. Mostly still screens use much less.")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

// MARK: - Audio

struct AudioPane: View {
    @AppStorage(Keys.recordSystemAudio) private var recordSystemAudio = true
    @AppStorage(Keys.recordMicrophone) private var recordMicrophone = false
    @AppStorage(Keys.microphoneID) private var microphoneID = ""
    @State private var micStatus = Permissions.microphoneStatus
    @StateObject private var meter = MicLevelMonitor()
    @State private var devices: [AVCaptureDevice] = []

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $recordSystemAudio) {
                    Text("Record system audio")
                    Text("Sound from apps and videos playing on your Mac.")
                }
            }

            Section {
                Toggle(isOn: $recordMicrophone) {
                    Text("Record microphone")
                    Text("Your voice, mixed into the same audio track.")
                }
                .onChange(of: recordMicrophone) { _, enabled in
                    guard enabled else { meter.stop(); return }
                    Task {
                        _ = await Permissions.ensureMicrophone()
                        micStatus = Permissions.microphoneStatus
                        restartMeter()
                    }
                }

                if recordMicrophone {
                    if micStatus == .denied || micStatus == .restricted {
                        LabeledContent("Microphone access is off") {
                            Button("Open System Settings", action: Permissions.openMicrophoneSettings)
                        }
                    } else {
                        Picker("Microphone", selection: $microphoneID) {
                            Text("System default").tag("")
                            ForEach(devices, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
                        }
                        .onChange(of: microphoneID) { _, _ in restartMeter() }

                        LabeledContent("Input level") {
                            LevelMeter(level: meter.level)
                                .frame(width: 180, height: 6)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            devices = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external],
                                                       mediaType: .audio, position: .unspecified).devices
            micStatus = Permissions.microphoneStatus
            restartMeter()
        }
        .onDisappear { meter.stop() }
    }

    private func restartMeter() {
        guard recordMicrophone, micStatus == .authorized else { meter.stop(); return }
        meter.start(deviceID: microphoneID.isEmpty ? nil : microphoneID)
    }
}

// MARK: - Camera

struct CameraPane: View {
    @AppStorage(Keys.showCamera) private var showCamera = false
    @AppStorage(Keys.cameraID) private var cameraID = ""
    @AppStorage(Keys.cameraSize) private var size: CameraSize = .medium
    @AppStorage(Keys.mirrorCamera) private var mirror = true
    @State private var status = Permissions.cameraStatus
    @State private var devices: [AVCaptureDevice] = []

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $showCamera) {
                    Text("Show camera")
                    Text("A round video of you in the corner of full-screen and area recordings.")
                }
                .onChange(of: showCamera) { _, enabled in
                    guard enabled else { return }
                    Task {
                        _ = await Permissions.ensureCamera()
                        status = Permissions.cameraStatus
                    }
                }
            } footer: {
                Text("While recording, drag the bubble to move it and double-click it to change its size. Window recordings don't include the camera.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if showCamera {
                if status == .denied || status == .restricted {
                    Section {
                        LabeledContent("Camera access is off") {
                            Button("Open System Settings", action: Permissions.openCameraSettings)
                        }
                    }
                } else {
                    Section {
                        Picker("Camera", selection: $cameraID) {
                            Text("System default").tag("")
                            ForEach(devices, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
                        }
                        Picker("Size", selection: $size) {
                            ForEach(CameraSize.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        Toggle(isOn: $mirror) {
                            Text("Mirror")
                            Text("Shows you as in a mirror. Turn off if text behind you should read normally.")
                        }
                    }

                    if status == .authorized {
                        Section("Preview") {
                            HStack {
                                Spacer()
                                CameraPreview(deviceID: cameraID.isEmpty ? nil : cameraID, mirrored: mirror)
                                    .frame(width: 140, height: 140)
                                    .id("\(cameraID)-\(mirror)")
                                Spacer()
                            }
                            .padding(.vertical, 6)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            devices = CameraFeed.devices()
            status = Permissions.cameraStatus
        }
    }
}

// MARK: - Output

struct OutputPane: View {
    @AppStorage(Keys.saveFolder) private var saveFolder = Prefs.defaultSaveFolder.path
    @AppStorage(Keys.filenamePattern) private var pattern = "Reelmark {date} at {time}"
    @AppStorage(Keys.afterRecording) private var afterRecording: AfterRecording = .preview
    @AppStorage(Keys.format) private var format: VideoFormat = .mp4

    private var folderURL: URL { URL(fileURLWithPath: saveFolder, isDirectory: true) }

    var body: some View {
        Form {
            Section("Save recordings to") {
                LabeledContent {
                    HStack {
                        Button("Show") {
                            try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(folderURL)
                        }
                        Button("Change…", action: chooseFolder)
                    }
                } label: {
                    Label {
                        Text(folderURL.lastPathComponent)
                        Text((saveFolder as NSString).abbreviatingWithTildeInPath)
                    } icon: {
                        Image(systemName: "folder.fill").foregroundStyle(.teal)
                    }
                }
            }

            Section {
                TextField("File name", text: $pattern)
            } header: {
                Text("File name")
            } footer: {
                Text("Use {date} and {time}. Example: \(FileNamer.name(pattern: pattern)).\(format.fileExtension)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("After recording") {
                Picker("When a recording finishes", selection: $afterRecording) {
                    ForEach(AfterRecording.allCases) { Text($0.label).tag($0) }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.directoryURL = folderURL
        if panel.runModal() == .OK, let url = panel.url {
            saveFolder = url.path
        }
    }
}

// MARK: - Shortcuts

struct ShortcutsPane: View {
    var body: some View {
        Form {
            Section {
                ForEach(HotkeyAction.allCases) { action in
                    LabeledContent(action.title) {
                        ShortcutRecorderView(action: action)
                    }
                }
            } footer: {
                Text("Shortcuts work in any app. Pressing a record shortcut while recording also stops it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
