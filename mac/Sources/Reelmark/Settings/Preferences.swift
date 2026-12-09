import AppKit
import AVFoundation

// MARK: - Keys

enum Keys {
    static let launchAtLogin = "launchAtLogin"
    static let countdown = "countdown"
    static let playSounds = "playSounds"

    static let showCursor = "showCursor"
    static let highlightClicks = "highlightClicks"
    static let showAreaBorder = "showAreaBorder"
    static let rememberArea = "rememberArea"
    static let hideDesktopIcons = "hideDesktopIcons"
    static let hideNotifications = "hideNotifications"
    static let showKeystrokes = "showKeystrokes"
    static let keystrokeMode = "keystrokeMode"
    static let didRequestInputMonitoring = "didRequestInputMonitoring"
    static let lastArea = "lastArea"
    static let areaAspect = "areaAspect"
    static let controlBarOffset = "controlBarOffset"

    static let format = "videoFormat"
    static let frameRate = "frameRate"
    static let quality = "quality"
    static let resolution = "resolution"
    static let codec = "codec"
    static let useCustomBitrate = "useCustomBitrate"
    static let customBitrateMbps = "customBitrateMbps"

    static let recordSystemAudio = "recordSystemAudio"
    static let recordMicrophone = "recordMicrophone"
    static let microphoneID = "microphoneID"

    static let showCamera = "showCamera"
    static let cameraID = "cameraID"
    static let cameraSize = "cameraSize"
    static let mirrorCamera = "mirrorCamera"
    static let cameraCenter = "cameraCenter"

    static let saveFolder = "saveFolder"
    static let filenamePattern = "filenamePattern"
    static let afterRecording = "afterRecording"

    static let shortcutFullScreen = "shortcut.fullScreen"
    static let shortcutArea = "shortcut.area"
    static let shortcutWindow = "shortcut.window"
    static let shortcutStop = "shortcut.stop"

    static let didShowWelcome = "didShowWelcome"
}

// MARK: - Option types

enum VideoFormat: String, CaseIterable, Identifiable {
    case mp4, mov
    var id: String { rawValue }
    var label: String { rawValue.uppercased() }
    var fileType: AVFileType { self == .mp4 ? .mp4 : .mov }
    var fileExtension: String { rawValue }
}

enum FrameRate: Int, CaseIterable, Identifiable {
    case fps24 = 24, fps30 = 30, fps60 = 60
    var id: Int { rawValue }
    var label: String { "\(rawValue)" }
}

enum Quality: String, CaseIterable, Identifiable {
    case standard, high, max
    var id: String { rawValue }
    var label: String {
        switch self {
        case .standard: "Standard"
        case .high: "High"
        case .max: "Max"
        }
    }
    /// Bits per pixel per frame for H.264. HEVC uses ~65% of this.
    var bitsPerPixel: Double {
        switch self {
        case .standard: 0.04
        case .high: 0.08
        case .max: 0.16
        }
    }
}

enum Resolution: String, CaseIterable, Identifiable {
    case native, p1080, p720
    var id: String { rawValue }
    var label: String {
        switch self {
        case .native: "Native"
        case .p1080: "1080p"
        case .p720: "720p"
        }
    }
    var maxHeight: CGFloat? {
        switch self {
        case .native: nil
        case .p1080: 1080
        case .p720: 720
        }
    }
}

enum CodecChoice: String, CaseIterable, Identifiable {
    case auto, h264, hevc
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: "Automatic"
        case .h264: "H.264"
        case .hevc: "HEVC (H.265)"
        }
    }
}

enum AfterRecording: String, CaseIterable, Identifiable {
    case preview, reveal, nothing
    var id: String { rawValue }
    var label: String {
        switch self {
        case .preview: "Show preview"
        case .reveal: "Show in Finder"
        case .nothing: "Do nothing"
        }
    }
}

/// Aspect-ratio lock for the area selector.
enum AreaAspect: String, CaseIterable, Identifiable {
    case free, wide, standard, square, vertical
    var id: String { rawValue }
    var label: String {
        switch self {
        case .free: "Free"
        case .wide: "16:9"
        case .standard: "4:3"
        case .square: "1:1"
        case .vertical: "9:16"
        }
    }
    /// Width divided by height, or nil for no lock.
    var ratio: CGFloat? {
        switch self {
        case .free: nil
        case .wide: 16.0 / 9.0
        case .standard: 4.0 / 3.0
        case .square: 1
        case .vertical: 9.0 / 16.0
        }
    }
    /// The lock matching a size, e.g. 1280×720 → 16:9, or Free if none matches.
    static func matching(width: Int, height: Int) -> AreaAspect {
        guard height > 0 else { return .free }
        let ratio = CGFloat(width) / CGFloat(height)
        return allCases.first { $0.ratio.map { abs($0 - ratio) < 0.01 } ?? false } ?? .free
    }
}

/// Common video sizes offered in the area selector, in pixels.
struct AreaSizePreset: Identifiable {
    let name: String
    let width: Int
    let height: Int
    var id: String { name }

