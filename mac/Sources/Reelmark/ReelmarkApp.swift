import SwiftUI

@main
struct ReelmarkApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ObservedObject private var recorder = RecorderController.shared

    init() {
        Prefs.registerDefaults()
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContent(recorder: recorder)
        } label: {
            MenuBarLabel(recorder: recorder)
        }

        Settings {
            SettingsView()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var shortcutObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Screenshot mode for the README (see ScreenshotTour): no shortcuts, no welcome window.
        if let folder = ScreenshotTour.folder {
            Task { @MainActor in await ScreenshotTour.run(into: folder) }
            return
        }
        HotkeyManager.shared.onAction = { RecorderController.shared.handle($0) }
        HotkeyManager.shared.registerAll()
        RecordingsStore.shared.start()
        shortcutObserver = NotificationCenter.default.addObserver(forName: .shortcutsChanged, object: nil,
                                                                  queue: .main) { _ in
            MainActor.assumeIsolated { HotkeyManager.shared.registerAll() }
        }

        if !Permissions.hasScreenRecording || !UserDefaults.standard.bool(forKey: Keys.didShowWelcome) {
            WelcomeWindow.shared.show()
        }
    }
}

// MARK: - Menu bar

struct MenuBarLabel: View {
    @ObservedObject var recorder: RecorderController

    var body: some View {
        if recorder.isRecording {
            Text("\(Image(systemName: "stop.circle.fill")) \(recorder.elapsedText)")
                .monospacedDigit()
        } else {
            Image(systemName: "record.circle")
        }
    }
}

struct MenuContent: View {
    @ObservedObject var recorder: RecorderController
    @ObservedObject private var library = RecordingsStore.shared
    @AppStorage(Keys.recordMicrophone) private var recordMicrophone = false
    @AppStorage(Keys.recordSystemAudio) private var recordSystemAudio = true
    @AppStorage(Keys.showCamera) private var showCamera = false
    @AppStorage(Keys.showKeystrokes) private var showKeystrokes = false

    var body: some View {
        switch recorder.state {
        case .recording:
            Button("Stop Recording") { Task { await recorder.stop() } }
                .hotkeyHint(.stop)
            Button("Discard Recording") { Task { await recorder.cancel() } }
        case .preparing, .finishing:
            Text(recorder.state == .finishing ? "Saving…" : "Getting ready…")
        case .idle:
            Button("Record Full Screen") { recorder.recordFullScreen() }
                .hotkeyHint(.fullScreen)
            if NSScreen.screens.count > 1 {
                Menu("Record Display") {
                    ForEach(NSScreen.screens, id: \.displayID) { screen in
                        Button(screen.localizedName) { recorder.recordFullScreen(on: screen) }
                    }
                }
            }
            Button("Record Area") { recorder.recordArea() }
                .hotkeyHint(.area)
            Button("Record Window") { recorder.recordWindow() }
                .hotkeyHint(.window)

            Divider()

            // Quick switches for the next recording. Turning on the mic or camera asks for access if needed.
            Toggle("Microphone", isOn: Binding(
                get: { recordMicrophone },
                set: { on in
                    recordMicrophone = on
                    if on { Task { _ = await Permissions.ensureMicrophone() } }
                }
            ))
            Toggle("System Audio", isOn: $recordSystemAudio)
            Toggle("Camera", isOn: Binding(
                get: { showCamera },
                set: { on in
                    showCamera = on
                    if on { Task { _ = await Permissions.ensureCamera() } }
                }
            ))
            Toggle("Keystrokes", isOn: Binding(
                get: { showKeystrokes },
                set: { on in
                    showKeystrokes = on
                    if on { Permissions.requestInputMonitoring() }
                }
            ))
        }

        Divider()

        Button("Recordings…") { LibraryWindow.shared.show() }
        if !library.recordings.isEmpty {
            Menu("Recent") {
                ForEach(library.recordings.prefix(5)) { item in
                    Button(item.name) { NSWorkspace.shared.open(item.url) }
                }
            }
        }
        SettingsLink { Text("Settings…") }
            .keyboardShortcut(",")

        Divider()

        Button("Quit Reelmark") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

private extension View {
    /// Shows the global shortcut next to a menu item.
    @ViewBuilder
    func hotkeyHint(_ action: HotkeyAction) -> some View {
        if let shortcut = ShortcutStore.shortcut(for: action), let key = shortcut.keyEquivalent {
            keyboardShortcut(key, modifiers: shortcut.eventModifiers)
        } else {
            self
        }
    }
}
