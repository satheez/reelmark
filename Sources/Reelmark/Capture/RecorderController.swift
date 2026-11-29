import AppKit
import AVFoundation
import ScreenCaptureKit

/// Coordinates a recording from start to finish: picking what to record, the countdown,
/// the engine, the on-screen controls and what happens with the file afterwards.
@MainActor
final class RecorderController: NSObject, ObservableObject {
    static let shared = RecorderController()

    enum State { case idle, preparing, recording, finishing }

    @Published private(set) var state: State = .idle
    @Published private(set) var elapsedText = "0:00"

    var isRecording: Bool { state == .recording }

    /// Live audio levels shown in the control bar.
    let meters = AudioMeterModel()

    private var engine: CaptureEngine?
    private var startDate: Date?
    private var timer: Timer?
    private var controlBar: NSPanel?
    private var border: NSWindow?
    private var targetScreen: NSScreen?
    private let areaSelector = AreaSelector()
    private var pickerContinuation: CheckedContinuation<SCContentFilter?, Never>?

    /// What to record. Display targets are turned into a filter only after Reelmark's own
    /// on-screen controls exist, so they can be left out of the video.
    private enum Target {
        /// `area` is in the screen's local points (bottom-left origin); nil means the whole display.
        case display(NSScreen, area: NSRect?)
        case window(SCContentFilter)
    }

    // MARK: - Entry points

    func recordFullScreen(on screen: NSScreen? = nil) {
        guard state == .idle, Permissions.ensureScreenRecording() else { return }
        state = .preparing
        let screen = screen ?? NSScreen.underMouse
        Task { await startRecording(.display(screen, area: nil), screen: screen) }
    }

    func recordArea() {
        guard state == .idle, Permissions.ensureScreenRecording() else { return }
        state = .preparing
        let initial = Prefs.rememberArea ? Prefs.lastArea : nil
        areaSelector.begin(initialGlobalRect: initial) { [weak self] selection in
            guard let self else { return }
            guard let selection else { self.state = .idle; return }
            if Prefs.rememberArea { Prefs.lastArea = selection.globalRect }
            Task { await self.startRecording(.display(selection.screen, area: selection.rect), screen: selection.screen) }
        }
    }

    func recordWindow() {
        guard state == .idle, Permissions.ensureScreenRecording() else { return }
        state = .preparing
        Task {
            guard let filter = await pickWindow() else { state = .idle; return }
            await startRecording(.window(filter), screen: NSScreen.underMouse)
        }
    }

    /// Global shortcuts: a start shortcut while recording stops the recording instead.
    func handle(_ action: HotkeyAction) {
        switch (state, action) {
        case (.recording, _): Task { await stop() }
        case (.idle, .fullScreen): recordFullScreen()
        case (.idle, .area): recordArea()
        case (.idle, .window): recordWindow()
        case (.preparing, .stop): if areaSelector.isActive { areaSelector.cancel() }
        default: break
        }
    }

    // MARK: - Start

    private func startRecording(_ target: Target, screen: NSScreen) async {
        var micAllowed = false
        if Prefs.recordMicrophone { micAllowed = await Permissions.ensureMicrophone() }

        guard await CountdownOverlay.run(seconds: Prefs.countdown.rawValue, on: screen) else {
            state = .idle
            return
        }

        // Put the control bar and border on screen first, so the filter below can leave them out.
        targetScreen = screen
        elapsedText = "0:00"
        meters.reset(
            mic: Prefs.recordMicrophone ? (micAllowed ? .live : .denied) : .off,
            system: Prefs.recordSystemAudio ? .live : .off
        )
        showControlBar(on: screen)
        if Prefs.showAreaBorder, case .display(_, let area) = target {
            let window: RecordingBorderWindow
            if let area {
                window = RecordingBorderWindow(globalRect: area.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY),
                                               outside: true)
            } else {
                window = RecordingBorderWindow(globalRect: screen.frame, outside: false)
            }
            window.orderFrontRegardless()
            border = window
        }

        do {
            let filter: SCContentFilter
            var sourceRect: CGRect?
            let sourcePoints: CGSize
            let scale: CGFloat

            switch target {
            case .display(let screen, let area):
                let content = try await Self.shareableContent()
                guard let displayFilter = Self.displayFilter(for: screen, in: content) else {
                    throw CaptureError.unavailable("That display isn't available. Try again.")
                }
                filter = displayFilter
                scale = screen.backingScaleFactor
                if let r = area {
                    // ScreenCaptureKit wants display points with a top-left origin.
                    sourceRect = CGRect(x: r.minX, y: screen.frame.height - r.maxY, width: r.width, height: r.height)
                    sourcePoints = r.size
                } else {
                    sourcePoints = screen.frame.size
                }
            case .window(let windowFilter):
                filter = windowFilter
                scale = CGFloat(windowFilter.pointPixelScale)
                sourcePoints = windowFilter.contentRect.size
            }

            let format = Prefs.format
            let request = CaptureRequest(
                filter: filter,
                sourceRect: sourceRect,
                plan: EncodingPlan(sourcePoints: sourcePoints, scale: scale),
                fileType: format.fileType,
                outputURL: try FileNamer.nextURL(extension: format.fileExtension),
                showsCursor: Prefs.showCursor,
                showsClicks: Prefs.highlightClicks,
                captureSystemAudio: Prefs.recordSystemAudio,
                captureMicrophone: micAllowed,
                microphoneID: Prefs.microphoneID
            )
            let engine = CaptureEngine(request: request)
            engine.onUnexpectedStop = { [weak self] _ in
                Task { await self?.stop() }
            }
            try await engine.start()
            self.engine = engine
        } catch {
            fail(error)
            return
        }