    static let all = [
        AreaSizePreset(name: "1080p", width: 1920, height: 1080),
        AreaSizePreset(name: "720p", width: 1280, height: 720),
        AreaSizePreset(name: "Square", width: 1080, height: 1080),
        AreaSizePreset(name: "Vertical", width: 1080, height: 1920),
    ]
}

enum KeystrokeMode: String, CaseIterable, Identifiable {
    case shortcuts, allKeys
    var id: String { rawValue }
    var label: String {
        switch self {
        case .shortcuts: "Shortcuts only"
        case .allKeys: "All keys"
        }
    }
}

enum CameraSize: String, CaseIterable, Identifiable {
    case small, medium, large
    var id: String { rawValue }
    var label: String {
        switch self {
        case .small: "Small"
        case .medium: "Medium"
        case .large: "Large"
        }
    }
    /// Diameter of the camera bubble, in points.
    var diameter: CGFloat {
        switch self {
        case .small: 140
        case .medium: 200
        case .large: 280
        }
    }
    var next: CameraSize {
        switch self {
        case .small: .medium
        case .medium: .large
        case .large: .small
        }
    }
}

enum Countdown: Int, CaseIterable, Identifiable {
    case off = 0, three = 3, five = 5
    var id: Int { rawValue }
    var label: String { self == .off ? "Off" : "\(rawValue)s" }
}

// MARK: - Typed access for non-SwiftUI code

enum Prefs {
    private static var d: UserDefaults { .standard }

    static func registerDefaults() {
        d.register(defaults: [
            Keys.launchAtLogin: false,
            Keys.countdown: Countdown.three.rawValue,
            Keys.playSounds: true,
            Keys.showCursor: true,
            Keys.highlightClicks: false,
            Keys.showAreaBorder: true,
            Keys.rememberArea: true,
            Keys.hideDesktopIcons: false,
            Keys.hideNotifications: true,
            Keys.showKeystrokes: false,
            Keys.keystrokeMode: KeystrokeMode.shortcuts.rawValue,
            Keys.format: VideoFormat.mp4.rawValue,
            Keys.frameRate: FrameRate.fps30.rawValue,
            Keys.quality: Quality.high.rawValue,
            Keys.resolution: Resolution.native.rawValue,
            Keys.codec: CodecChoice.auto.rawValue,
            Keys.useCustomBitrate: false,
            Keys.customBitrateMbps: 20,
            Keys.recordSystemAudio: true,
            Keys.recordMicrophone: false,
            Keys.microphoneID: "",
            Keys.showCamera: false,
            Keys.cameraID: "",
            Keys.cameraSize: CameraSize.medium.rawValue,
            Keys.mirrorCamera: true,
            Keys.saveFolder: defaultSaveFolder.path,
            Keys.filenamePattern: "Reelmark {date} at {time}",
            Keys.afterRecording: AfterRecording.preview.rawValue,
        ])
    }

    static var defaultSaveFolder: URL {
        FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Reelmark", isDirectory: true)
    }

    static var countdown: Countdown { Countdown(rawValue: d.integer(forKey: Keys.countdown)) ?? .three }
    static var playSounds: Bool { d.bool(forKey: Keys.playSounds) }
    static var showCursor: Bool { d.bool(forKey: Keys.showCursor) }
    static var highlightClicks: Bool { d.bool(forKey: Keys.highlightClicks) }
    static var showAreaBorder: Bool { d.bool(forKey: Keys.showAreaBorder) }
    static var rememberArea: Bool { d.bool(forKey: Keys.rememberArea) }
    static var hideDesktopIcons: Bool { d.bool(forKey: Keys.hideDesktopIcons) }
    static var hideNotifications: Bool { d.bool(forKey: Keys.hideNotifications) }
    static var showKeystrokes: Bool { d.bool(forKey: Keys.showKeystrokes) }
    static var keystrokeMode: KeystrokeMode {
        KeystrokeMode(rawValue: d.string(forKey: Keys.keystrokeMode) ?? "") ?? .shortcuts
    }

    static var format: VideoFormat { VideoFormat(rawValue: d.string(forKey: Keys.format) ?? "") ?? .mp4 }
    static var frameRate: FrameRate { FrameRate(rawValue: d.integer(forKey: Keys.frameRate)) ?? .fps30 }
    static var quality: Quality { Quality(rawValue: d.string(forKey: Keys.quality) ?? "") ?? .high }
    static var resolution: Resolution { Resolution(rawValue: d.string(forKey: Keys.resolution) ?? "") ?? .native }
    static var codecChoice: CodecChoice { CodecChoice(rawValue: d.string(forKey: Keys.codec) ?? "") ?? .auto }
    static var useCustomBitrate: Bool { d.bool(forKey: Keys.useCustomBitrate) }
    static var customBitrateMbps: Int { max(1, d.integer(forKey: Keys.customBitrateMbps)) }

