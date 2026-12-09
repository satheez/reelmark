import AppKit
import SwiftUI

// MARK: - Audio meter model

/// Recent audio levels for the control bar. Fed about 20 times a second while recording.
///
/// The system-audio wave shows the sound as it is. The microphone wave follows your voice: it ignores
/// steady background sound (a fan, the room, music playing from the speakers, which the mic does hear)
/// by tracking that background and only showing what rises clearly above it, so the wave goes up when you
/// talk and drops when you stop.
@MainActor
final class AudioMeterModel: ObservableObject {
    enum SourceState: Equatable {
        case live
        case muted    // being recorded as silence; click to unmute
        case off      // not captured in this recording (microphone turned off before starting)
        case denied   // turned on, but macOS hasn't given Reelmark access
    }

    static let barCount = 14

    @Published private(set) var mic: SourceState = .off
    @Published private(set) var system: SourceState = .off
    @Published private(set) var micLevels = [Float](repeating: 0, count: barCount)
    @Published private(set) var systemLevels = [Float](repeating: 0, count: barCount)

    private var micSmoothed: Float = 0
    private var systemSmoothed: Float = 0
    /// Estimated steady background level at the mic, in dBFS.
    private var micBackground: Float = -70

    func reset(mic: SourceState, system: SourceState) {
        self.mic = mic
        self.system = system
        micSmoothed = 0
        systemSmoothed = 0
        micBackground = -70
        micLevels = Array(repeating: 0, count: Self.barCount)
        systemLevels = Array(repeating: 0, count: Self.barCount)
    }

    /// Switches a source between live and muted. Returns the new muted state, or nil if it can't be switched.
    func toggle(_ source: AudioLevelTap.Source) -> Bool? {
        switch source {
        case .system:
            guard system == .live || system == .muted else { return nil }
            system = system == .live ? .muted : .live
            systemSmoothed = 0
            systemLevels = Array(repeating: 0, count: Self.barCount)
            return system == .muted
        case .microphone:
            guard mic == .live || mic == .muted else { return nil }
            mic = mic == .live ? .muted : .live
            micSmoothed = 0
            micLevels = Array(repeating: 0, count: Self.barCount)
            return mic == .muted
        }
    }

    /// Levels in dBFS, as measured from the audio being recorded.
    func push(systemDB: Float, micDB: Float) {
        let systemLevel = Self.normalize(systemDB, floor: -50, ceiling: -8)

        trackMicBackground(micDB)
        let gate = max(micBackground + 9, -50)   // a voice must be clearly louder than the background
        let micLevel = Self.normalize(micDB, floor: gate, ceiling: max(gate + 26, -8))

        // Rise at once, fall quickly, so the wave stops soon after the sound does.
        micSmoothed = max(micLevel, micSmoothed * 0.55)
        systemSmoothed = max(systemLevel, systemSmoothed * 0.55)
        if mic == .live { micLevels = Array(micLevels.dropFirst()) + [micSmoothed] }
        if system == .live { systemLevels = Array(systemLevels.dropFirst()) + [systemSmoothed] }
    }

    /// Follows the mic level down quickly and up slowly. Speech comes and goes with short pauses, so the
    /// estimate stays under it; steady sound like music doesn't pause, so the estimate climbs to meet it
    /// within a couple of seconds.
    private func trackMicBackground(_ db: Float) {
        guard mic == .live, db > AudioLevelTap.silence else { return }
        if db < micBackground {
            micBackground += (db - micBackground) * 0.25
        } else {
            micBackground += max((db - micBackground) * 0.03, 0.05)
        }
    }

    private static func normalize(_ db: Float, floor: Float, ceiling: Float) -> Float {
        min(max((db - floor) / (ceiling - floor), 0), 1)
    }
}

// MARK: - Control bar

