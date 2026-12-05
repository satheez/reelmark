import AppKit
import AVFoundation

@MainActor
enum Permissions {
    static var hasScreenRecording: Bool { CGPreflightScreenCaptureAccess() }

    /// Returns true if recording can start. Otherwise shows the welcome window, which explains how to grant access.
    static func ensureScreenRecording() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        WelcomeWindow.shared.show()
        return false
    }

    static func requestScreenRecording() {
        // Shows the system prompt the first time. After that macOS only allows changes in System Settings.
        if !CGRequestScreenCaptureAccess() {
            openScreenRecordingSettings()
        }
    }

    static func openScreenRecordingSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    }

    static var microphoneStatus: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .audio)
    }

    static func ensureMicrophone() async -> Bool {
        switch microphoneStatus {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    /// Input Monitoring lets Reelmark see which keys are pressed, for the keystroke overlay.
    static var hasInputMonitoring: Bool { CGPreflightListenEventAccess() }

    /// Shows the system prompt the first time; after that macOS only allows changes in System Settings.
    static func requestInputMonitoring() {
        guard !hasInputMonitoring else { return }
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: Keys.didRequestInputMonitoring) {
            openInputMonitoringSettings()
        } else {
            defaults.set(true, forKey: Keys.didRequestInputMonitoring)
            _ = CGRequestListenEventAccess()
        }
    }

    static func openInputMonitoringSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
    }

    static var cameraStatus: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .video)
    }

    static func ensureCamera() async -> Bool {
        switch cameraStatus {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }

    static func openCameraSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")
    }

    static func openMicrophoneSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
    }

    private static func open(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }
}
