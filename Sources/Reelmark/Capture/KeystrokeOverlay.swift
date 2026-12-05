import AppKit
import Carbon.HIToolbox
import SwiftUI

// MARK: - Overlay

/// Shows the keys you press at the bottom of the recording, for tutorials.
/// Unlike Reelmark's other windows it is meant to appear in the video.
///
/// Keys come from a listen-only event tap, which needs Input Monitoring access. It only runs while
/// recording. macOS never delivers typing in password fields to event taps (Secure Input), so passwords
/// can't show up.
@MainActor
final class KeystrokeOverlay {
    private var panel: NSPanel?
    private let model = KeystrokeModel()
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var pruneTimer: Timer?
    private var ownShortcuts: Set<Shortcut> = []

    /// Window ID for ScreenCaptureKit, so the capture filter can keep this window in the video.
    var windowID: CGWindowID? { panel.map { CGWindowID($0.windowNumber) } }

    /// Starts listening and places the overlay at the bottom centre of `region` (global coordinates),
    /// no lower than `floorY` so it clears the control bar. Returns false without Input Monitoring access.
    func show(in region: NSRect, floorY: CGFloat) -> Bool {
        hide()
        guard Permissions.hasInputMonitoring, startTap() else { return false }

        model.mode = Prefs.keystrokeMode
        model.clear()
        // Reelmark's own shortcuts (like Stop) are left out, so they don't flash up at the end of a video.
        ownShortcuts = Set(HotkeyAction.allCases.compactMap { ShortcutStore.shortcut(for: $0) })

        let size = NSSize(width: min(max(region.width - 40, 260), 760), height: 220)
        var y = max(region.minY + 16, floorY)
        if y + 70 > region.maxY { y = region.minY + 16 }

        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let hosting = NSHostingView(rootView: KeystrokeHUDView(model: model, size: size))
        hosting.sizingOptions = []   // keep the panel's fixed size; the pills are drawn bottom-centred inside it
        panel.contentView = hosting
        panel.setFrame(NSRect(x: region.midX - size.width / 2, y: y, width: size.width, height: size.height),
                       display: true)
        panel.orderFrontRegardless()
        self.panel = panel

        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.model.prune() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pruneTimer = timer
        return true
    }

    func hide() {
        stopTap()
        pruneTimer?.invalidate()
        pruneTimer = nil
        panel?.orderOut(nil)
        panel = nil
        model.clear()
    }

    // MARK: Event tap

    private func startTap() -> Bool {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap,
                                          options: .listenOnly, eventsOfInterest: mask,
                                          callback: keystrokeTapCallback, userInfo: refcon) else { return false }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        runLoopSource = source
        return true
    }

    private func stopTap() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        tap = nil
        runLoopSource = nil
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // macOS switches a slow tap off; turn it back on.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .keyDown:
            guard event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else { return }
            let pressed = Shortcut(keyCode: UInt32(event.getIntegerValueField(.keyboardEventKeycode)),
                                   carbonModifiers: KeystrokeFormatter.carbonModifiers(event.flags))
            guard !ownShortcuts.contains(pressed),
                  let input = KeystrokeFormatter.input(for: event, mode: model.mode) else { return }
            model.add(input)
        default:
            break
        }
    }
}

/// Event tap callback. The tap's run loop source is on the main run loop, so this runs on the main thread.
private func keystrokeTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                  refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if let refcon {
        let overlay = Unmanaged<KeystrokeOverlay>.fromOpaque(refcon).takeUnretainedValue()
        MainActor.assumeIsolated { overlay.handle(type: type, event: event) }
    }
    return Unmanaged.passUnretained(event)
}

extension Shortcut: Hashable {
    func hash(into hasher: inout Hasher) {
        hasher.combine(keyCode)
        hasher.combine(carbonModifiers)
    }
}

// MARK: - Turning key events into text

enum KeystrokeFormatter {
    enum Input {
        case shortcut(String)   // shown as its own pill, e.g. "⇧⌘4"
        case text(String)       // typed characters, joined into one pill
    }

    private struct Special {
        let symbol: String
        /// What it adds to typed text in "All keys" mode, or nil if it's always shown as a key.
        let typed: String?
        /// Shown on its own in "Shortcuts only" mode, without a modifier.
        let showAlone: Bool
    }

