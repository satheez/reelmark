@preconcurrency import AVFoundation
import AppKit
import SwiftUI

// MARK: - Camera feed

/// Runs one camera so it can be shown in a preview layer.
final class CameraFeed: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "dev.satheez.reelmark.camera")

    static func devices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
                                         mediaType: .video, position: .unspecified).devices
    }

    /// The chosen camera, or the system default if it's missing (e.g. unplugged).
    static func device(id: String?) -> AVCaptureDevice? {
        if let id, let device = AVCaptureDevice(uniqueID: id) { return device }
        return AVCaptureDevice.default(for: .video)
    }

    /// Returns false if there is no camera to use.
    func start(deviceID: String?) -> Bool {
        guard let device = Self.device(id: deviceID),
              let input = try? AVCaptureDeviceInput(device: device) else { return false }
        session.beginConfiguration()
        session.sessionPreset = .high
        for old in session.inputs { session.removeInput(old) }
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            return false
        }
        session.addInput(input)
        session.commitConfiguration()
        let session = self.session
        queue.async { session.startRunning() }
        return true
    }

    func stop() {
        let session = self.session
        queue.async { session.stopRunning() }
    }
}

// MARK: - Round preview view

/// Round camera image with a thin white ring. Used for the bubble and the preview in Settings.
final class CameraCircleView: NSView {
    var onDoubleClick: (() -> Void)?
    var isDraggable = false

    private let preview: AVCaptureVideoPreviewLayer
    private let ring = CAShapeLayer()

    init(session: AVCaptureSession, mirrored: Bool) {
        preview = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false

        preview.videoGravity = .resizeAspectFill
        preview.masksToBounds = true
        preview.backgroundColor = NSColor(white: 0.12, alpha: 1).cgColor
        layer?.addSublayer(preview)

        ring.fillColor = nil
        ring.strokeColor = NSColor.white.withAlphaComponent(0.9).cgColor
        ring.lineWidth = 3
        layer?.addSublayer(ring)

        if let connection = preview.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = mirrored
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        preview.frame = bounds
        preview.cornerRadius = bounds.width / 2
        ring.path = CGPath(ellipseIn: bounds.insetBy(dx: ring.lineWidth / 2, dy: ring.lineWidth / 2), transform: nil)
        CATransaction.commit()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard isDraggable else { return super.mouseDown(with: event) }
        if event.clickCount == 2 {
            onDoubleClick?()
        } else {
            window?.performDrag(with: event)
        }
    }
}

// MARK: - Bubble during recording

/// Floating round camera window shown during full-screen and area recordings.
/// Unlike Reelmark's other windows it is meant to appear in the video.
@MainActor
final class CameraBubble {
    private var panel: NSPanel?
    private let feed = CameraFeed()

    /// Window ID for ScreenCaptureKit, so the capture filter can keep this window in the video.
    var windowID: CGWindowID? { panel.map { CGWindowID($0.windowNumber) } }

    /// Shows the bubble inside `region` (global coordinates): where it was left last time if that fits,
    /// otherwise the bottom-right corner. Returns false if no camera could be started.
    func show(in region: NSRect) -> Bool {
        hide()
        guard feed.start(deviceID: Prefs.cameraID) else { return false }

        let diameter = Prefs.cameraSize.diameter
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: diameter, height: diameter),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let view = CameraCircleView(session: feed.session, mirrored: Prefs.mirrorCamera)
        view.isDraggable = true
        view.onDoubleClick = { [weak self] in self?.cycleSize() }
        view.toolTip = "Drag to move. Double-click to change the size."
        panel.contentView = view

        let center = Self.startCenter(in: region, diameter: diameter)
        panel.setFrame(NSRect(x: center.x - diameter / 2, y: center.y - diameter / 2,
                              width: diameter, height: diameter), display: true)
        panel.orderFrontRegardless()
        panel.invalidateShadow()
        self.panel = panel
        return true
    }

    func hide() {
        guard let panel else { return }
        Prefs.cameraCenter = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        panel.orderOut(nil)
        self.panel = nil
        feed.stop()
    }

    private func cycleSize() {
        guard let panel else { return }
        let size = Prefs.cameraSize.next
        Prefs.cameraSize = size
        let d = size.diameter
        let frame = NSRect(x: panel.frame.midX - d / 2, y: panel.frame.midY - d / 2, width: d, height: d)
        panel.setFrame(frame, display: true, animate: true)
        panel.invalidateShadow()
    }

    private static func startCenter(in region: NSRect, diameter: CGFloat) -> NSPoint {
        let margin: CGFloat = 24
        let usable = region.insetBy(dx: diameter / 2 + margin / 2, dy: diameter / 2 + margin / 2)
        if let saved = Prefs.cameraCenter, !usable.isEmpty, usable.contains(saved) {
            return saved
        }
        return NSPoint(x: region.maxX - diameter / 2 - margin, y: region.minY + diameter / 2 + margin)
    }
}

// MARK: - Preview for Settings

/// Live round camera preview for the Camera settings pane.
struct CameraPreview: NSViewRepresentable {
    let deviceID: String?
    let mirrored: Bool

    final class Coordinator {
        let feed = CameraFeed()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> CameraCircleView {
        _ = context.coordinator.feed.start(deviceID: deviceID)
        return CameraCircleView(session: context.coordinator.feed.session, mirrored: mirrored)
    }

    func updateNSView(_ nsView: CameraCircleView, context: Context) {}

    static func dismantleNSView(_ nsView: CameraCircleView, coordinator: Coordinator) {
        coordinator.feed.stop()
    }
}