    static var recordSystemAudio: Bool { d.bool(forKey: Keys.recordSystemAudio) }
    static var recordMicrophone: Bool { d.bool(forKey: Keys.recordMicrophone) }
    static var microphoneID: String? {
        let id = d.string(forKey: Keys.microphoneID) ?? ""
        return id.isEmpty ? nil : id
    }

    static var showCamera: Bool { d.bool(forKey: Keys.showCamera) }
    static var cameraID: String? {
        let id = d.string(forKey: Keys.cameraID) ?? ""
        return id.isEmpty ? nil : id
    }
    static var cameraSize: CameraSize {
        get { CameraSize(rawValue: d.string(forKey: Keys.cameraSize) ?? "") ?? .medium }
        set { d.set(newValue.rawValue, forKey: Keys.cameraSize) }
    }
    static var mirrorCamera: Bool { d.bool(forKey: Keys.mirrorCamera) }
    /// Where the camera bubble was last placed (global screen coordinates).
    static var cameraCenter: NSPoint? {
        get { d.string(forKey: Keys.cameraCenter).map { NSPointFromString($0) } }
        set { d.set(newValue.map { NSStringFromPoint($0) }, forKey: Keys.cameraCenter) }
    }

    static var saveFolder: URL {
        let path = d.string(forKey: Keys.saveFolder) ?? ""
        return path.isEmpty ? defaultSaveFolder : URL(fileURLWithPath: path, isDirectory: true)
    }
    static var filenamePattern: String { d.string(forKey: Keys.filenamePattern) ?? "Reelmark {date} at {time}" }
    static var afterRecording: AfterRecording {
        AfterRecording(rawValue: d.string(forKey: Keys.afterRecording) ?? "") ?? .preview
    }

    /// Last selected area in global screen coordinates (AppKit, bottom-left origin).
    /// Where the recording bar was last dragged to, relative to the bottom-left of the screen's visible area.
    static var controlBarOffset: NSPoint? {
        get { d.string(forKey: Keys.controlBarOffset).map { NSPointFromString($0) } }
        set { d.set(newValue.map { NSStringFromPoint($0) }, forKey: Keys.controlBarOffset) }
    }

    static var areaAspect: AreaAspect {
        get { AreaAspect(rawValue: d.string(forKey: Keys.areaAspect) ?? "") ?? .free }
        set { d.set(newValue.rawValue, forKey: Keys.areaAspect) }
    }

    static var lastArea: NSRect? {
        get {
            guard let s = d.string(forKey: Keys.lastArea) else { return nil }
            let r = NSRectFromString(s)
            return r.isEmpty ? nil : r
        }
        set { d.set(newValue.map { NSStringFromRect($0) }, forKey: Keys.lastArea) }
    }
}

// MARK: - Encoding decisions

/// Turns the user's simple choices into concrete encoder settings.
struct EncodingPlan {
    let codec: AVVideoCodecType
    let pixelSize: CGSize
    let bitrate: Int
    let fps: Int

    init(sourcePoints: CGSize, scale: CGFloat,
         format: VideoFormat = Prefs.format,
         fps: FrameRate = Prefs.frameRate,
         quality: Quality = Prefs.quality,
         resolution: Resolution = Prefs.resolution,
         codecChoice: CodecChoice = Prefs.codecChoice,
         customBitrateMbps: Int? = Prefs.useCustomBitrate ? Prefs.customBitrateMbps : nil) {

        let useHEVC: Bool
        switch codecChoice {
        case .auto: useHEVC = (format == .mov)
        case .h264: useHEVC = false
        case .hevc: useHEVC = true
        }
        codec = useHEVC ? .hevc : .h264
        self.fps = fps.rawValue

        var w = sourcePoints.width * scale
        var h = sourcePoints.height * scale
        if let maxH = resolution.maxHeight, h > maxH {
            let f = maxH / h
            w *= f; h *= f
        }
        // Hardware encoder limits: H.264 tops out at 4096×2304, HEVC at 8192×4320.
        let limit: (CGFloat, CGFloat) = useHEVC ? (8192, 4320) : (4096, 2304)
        let f = min(1, limit.0 / w, limit.1 / h)
        w *= f; h *= f
        // Encoders want even dimensions.
        w = max(2, (w / 2).rounded(.down) * 2)
        h = max(2, (h / 2).rounded(.down) * 2)
        pixelSize = CGSize(width: w, height: h)

        if let mbps = customBitrateMbps {
            bitrate = mbps * 1_000_000
        } else {
            let bpp = quality.bitsPerPixel * (useHEVC ? 0.65 : 1.0)
            let raw = Double(w * h) * Double(fps.rawValue) * bpp
            bitrate = Int(min(150_000_000, max(2_000_000, raw)))
        }
    }

    /// Rough upper bound for a 10-minute recording, in bytes. Screen recordings
    /// are usually smaller because static frames compress well.
    var estimatedBytesPer10Minutes: Int64 {
        Int64(Double(bitrate + 192_000) * 600 / 8)
    }
}