    private static let specials: [Int: Special] = {
        var keys: [Int: Special] = [
            kVK_Return: Special(symbol: "↩", typed: "↩", showAlone: true),
            kVK_ANSI_KeypadEnter: Special(symbol: "⌤", typed: "↩", showAlone: true),
            kVK_Tab: Special(symbol: "⇥", typed: "⇥", showAlone: true),
            kVK_Space: Special(symbol: "Space", typed: " ", showAlone: false),
            kVK_Delete: Special(symbol: "⌫", typed: "⌫", showAlone: false),
            kVK_ForwardDelete: Special(symbol: "⌦", typed: "⌦", showAlone: true),
            kVK_Escape: Special(symbol: "esc", typed: nil, showAlone: true),
            kVK_LeftArrow: Special(symbol: "←", typed: nil, showAlone: true),
            kVK_RightArrow: Special(symbol: "→", typed: nil, showAlone: true),
            kVK_UpArrow: Special(symbol: "↑", typed: nil, showAlone: true),
            kVK_DownArrow: Special(symbol: "↓", typed: nil, showAlone: true),
            kVK_Home: Special(symbol: "↖", typed: nil, showAlone: true),
            kVK_End: Special(symbol: "↘", typed: nil, showAlone: true),
            kVK_PageUp: Special(symbol: "⇞", typed: nil, showAlone: true),
            kVK_PageDown: Special(symbol: "⇟", typed: nil, showAlone: true),
        ]
        let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6,
                            kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12]
        for (index, code) in functionKeys.enumerated() {
            keys[code] = Special(symbol: "F\(index + 1)", typed: nil, showAlone: true)
        }
        return keys
    }()

    static func input(for event: CGEvent, mode: KeystrokeMode) -> Input? {
        let flags = event.flags
        let control = flags.contains(.maskControl)
        let option = flags.contains(.maskAlternate)
        let shift = flags.contains(.maskShift)
        let command = flags.contains(.maskCommand)
        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let nsEvent = NSEvent(cgEvent: event)

        // ⌘ or ⌃ combinations are always shortcuts.
        if command || control {
            let key = specials[keyCode]?.symbol ?? baseKey(nsEvent)
            return .shortcut(symbols(control: control, option: option, shift: shift, command: command) + key)
        }

        if let special = specials[keyCode] {
            if mode == .allKeys, let typed = special.typed, !option { return .text(typed) }
            if special.showAlone || option {
                return .shortcut(symbols(control: false, option: option, shift: shift, command: false) + special.symbol)
            }
            return nil
        }

        // Plain characters, possibly with ⇧ or ⌥: only in "All keys" mode.
        guard mode == .allKeys, let characters = nsEvent?.characters, !characters.isEmpty,
              !characters.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { return nil }
        return .text(characters)
    }

    /// Modifier symbols in Apple's order: ⌃ ⌥ ⇧ ⌘.
    private static func symbols(control: Bool, option: Bool, shift: Bool, command: Bool) -> String {
        (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "")
    }

    /// The key's own character without modifiers, so ⇧⌘3 shows "3" and not "#".
    private static func baseKey(_ event: NSEvent?) -> String {
        guard let raw = event?.characters(byApplyingModifiers: []), let first = raw.first,
              !first.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return "?" }
        return String(first).uppercased()
    }

    static func carbonModifiers(_ flags: CGEventFlags) -> UInt32 {
        var mods: UInt32 = 0
        if flags.contains(.maskCommand) { mods |= UInt32(cmdKey) }
        if flags.contains(.maskAlternate) { mods |= UInt32(optionKey) }
        if flags.contains(.maskControl) { mods |= UInt32(controlKey) }
        if flags.contains(.maskShift) { mods |= UInt32(shiftKey) }
        return mods
    }
}

// MARK: - Model

@MainActor
final class KeystrokeModel: ObservableObject {
    struct Entry: Identifiable, Equatable {
        let id = UUID()
        var text: String
        var count = 1
        let isTyping: Bool
        var updated = Date()
    }

    static let maxEntries = 3
    /// How long a pill stays after its last key.
    static let lifetime: TimeInterval = 1.6

    @Published private(set) var entries: [Entry] = []
    var mode: KeystrokeMode = .shortcuts

    func add(_ input: KeystrokeFormatter.Input) {
        let now = Date()
        withAnimation(.snappy(duration: 0.18)) {
            switch input {
            case .shortcut(let text):
                // Pressing the same shortcut again counts up ("⌘Z ×3") instead of adding pills.
                if var last = entries.last, !last.isTyping, last.text == text, now.timeIntervalSince(last.updated) < 1.2 {
                    last.count += 1
                    last.updated = now
                    entries[entries.count - 1] = last
                } else {
                    append(Entry(text: text, isTyping: false))
                }
            case .text(let text):
                if var last = entries.last, last.isTyping, now.timeIntervalSince(last.updated) < Self.lifetime {
                    last.text = String((last.text + text).suffix(48))
                    last.updated = now
                    entries[entries.count - 1] = last
                } else {
                    append(Entry(text: text, isTyping: true))
                }
            }
        }
    }

    func prune() {
        let now = Date()
        guard entries.contains(where: { now.timeIntervalSince($0.updated) > Self.lifetime }) else { return }
        withAnimation(.easeOut(duration: 0.3)) {
            entries.removeAll { now.timeIntervalSince($0.updated) > Self.lifetime }
        }
    }

    func clear() { entries.removeAll() }

    private func append(_ entry: Entry) {
        entries.append(entry)
        if entries.count > Self.maxEntries { entries.removeFirst(entries.count - Self.maxEntries) }
    }
}

// MARK: - Views

private struct KeystrokeHUDView: View {
    @ObservedObject var model: KeystrokeModel
    let size: NSSize

    var body: some View {
        VStack(spacing: 8) {
            ForEach(Array(model.entries.enumerated()), id: \.element.id) { index, entry in
                KeystrokePill(entry: entry)
                    .opacity(index == model.entries.count - 1 ? 1 : 0.55)
                    .transition(.asymmetric(insertion: .scale(scale: 0.85).combined(with: .opacity),
                                            removal: .opacity))
            }
        }
        .padding(.bottom, 10)
        .frame(width: size.width, height: size.height, alignment: .bottom)
    }
}

private struct KeystrokePill: View {
    let entry: KeystrokeModel.Entry

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(entry.text)
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .kerning(entry.isTyping ? 0 : 1.5)
                .lineLimit(1)
                .truncationMode(.head)
            if entry.count > 1 {
                Text("×\(entry.count)")
                    .font(.system(size: 18, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.black.opacity(0.78)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.14)))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
    }
}
