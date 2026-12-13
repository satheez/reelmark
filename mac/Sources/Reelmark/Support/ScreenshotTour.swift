import AppKit
import SwiftUI

/// `REELMARK_SCREENSHOTS=<folder>`: shows Reelmark's windows one by one with sample content, saves a PNG of each
/// with `screencapture`, then quits. The GitHub build runs this to make the README pictures.
///
/// Start Reelmark with `REELMARK_SCREENSHOT_MODE=1` as well, so the floating panels can be captured, and with
/// `-saveFolder <folder of sample videos>`, so the Recordings window shows those instead of real recordings.
@MainActor
enum ScreenshotTour {
    static var folder: URL? {
        guard let path = ProcessInfo.processInfo.environment["REELMARK_SCREENSHOTS"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private static var log = ""

    static func run(into folder: URL) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        note("Screenshots into \(folder.path)", folder)
        let screen = NSScreen.main ?? NSScreen.screens[0]
        RecordingsStore.shared.start()

        // Settings, on the Video section.
        SettingsView.startSection = .video
        let hosting = NSHostingController(rootView: SettingsView())
        hosting.sceneBridgingOptions = [.all]
        let settings = NSWindow(contentViewController: hosting)
        settings.styleMask = [.titled, .closable, .fullSizeContentView]
        settings.toolbarStyle = .unified
        settings.title = "Video"
        settings.center()
        NSApp.activate()
        settings.makeKeyAndOrderFront(nil)
        await capture(settings, as: "mac-settings.png", in: folder)
        settings.orderOut(nil)

        // The Recordings window, with the sample videos.
        LibraryWindow.shared.show()
        try? await Task.sleep(for: .seconds(4))   // thumbnails load in the background
        if let library = NSApp.windows.first(where: { $0.title == "Recordings" && $0.isVisible }) {
            await capture(library, as: "mac-library.png", in: folder)
            library.orderOut(nil)
        } else {
            note("No Recordings window", folder)
        }

        // The recording bar, with moving sound waves.
        let meters = AudioMeterModel()
        meters.reset(mic: .live, system: .live)
        for step in 0..<AudioMeterModel.barCount {
            let t = Float(step)
            meters.push(systemDB: -30 + 12 * sin(t * 0.9), micDB: -36 + 18 * abs(sin(t * 0.55)))
        }
        RecorderController.shared.showDemoTime("1:24")
        let bar = FloatingPanel.make(ControlBarView(recorder: RecorderController.shared, meters: meters), movable: false)
        let visible = screen.visibleFrame
        bar.setFrameOrigin(NSPoint(x: visible.midX - bar.frame.width / 2, y: visible.minY + 40))
        bar.orderFrontRegardless()
        await capture(bar, as: "mac-recording-bar.png", in: folder)
        bar.orderOut(nil)
        RecorderController.shared.showDemoTime("0:00")

        // The preview card, for one of the sample videos.
        if let sample = RecordingsStore.shared.recordings.first {
            await PreviewPresenter.shared.show(url: sample.url, on: screen)
            try? await Task.sleep(for: .seconds(1))
            if let card = NSApp.windows.last(where: { $0 is NSPanel && $0.isVisible }) {
                await capture(card, as: "mac-preview.png", in: folder)
            } else {
                note("No preview card", folder)
            }
            PreviewPresenter.shared.close()
        } else {
            note("No sample recordings, so no preview card", folder)
        }

        note("Done", folder)
        NSApp.terminate(nil)
    }

    /// Saves one window, with its shadow, as a PNG.
    private static func capture(_ window: NSWindow, as name: String, in folder: URL) async {
        window.displayIfNeeded()
        try? await Task.sleep(for: .milliseconds(1500))
        let file = folder.appendingPathComponent(name)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-l\(window.windowNumber)", file.path]
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            process.terminationHandler = { _ in done.resume() }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                done.resume()
            }
        }
        let saved = FileManager.default.fileExists(atPath: file.path)
        note(saved ? "Saved \(name)" : "Could not save \(name)", folder)
    }

    private static func note(_ line: String, _ folder: URL) {
        log += line + "\n"
        try? log.write(to: folder.appendingPathComponent("screenshots.log"), atomically: true, encoding: .utf8)
    }
}
