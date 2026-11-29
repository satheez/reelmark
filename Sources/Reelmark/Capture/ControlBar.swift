import SwiftUI

// MARK: - Audio meter model

/// Recent audio levels for the control bar. Fed about 20 times a second while recording.
@MainActor
final class AudioMeterModel: ObservableObject {
    enum SourceState: Equatable {
        case live
        case off      // turned off in Settings
        case denied   // turned on, but macOS hasn't given Reelmark access
    }

    static let barCount = 14

    @Published private(set) var mic: SourceState = .off
    @Published private(set) var system: SourceState = .off
    @Published private(set) var micLevels = [Float](repeating: 0, count: barCount)
    @Published private(set) var systemLevels = [Float](repeating: 0, count: barCount)

    private var micSmoothed: Float = 0
    private var systemSmoothed: Float = 0

    func reset(mic: SourceState, system: SourceState) {
        self.mic = mic
        self.system = system
        micSmoothed = 0
        systemSmoothed = 0
        micLevels = Array(repeating: 0, count: Self.barCount)
        systemLevels = Array(repeating: 0, count: Self.barCount)
    }

    func push(system newSystem: Float, microphone newMic: Float) {
        // Rise at once, fall gently, so the wave reads as speech rather than flicker.
        micSmoothed = max(newMic, micSmoothed * 0.72)
        systemSmoothed = max(newSystem, systemSmoothed * 0.72)
        if mic == .live { micLevels = Array(micLevels.dropFirst()) + [micSmoothed] }
        if system == .live { systemLevels = Array(systemLevels.dropFirst()) + [systemSmoothed] }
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
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.08), lineWidth: 1))
        .environment(\.colorScheme, .dark)
        .padding(6)
        .animation(.snappy(duration: 0.2), value: confirmingDiscard)
    }

    // Recording dot and elapsed time. Swaps to a prompt while a discard waits for confirmation.
    private var status: some View {
        HStack(spacing: 8) {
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
    }

    // One chip per audio source, grouped in a recessed pill.
    private var audio: some View {
        HStack(spacing: 10) {
            AudioSourceChip(kind: .microphone, state: meters.mic, levels: meters.micLevels)
            AudioSourceChip(kind: .system, state: meters.system, levels: meters.systemLevels)
        }
        .padding(.horizontal, 10)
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

// MARK: - Audio source chip

private struct AudioSourceChip: View {
    enum Kind { case microphone, system }

    let kind: Kind
    let state: AudioMeterModel.SourceState
    let levels: [Float]

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(iconStyle)
                .frame(width: 14)
            if state == .live {
                Waveform(levels: levels)
                    .frame(width: 44, height: 18)
            }
        }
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
        case .off: AnyShapeStyle(.tertiary)
        case .denied: AnyShapeStyle(.orange)
        }
    }

    private var help: String {
        switch (kind, state) {
        case (.microphone, .live): "Recording your microphone"
        case (.microphone, .off): "Microphone is off. Turn it on in Settings → Audio."
        case (.microphone, .denied): "Microphone access is off for Reelmark in System Settings → Privacy & Security."
        case (.system, .live): "Recording sound from your Mac"
        case (.system, _): "System audio is off. Turn it on in Settings → Audio."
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
