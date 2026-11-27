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
        HotkeyManager.shared.onAction = { RecorderController.shared.handle($0) }
        HotkeyManager.shared.registerAll()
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
        }

        Divider()

        Button("Open Recordings Folder") {
            let folder = Prefs.saveFolder
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(folder)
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
