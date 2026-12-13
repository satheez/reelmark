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

    /// Only for the README screenshots: shows a time on the recording bar without recording.
    func showDemoTime(_ text: String) { elapsedText = text }

    var isRecording: Bool { state == .recording }

    /// Live audio levels shown in the control bar.
    let meters = AudioMeterModel()

    private var engine: CaptureEngine?
    private var startDate: Date?
    private var timer: Timer?
    private var controlBar: NSPanel?
    private var controlBarMoveObserver: NSObjectProtocol?
    private var border: NSWindow?
    private var targetScreen: NSScreen?
    private let areaSelector = AreaSelector()
    private let cameraBubble = CameraBubble()
    private let keystrokes = KeystrokeOverlay()
    private var ticks = 0
    private var filterContext: FilterContext?
    private var isRefreshingFilter = false

    /// The file being written right now, so the recordings library can leave it out until it's finished.
    @Published private(set) var activeOutputURL: URL?
    private var pickerContinuation: CheckedContinuation<SCContentFilter?, Never>?

    /// What to record. Display targets are turned into a filter only after Reelmark's own
    /// on-screen controls exist, so they can be left out of the video.
    private enum Target {
        /// `area` is in the screen's local points (bottom-left origin); nil means the whole display.
        case display(NSScreen, area: NSRect?)
        case window(SCContentFilter)
    }

    /// What a whole-display filter leaves out, kept so the filter can be rebuilt while recording.
    private struct FilterOptions {
        /// Reelmark windows that belong in the video (camera bubble, keystroke overlay).
        var keptWindowIDs: [CGWindowID]
        var hideDesktopIcons: Bool
        var hideNotifications: Bool

        /// Finder or Notification Center is left out as a whole app, keeping only some of its windows.
        /// Windows those apps open mid-recording are only picked up by rebuilding the filter.
        var needsRefresh: Bool { hideDesktopIcons || hideNotifications }
    }

    private struct FilterContext {
        let screen: NSScreen
        let options: FilterOptions
        var keptIDs: Set<CGWindowID>
    }

    // MARK: - Entry points

    func recordFullScreen(on screen: NSScreen? = nil) {
        guard state == .idle, Permissions.ensureScreenRecording(), DiskSpace.confirmEnoughToStart() else { return }
        state = .preparing
        let screen = screen ?? NSScreen.underMouse
        Task { await startRecording(.display(screen, area: nil), screen: screen) }
    }

    func recordArea() {
        guard state == .idle, Permissions.ensureScreenRecording(), DiskSpace.confirmEnoughToStart() else { return }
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
        guard state == .idle, Permissions.ensureScreenRecording(), DiskSpace.confirmEnoughToStart() else { return }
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
        // The mic is captured whenever Reelmark may use it, so it can be switched on from the control bar
        // mid-recording. With "Microphone" off it starts muted and is recorded as silence until clicked.
        let captureMic = micAllowed || Permissions.microphoneStatus == .authorized
        let micStartsMuted = !Prefs.recordMicrophone

        // The camera bubble appears before the countdown, so the camera has warmed up by the
        // first frame and there's a moment to drag it into place. Window recordings capture only
        // that window, so the bubble couldn't appear in them.
        var showsCamera = false
        if Prefs.showCamera, case .display(let displayScreen, let area) = target, await Permissions.ensureCamera() {
            let region = area.map { $0.offsetBy(dx: displayScreen.frame.minX, dy: displayScreen.frame.minY) }
                ?? displayScreen.visibleFrame
            showsCamera = cameraBubble.show(in: region)
        }

        guard await CountdownOverlay.run(seconds: Prefs.countdown.rawValue, on: screen) else {
            cameraBubble.hide()
            state = .idle
            return
        }

        // Put the control bar and border on screen first, so the filter below can leave them out.
        targetScreen = screen
        elapsedText = "0:00"
        meters.reset(
            mic: captureMic ? (micStartsMuted ? .muted : .live) : (Prefs.recordMicrophone ? .denied : .off),
            // System audio is always captured so it can be switched on mid-recording; "off" starts it muted.
            system: Prefs.recordSystemAudio ? .live : .muted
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

        // The keystroke overlay, like the camera, is kept in display recordings only.
        var showsKeystrokes = false
        if Prefs.showKeystrokes, case .display(let displayScreen, let area) = target {
            let region = area.map { $0.offsetBy(dx: displayScreen.frame.minX, dy: displayScreen.frame.minY) }
                ?? displayScreen.frame
            showsKeystrokes = keystrokes.show(in: region, floorY: displayScreen.visibleFrame.minY + 84)
        }

        do {
            let filter: SCContentFilter
            var sourceRect: CGRect?
            let sourcePoints: CGSize
            let scale: CGFloat

            switch target {
            case .display(let screen, let area):
                let options = FilterOptions(
                    keptWindowIDs: [showsCamera ? cameraBubble.windowID : nil,
                                    showsKeystrokes ? keystrokes.windowID : nil].compactMap { $0 },
                    hideDesktopIcons: Prefs.hideDesktopIcons,
                    hideNotifications: Prefs.hideNotifications
                )
                let content = try await Self.shareableContent()
                guard let built = Self.displayFilter(for: screen, in: content, options: options) else {
                    throw CaptureError.unavailable("That display isn't available. Try again.")
                }
                filter = built.filter
                filterContext = FilterContext(screen: screen, options: options, keptIDs: built.keptIDs)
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
            let outputURL = try FileNamer.nextURL(extension: format.fileExtension)
            activeOutputURL = outputURL
            let request = CaptureRequest(
                filter: filter,
                sourceRect: sourceRect,
                plan: EncodingPlan(sourcePoints: sourcePoints, scale: scale),
                fileType: format.fileType,
                outputURL: outputURL,
                showsCursor: Prefs.showCursor,
                showsClicks: Prefs.highlightClicks,
                captureSystemAudio: true,
                captureMicrophone: captureMic,
                microphoneID: Prefs.microphoneID,
                systemAudioStartsMuted: meters.system == .muted,
                microphoneStartsMuted: meters.mic == .muted
            )
            let engine = CaptureEngine(request: request)
            engine.onUnexpectedStop = { [weak self] _ in
                Task { await self?.stop() }
            }
            try await engine.start()
            self.engine = engine
            // Apply anything clicked in the control bar while the engine was starting.
            engine.setMuted(meters.system == .muted, .system)
            engine.setMuted(meters.mic == .muted, .microphone)
        } catch {
            fail(error)
            return
        }

        playSound("Tink")
        ticks = 0
        startDate = Date()
        state = .recording
        startTimer()
    }

    // MARK: - Mute

    /// Mutes or unmutes one audio source mid-recording. A muted source is recorded as silence.
    func toggleMute(_ source: AudioLevelTap.Source) {
        guard state == .recording || state == .preparing else { return }
        guard let muted = meters.toggle(source) else { return }
        engine?.setMuted(muted, source)
    }

    // MARK: - Stop

    func stop() async {
        guard state == .recording, let engine else { return }
        state = .finishing
        tearDownRecordingUI()
        do {
            let url = try await engine.stop()
            self.engine = nil
            activeOutputURL = nil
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
        activeOutputURL = nil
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
        // The window itself isn't "movable by background", so a click on the mic or speaker never turns
        // into a drag. The bar's empty parts drag it instead (see WindowDragArea).
        let panel = FloatingPanel.make(ControlBarView(recorder: self, meters: meters), movable: false)
        let visible = screen.visibleFrame
        var origin = NSPoint(x: visible.midX - panel.frame.width / 2, y: visible.minY + 20)
        // Put it back where it was last dragged to, if that spot is on this screen.
        if let offset = Prefs.controlBarOffset {
            let saved = NSRect(origin: NSPoint(x: visible.minX + offset.x, y: visible.minY + offset.y),
                               size: panel.frame.size)
            if visible.contains(saved) { origin = saved.origin }
        }
        panel.setFrameOrigin(origin)
        panel.orderFrontRegardless()
        controlBar = panel
        controlBarMoveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: panel, queue: .main
        ) { [weak panel] _ in
            MainActor.assumeIsolated {
                guard let panel, let visible = panel.screen?.visibleFrame else { return }
                Prefs.controlBarOffset = NSPoint(x: panel.frame.minX - visible.minX, y: panel.frame.minY - visible.minY)
            }
        }
    }

    private func tearDownRecordingUI() {
        timer?.invalidate()
        timer = nil
        if let controlBarMoveObserver { NotificationCenter.default.removeObserver(controlBarMoveObserver) }
        controlBarMoveObserver = nil
        controlBar?.orderOut(nil)
        controlBar = nil
        border?.orderOut(nil)
        border = nil
        cameraBubble.hide()
        keystrokes.hide()
        filterContext = nil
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
            meters.push(systemDB: levels.system, micDB: levels.microphone)
        }

        // Every 2 seconds, let windows that Finder or Notification Center opened since the start
        // into the video (a new Finder window, or a banner when notifications aren't hidden).
        if ticks % 40 == 0 { refreshFilterIfNeeded() }

        // Check free space every 5 seconds; stop and keep the recording before the disk fills up.
        ticks += 1
        if ticks % 100 == 0, state == .recording, DiskSpace.isCriticallyLow {
            stopForLowDiskSpace()
        }
    }

    private func refreshFilterIfNeeded() {
        guard let context = filterContext, context.options.needsRefresh, !isRefreshingFilter,
              state == .recording, let engine else { return }
        isRefreshingFilter = true
        Task {
            defer { isRefreshingFilter = false }
            guard let content = try? await Self.shareableContent(),
                  let built = Self.displayFilter(for: context.screen, in: content, options: context.options),
                  built.keptIDs != filterContext?.keptIDs,
                  state == .recording, self.engine === engine else { return }
            filterContext?.keptIDs = built.keptIDs
            await engine.updateFilter(built.filter)
        }
    }

    private func stopForLowDiskSpace() {
        Task {
            await stop()
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Recording stopped: disk almost full"
            alert.informativeText = "Reelmark saved everything recorded so far. Free up some space before recording again."
            NSApp.activate()
            alert.runModal()
        }
    }

    private func playSound(_ name: String) {
        guard Prefs.playSounds else { return }
        NSSound(named: NSSound.Name(name))?.play()
    }

    private func fail(_ error: Error) {
        tearDownRecordingUI()
        activeOutputURL = nil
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

    /// Whole-display filter. Leaves out Reelmark's own windows (control bar, border, preview) except
    /// the ones that belong in the video, and optionally notifications and the desktop icons.
    ///
    /// Apps are excluded as a whole, because that also covers windows they open later: a notification
    /// banner is a new window, so excluding today's windows one by one would miss it. Finder and
    /// Notification Center are excluded this way too, with the windows that should stay listed as
    /// exceptions. Their desktop windows (icons, widgets) sit in negative window layers, below normal windows.
    private static func displayFilter(for screen: NSScreen, in content: SCShareableContent,
                                      options: FilterOptions) -> (filter: SCContentFilter, keptIDs: Set<CGWindowID>)? {
        guard let display = content.displays.first(where: { $0.displayID == screen.displayID }) else { return nil }
        let pid = ProcessInfo.processInfo.processIdentifier
        func isOwn(_ app: SCRunningApplication?) -> Bool {
            guard let app else { return false }
            return app.processID == pid || app.bundleIdentifier == Bundle.main.bundleIdentifier
        }

        let finder = "com.apple.finder"
        let notificationCenter = "com.apple.notificationcenterui"   // banners, and the desktop widgets
        var hiddenApps: Set<String> = []
        if options.hideNotifications || options.hideDesktopIcons { hiddenApps.insert(notificationCenter) }
        if options.hideDesktopIcons { hiddenApps.insert(finder) }

        let excludedApps = content.applications.filter { isOwn($0) || hiddenApps.contains($0.bundleIdentifier) }
        let kept = content.windows.filter { window in
            if options.keptWindowIDs.contains(window.windowID) { return true }
            guard let bundleID = window.owningApplication?.bundleIdentifier, hiddenApps.contains(bundleID) else {
                return false
            }
            let onDesktop = window.windowLayer < 0
            switch bundleID {
            case finder: return !onDesktop   // Finder windows stay; the desktop icons go
            case notificationCenter: return onDesktop ? !options.hideDesktopIcons : !options.hideNotifications
            default: return false
            }
        }
        let keptIDs = Set(kept.map(\.windowID))

        guard excludedApps.contains(where: { isOwn($0) }) else {
            // Reelmark isn't in the app list (unexpected): leave out its windows one by one instead.
            let ownWindows = content.windows.filter { isOwn($0.owningApplication) && !keptIDs.contains($0.windowID) }
            return (SCContentFilter(display: display, excludingWindows: ownWindows), keptIDs)
        }
        return (SCContentFilter(display: display, excludingApplications: excludedApps, exceptingWindows: kept), keptIDs)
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