/// Floating bar shown while recording: status, live audio, and controls, each in its own group.
struct ControlBarView: View {
    @ObservedObject var recorder: RecorderController
    @ObservedObject var meters: AudioMeterModel
    @State private var pulse = false
    @State private var confirmingDiscard = false
    @State private var discardReset: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 10) {
            status
            audio
            controls
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        // Empty parts of the bar move it; the buttons on top still get their clicks.
        .background(WindowDragArea())
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.08), lineWidth: 1))
        .environment(\.colorScheme, .dark)
        .padding(6)
        .animation(.snappy(duration: 0.2), value: confirmingDiscard)
    }

    // Recording dot and elapsed time. Swaps to a prompt while a discard waits for confirmation.
    // Not clickable, so dragging here moves the bar.
    private var status: some View {
        HStack(spacing: 8) {
            Image(systemName: "ellipsis")
                .rotationEffect(.degrees(90))
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.tertiary)
                .frame(width: 8)
            Circle()
                .fill(.red)
                .frame(width: 9, height: 9)
                .opacity(pulse ? 0.35 : 1)
                .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
                .onAppear { pulse = true }

            Group {
                if confirmingDiscard {
                    Text("Discard?").foregroundStyle(.red)
                } else {
                    Text(recorder.elapsedText).monospacedDigit()
                }
            }
            .font(.system(size: 14, weight: .medium, design: .rounded))
            .frame(width: 62, alignment: .leading)
        }
        .allowsHitTesting(false)
    }

    // One chip per audio source, grouped in a recessed pill.
    private var audio: some View {
        HStack(spacing: 2) {
            AudioSourceChip(kind: .microphone, state: meters.mic, levels: meters.micLevels) {
                recorder.toggleMute(.microphone)
            }
            AudioSourceChip(kind: .system, state: meters.system, levels: meters.systemLevels) {
                recorder.toggleMute(.system)
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 30)
        .background(.white.opacity(0.07), in: Capsule())
    }

    private var controls: some View {
        HStack(spacing: 4) {
            Button(action: discardTapped) {
                Image(systemName: confirmingDiscard ? "trash.fill" : "trash")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(confirmingDiscard ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(confirmingDiscard ? Color.red.opacity(0.85) : .clear))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(confirmingDiscard ? "Click again to delete this recording" : "Discard recording")

            Button {
                Task { await recorder.stop() }
            } label: {
                Image(systemName: "stop.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(.red))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(Self.stopHelp)
        }
    }

    /// Discarding needs a second click within 3 seconds, so a stray click can't lose a recording.
    private func discardTapped() {
        discardReset?.cancel()
        if confirmingDiscard {
            confirmingDiscard = false
            Task { await recorder.cancel() }
        } else {
            confirmingDiscard = true
            discardReset = Task {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                confirmingDiscard = false
            }
        }
    }

    private static var stopHelp: String {
        if let shortcut = ShortcutStore.shortcut(for: .stop) {
            return "Stop and save (\(shortcut.display))"
        }
        return "Stop and save"
    }
}

// MARK: - Dragging the bar

/// Sits behind the bar's contents. A click that lands here (not on a button) drags the window.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView {
        let view = DragView()
        view.toolTip = "Drag to move"
        return view
    }
    func updateNSView(_ nsView: DragView, context: Context) {}

    final class DragView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

// MARK: - Audio source chip

private struct AudioSourceChip: View {
    enum Kind { case microphone, system }

    let kind: Kind
    let state: AudioMeterModel.SourceState
    let levels: [Float]
    let onToggle: () -> Void
    @State private var hovering = false

    private var canToggle: Bool { state == .live || state == .muted }

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(iconStyle)
                    .frame(width: 14)
                    .contentTransition(.symbolEffect(.replace))
                if canToggle {
                    // Stays in place while muted (flat and faded) so the bar doesn't change width.
                    Waveform(levels: levels)
                        .frame(width: 44, height: 18)
                        .opacity(state == .muted ? 0.3 : 1)
                }
            }
            .padding(.horizontal, 6)
            .frame(height: 26)
            .background(Capsule().fill(.white.opacity(hovering && canToggle ? 0.12 : 0)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .help(help)
    }

    private var icon: String {
        switch (kind, state) {
        case (.microphone, .live): "mic.fill"
        case (.microphone, _): "mic.slash.fill"
        case (.system, .live): "speaker.wave.2.fill"
        case (.system, _): "speaker.slash.fill"
        }
    }

    private var iconStyle: AnyShapeStyle {
        switch state {
        case .live: (levels.last ?? 0) > 0.08 ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary)
        case .muted: AnyShapeStyle(Color.red)
        case .off: AnyShapeStyle(.tertiary)
        case .denied: AnyShapeStyle(Color.orange)
        }
    }

    private var help: String {
        switch (kind, state) {
        case (.microphone, .live): "Recording your microphone. Click to mute."
        case (.microphone, .muted): "Microphone muted. Click to unmute."
        case (.microphone, .off): "Reelmark doesn't have microphone access yet. Turn on Microphone in the menu bar to allow it."
        case (.microphone, .denied): "Microphone access is off for Reelmark in System Settings → Privacy & Security."
        case (.system, .live): "Recording sound from your Mac. Click to mute."
        case (.system, _): "System audio muted. Click to unmute."
        }
    }
}

/// Scrolling bar waveform: newest level on the right, older bars fade out to the left.
private struct Waveform: View {
    let levels: [Float]

    var body: some View {
        Canvas { context, size in
            let count = levels.count
            guard count > 0 else { return }
            let spacing: CGFloat = 1.5
            let barWidth = (size.width - spacing * CGFloat(count - 1)) / CGFloat(count)
            for (i, level) in levels.enumerated() {
                let height = max(barWidth, CGFloat(level) * size.height)
                let rect = CGRect(x: CGFloat(i) * (barWidth + spacing), y: (size.height - height) / 2,
                                  width: barWidth, height: height)
                let age = 0.35 + 0.65 * Double(i + 1) / Double(count)
                let strength = 0.4 + 0.6 * Double(level)
                context.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2),
                             with: .color(.white.opacity(age * strength)))
            }
        }
    }
}
