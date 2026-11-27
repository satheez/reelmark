import AppKit
@preconcurrency import AVFoundation
import SwiftUI

// MARK: - Shortcut recorder

struct ShortcutRecorderView: View {
    let action: HotkeyAction
    @State private var shortcut: Shortcut?
    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button {
                isRecording ? stopRecording() : startRecording()
            } label: {
                Text(isRecording ? "Type shortcut…" : (shortcut?.display ?? "None"))
                    .font(.system(.body, design: .rounded).weight(.medium))
                    .foregroundStyle(isRecording ? Color.accentColor : (shortcut == nil ? .secondary : .primary))
                    .frame(minWidth: 110)
            }
            .help(isRecording ? "Press Esc to cancel" : "Click to change")

            Button {
                if shortcut == action.defaultShortcut {
                    ShortcutStore.set(nil, for: action)
                } else {
                    ShortcutStore.reset(action)
                }
                shortcut = ShortcutStore.shortcut(for: action)
            } label: {
                Image(systemName: shortcut == action.defaultShortcut ? "xmark.circle.fill" : "arrow.counterclockwise.circle.fill")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tertiary)
            .help(shortcut == action.defaultShortcut ? "Clear shortcut" : "Restore default")
        }
        .onAppear { shortcut = ShortcutStore.shortcut(for: action) }
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        isRecording = true
        HotkeyManager.shared.unregisterAll()   // so the current shortcut can be typed again
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {   // Esc
                stopRecording()
                return nil
            }
            if let new = Shortcut(event: event) {
                ShortcutStore.set(new, for: action)
                shortcut = new
                stopRecording()
            } else {
                NSSound.beep()   // needs a modifier key
            }
            return nil
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard isRecording else { return }
        isRecording = false
        HotkeyManager.shared.registerAll()
    }
}

// MARK: - Microphone level

@MainActor
final class MicLevelMonitor: NSObject, ObservableObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    @Published private(set) var level: Double = 0

    private var session: AVCaptureSession?
    private var output: AVCaptureAudioDataOutput?
    private var timer: Timer?
    private let queue = DispatchQueue(label: "dev.satheez.reelmark.meter")

    func start(deviceID: String?) {
        stop()
        let device = deviceID.flatMap { AVCaptureDevice(uniqueID: $0) } ?? AVCaptureDevice.default(for: .audio)
        guard let device, let input = try? AVCaptureDeviceInput(device: device) else { return }

        let session = AVCaptureSession()
        let output = AVCaptureAudioDataOutput()
        session.beginConfiguration()
        if session.canAddInput(input) { session.addInput(input) }
        if session.canAddOutput(output) { session.addOutput(output) }
        output.setSampleBufferDelegate(self, queue: queue)
        session.commitConfiguration()
        queue.async { session.startRunning() }
        self.session = session
        self.output = output

        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let session {
            queue.async { session.stopRunning() }
        }
        session = nil
        output = nil
        level = 0
    }

    private func poll() {
        guard let output else { return }
        let channels = output.connections.flatMap(\.audioChannels)
        let db = channels.map { Double($0.averagePowerLevel) }.max() ?? -160
        let target = max(0, min(1, (db + 50) / 50))   // −50 dB…0 dB → 0…1
        level = target > level ? target : level * 0.85 + target * 0.15
    }

    nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                                   from connection: AVCaptureConnection) {
        // Levels are read from the connection's audio channels; the samples themselves aren't needed.
    }
}

struct LevelMeter: View {
    let level: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(LinearGradient(colors: [.green, .green, .yellow, .red],
                                         startPoint: .leading, endPoint: .trailing))
                    .mask(alignment: .leading) {
                        Capsule().frame(width: geo.size.width * level)
                    }
            }
        }
        .animation(.linear(duration: 0.05), value: level)
    }
}
