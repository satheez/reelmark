import AppKit
import Carbon
import SwiftUI

enum HotkeyAction: UInt32, CaseIterable, Identifiable {
    case fullScreen = 1, area, window, stop

    var id: UInt32 { rawValue }

    var title: String {
        switch self {
        case .fullScreen: "Record full screen"
        case .area: "Record area"
        case .window: "Record window"
        case .stop: "Stop recording"
        }
    }

    var storageKey: String {
        switch self {
        case .fullScreen: Keys.shortcutFullScreen
        case .area: Keys.shortcutArea
        case .window: Keys.shortcutWindow
        case .stop: Keys.shortcutStop
        }
    }

    /// Defaults use ⌃⇧ so they don't clash with macOS's own ⌘⇧3/4/5 screenshot shortcuts.
    var defaultShortcut: Shortcut {
        let mods = UInt32(controlKey | shiftKey)
        switch self {
        case .fullScreen: return Shortcut(keyCode: 18, carbonModifiers: mods)   // 1
        case .area: return Shortcut(keyCode: 19, carbonModifiers: mods)         // 2
        case .window: return Shortcut(keyCode: 20, carbonModifiers: mods)       // 3
        case .stop: return Shortcut(keyCode: 29, carbonModifiers: mods)         // 0
        }
    }
}

struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32

    init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }

    /// Returns nil if the event has no modifier (a bare letter would block normal typing).
    init?(event: NSEvent) {
        let mods = Self.carbonModifiers(from: event.modifierFlags)
        let functionKeys: Set<UInt16> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]   // F1–F12
        let isFunctionKey = functionKeys.contains(event.keyCode)
        guard mods != 0 || isFunctionKey else { return nil }
        keyCode = UInt32(event.keyCode)
        carbonModifiers = mods
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var mods: UInt32 = 0
        if flags.contains(.command) { mods |= UInt32(cmdKey) }
        if flags.contains(.option) { mods |= UInt32(optionKey) }
        if flags.contains(.control) { mods |= UInt32(controlKey) }
        if flags.contains(.shift) { mods |= UInt32(shiftKey) }
        return mods
    }

    var keyName: String { Self.keyNames[keyCode] ?? "Key \(keyCode)" }

    var display: String {
        var s = ""
        if carbonModifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + keyName
    }

    /// For showing the shortcut next to menu items.
    var keyEquivalent: KeyEquivalent? {
        guard keyName.count == 1, let c = keyName.lowercased().first else { return nil }
        return KeyEquivalent(c)
    }

    var eventModifiers: SwiftUI.EventModifiers {
        var m: SwiftUI.EventModifiers = []
        if carbonModifiers & UInt32(controlKey) != 0 { m.insert(.control) }
        if carbonModifiers & UInt32(optionKey) != 0 { m.insert(.option) }
        if carbonModifiers & UInt32(shiftKey) != 0 { m.insert(.shift) }
        if carbonModifiers & UInt32(cmdKey) != 0 { m.insert(.command) }
        return m
    }

    private static let keyNames: [UInt32: String] = [
        0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H", 34: "I", 38: "J", 40: "K",
        37: "L", 46: "M", 45: "N", 31: "O", 35: "P", 12: "Q", 15: "R", 1: "S", 17: "T", 32: "U",
        9: "V", 13: "W", 7: "X", 16: "Y", 6: "Z",
        29: "0", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9",
        27: "-", 24: "=", 33: "[", 30: "]", 42: "\\", 41: ";", 39: "'", 43: ",", 47: ".", 44: "/", 50: "`",
        49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 53: "⎋",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]
}

enum ShortcutStore {
    /// nil means the user cleared the shortcut.
    static func shortcut(for action: HotkeyAction) -> Shortcut? {
        guard let stored = UserDefaults.standard.string(forKey: action.storageKey) else {
            return action.defaultShortcut
        }
        guard !stored.isEmpty, let data = stored.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Shortcut.self, from: data)
    }

    static func set(_ shortcut: Shortcut?, for action: HotkeyAction) {
        if let shortcut, let data = try? JSONEncoder().encode(shortcut) {
            UserDefaults.standard.set(String(decoding: data, as: UTF8.self), forKey: action.storageKey)
        } else {
            UserDefaults.standard.set("", forKey: action.storageKey)
        }
        NotificationCenter.default.post(name: .shortcutsChanged, object: nil)
    }

    static func reset(_ action: HotkeyAction) {
        UserDefaults.standard.removeObject(forKey: action.storageKey)
        NotificationCenter.default.post(name: .shortcutsChanged, object: nil)
    }
}

extension Notification.Name {
    static let shortcutsChanged = Notification.Name("ReelmarkShortcutsChanged")
}

/// System-wide shortcuts via Carbon's RegisterEventHotKey. No Accessibility permission needed.
@MainActor
final class HotkeyManager {
    static let shared = HotkeyManager()

    var onAction: ((HotkeyAction) -> Void)?
    private var refs: [EventHotKeyRef] = []
    private var handlerRef: EventHandlerRef?

    func registerAll() {
        unregisterAll()
        installHandlerIfNeeded()
        for action in HotkeyAction.allCases {
            guard let shortcut = ShortcutStore.shortcut(for: action) else { continue }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: OSType(0x524D_524B), id: action.rawValue)   // 'RMRK'
            let status = RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers, id,
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { refs.append(ref) }
        }
    }

    func unregisterAll() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs.removeAll()
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, event, _ in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr, let action = HotkeyAction(rawValue: hotKeyID.id) else {
                return OSStatus(eventNotHandledErr)
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { HotkeyManager.shared.onAction?(action) }
            }
            return noErr
        }
        InstallEventHandler(GetApplicationEventTarget(), callback, 1, &spec, nil, &handlerRef)
    }
}