        playSound("Tink")
        startDate = Date()
        state = .recording
        startTimer()
    }

    // MARK: - Stop

    func stop() async {
        guard state == .recording, let engine else { return }
        state = .finishing
        tearDownRecordingUI()
        do {
            let url = try await engine.stop()
            self.engine = nil
            state = .idle
            playSound("Glass")
            await deliver(url)
        } catch {
            self.engine = nil
            fail(error)
        }
    }

    func cancel() async {
        guard state == .recording, let engine else { return }
        state = .finishing
        tearDownRecordingUI()
        await engine.cancel()
        self.engine = nil
        state = .idle
    }

    private func deliver(_ url: URL) async {
        switch Prefs.afterRecording {
        case .preview:
            await PreviewPresenter.shared.show(url: url, on: targetScreen ?? NSScreen.underMouse)
        case .reveal:
            NSWorkspace.shared.activateFileViewerSelecting([url])
        case .nothing:
            break
        }
    }

    // MARK: - UI during recording

    private func showControlBar(on screen: NSScreen) {
        let panel = FloatingPanel.make(ControlBarView(recorder: self, meters: meters))
        let visible = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: visible.midX - panel.frame.width / 2, y: visible.minY + 20))
        panel.orderFrontRegardless()
        controlBar = panel
    }

    private func tearDownRecordingUI() {
        timer?.invalidate()
        timer = nil
        controlBar?.orderOut(nil)
        controlBar = nil
        border?.orderOut(nil)
        border = nil
    }

    /// One timer drives both the clock and the audio meters (20 updates a second).
    private func startTimer() {
        let timer = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        guard let startDate else { return }
        let s = Int(Date().timeIntervalSince(startDate))
        let text = s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
        if text != elapsedText { elapsedText = text }

        if let levels = engine?.levels.take() {
            meters.push(system: levels.system, microphone: levels.microphone)
        }
    }

    private func playSound(_ name: String) {
        guard Prefs.playSounds else { return }
        NSSound(named: NSSound.Name(name))?.play()
    }

    private func fail(_ error: Error) {
        tearDownRecordingUI()
        state = .idle
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Recording stopped"
        alert.informativeText = error.localizedDescription
        NSApp.activate()
        alert.runModal()
    }

    // MARK: - ScreenCaptureKit helpers

    private static func shareableContent() async throws -> SCShareableContent {
        // Include apps without normal windows, such as Reelmark itself (menu bar only).
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
    }

    /// Whole-display filter that leaves out Reelmark's own windows (control bar, border, preview).
    private static func displayFilter(for screen: NSScreen, in content: SCShareableContent) -> SCContentFilter? {
        guard let display = content.displays.first(where: { $0.displayID == screen.displayID }) else { return nil }
        let pid = ProcessInfo.processInfo.processIdentifier
        let ownApp = content.applications.filter {
            $0.processID == pid || $0.bundleIdentifier == Bundle.main.bundleIdentifier
        }
        if !ownApp.isEmpty {
            // Excluding the app also covers windows Reelmark opens later.
            return SCContentFilter(display: display, excludingApplications: ownApp, exceptingWindows: [])
        }
        let ownWindows = content.windows.filter { $0.owningApplication?.processID == pid }
        return SCContentFilter(display: display, excludingWindows: ownWindows)
    }

    private func pickWindow() async -> SCContentFilter? {
        let picker = SCContentSharingPicker.shared
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = [.singleWindow]
        if let id = Bundle.main.bundleIdentifier { config.excludedBundleIDs = [id] }
        picker.defaultConfiguration = config
        picker.add(self)
        picker.isActive = true
        return await withCheckedContinuation { continuation in
            pickerContinuation = continuation
            picker.present()
        }
    }

    private func resolvePicker(with filter: SCContentFilter?) {
        let picker = SCContentSharingPicker.shared
        picker.remove(self)
        picker.isActive = false
        pickerContinuation?.resume(returning: filter)
        pickerContinuation = nil
    }
}

extension RecorderController: SCContentSharingPickerObserver {
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter,
                                          for stream: SCStream?) {
        Task { @MainActor in self.resolvePicker(with: filter) }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in self.resolvePicker(with: nil) }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in
            self.resolvePicker(with: nil)
            self.fail(error)
        }
    }
}

// MARK: - Helpers

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    static var underMouse: NSScreen {
        let mouse = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? main ?? screens[0]
    }
}

enum FileNamer {
    static func name(pattern: String, date: Date = Date()) -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd"
        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "HH.mm.ss"
        var name = pattern
            .replacingOccurrences(of: "{date}", with: dateFormatter.string(from: date))
            .replacingOccurrences(of: "{time}", with: timeFormatter.string(from: date))
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: ".")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name.hasPrefix(".") { name = "Reelmark " + name }
        return name
    }

    static func nextURL(extension ext: String) throws -> URL {
        let folder = Prefs.saveFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = name(pattern: Prefs.filenamePattern)
        var url = folder.appendingPathComponent(base).appendingPathExtension(ext)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) (\(n))").appendingPathExtension(ext)
            n += 1
        }
        return url
    }
}
