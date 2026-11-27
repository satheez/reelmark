import AppKit
import AVFoundation
import SwiftUI

// MARK: - Shared panel factory

@MainActor
enum FloatingPanel {
    static func make<Content: View>(_ content: Content, level: NSWindow.Level = .statusBar,
                                    movable: Bool = true) -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = level
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = movable
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.sharingType = .none   // extra safety on top of the capture filter
        let hosting = NSHostingView(rootView: content)
        panel.contentView = hosting
        panel.setContentSize(hosting.fittingSize)
        return panel
    }
}

// MARK: - Countdown

@MainActor
final class CountdownModel: ObservableObject {
    @Published var value: Int = 3
}

@MainActor
enum CountdownOverlay {
    /// Shows 3-2-1 on the given screen. Returns false if the user pressed Esc or clicked to cancel.
    static func run(seconds: Int, on screen: NSScreen) async -> Bool {
        guard seconds > 0 else { return true }
        let model = CountdownModel()
        model.value = seconds
        var cancelled = false

        let view = CountdownView(model: model) { cancelled = true }
        let window = KeyableWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
                                   styleMask: .borderless, backing: .buffered, defer: false)
        window.level = .screenSaver
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.contentView = NSHostingView(rootView: view)
        let frame = screen.frame
        window.setFrameOrigin(NSPoint(x: frame.midX - 100, y: frame.midY - 100))
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)

        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { cancelled = true; return nil }
            return event
        }
        defer {
            if let monitor { NSEvent.removeMonitor(monitor) }
            window.orderOut(nil)
        }

        for value in stride(from: seconds, to: 0, by: -1) {
            model.value = value
            for _ in 0..<10 {   // check for cancel every 100 ms
                if cancelled { return false }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        return !cancelled
    }
}

private struct CountdownView: View {
    @ObservedObject var model: CountdownModel
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            Circle().fill(.ultraThinMaterial)
            Circle().strokeBorder(.white.opacity(0.15), lineWidth: 1)
            Text("\(model.value)")
                .font(.system(size: 88, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .contentTransition(.numericText(countsDown: true))
                .animation(.snappy, value: model.value)
        }
        .frame(width: 180, height: 180)
        .frame(width: 200, height: 200)
        .environment(\.colorScheme, .dark)
        .onTapGesture(perform: onCancel)
        .help("Click or press Esc to cancel")
    }
}

// MARK: - Recording border

/// Blinking red border around what's being recorded. Reelmark's own windows are excluded from capture,
/// so the border never shows up in the video.
final class RecordingBorderWindow: NSWindow {
    /// - Parameter outside: draw just outside `globalRect` (area recording) instead of along its inner edge (full screen).
    init(globalRect: NSRect, outside: Bool) {
        let frame = outside ? globalRect.insetBy(dx: -5, dy: -5) : globalRect
        super.init(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        ignoresMouseEvents = true
        hasShadow = false
        level = .screenSaver
        isReleasedWhenClosed = false
        sharingType = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = BlinkingBorderView(frame: NSRect(origin: .zero, size: frame.size))
    }
}

private final class BlinkingBorderView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let lineWidth: CGFloat = 3
        let rect = bounds.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
        let red = NSColor.systemRed.cgColor

        // Edges pulse so the recording is easy to notice.
        let edges = CAShapeLayer()
        edges.path = CGPath(rect: rect, transform: nil)
        edges.fillColor = nil
        edges.strokeColor = red
        edges.lineWidth = lineWidth

        // Corners stay solid so the area is always clear, even at the dim point of the pulse.
        let corners = CAShapeLayer()
        corners.path = Self.cornerPath(in: rect, length: min(32, rect.width / 4, rect.height / 4))
        corners.fillColor = nil
        corners.strokeColor = red
        corners.lineWidth = lineWidth + 2

        layer?.addSublayer(edges)
        layer?.addSublayer(corners)

        let blink = CABasicAnimation(keyPath: "opacity")
        blink.fromValue = 1.0
        blink.toValue = 0.15
        blink.duration = 0.7
        blink.autoreverses = true
        blink.repeatCount = .infinity
        blink.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        edges.add(blink, forKey: "blink")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private static func cornerPath(in r: CGRect, length l: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: [CGPoint(x: r.minX, y: r.minY + l), CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.minX + l, y: r.minY)])
        path.addLines(between: [CGPoint(x: r.maxX - l, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.minY + l)])
        path.addLines(between: [CGPoint(x: r.maxX, y: r.maxY - l), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.maxX - l, y: r.maxY)])
        path.addLines(between: [CGPoint(x: r.minX + l, y: r.maxY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY - l)])
        return path
    }
}

// MARK: - Control bar

struct ControlBarView: View {
    @ObservedObject var recorder: RecorderController
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(.red)
                .frame(width: 10, height: 10)
                .opacity(pulse ? 0.35 : 1)
                .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
                .onAppear { pulse = true }

            Text(recorder.elapsedText)
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .monospacedDigit()
                .frame(minWidth: 52, alignment: .leading)

            Divider().frame(height: 18)

            Button {
                Task { await recorder.cancel() }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Discard recording")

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
            .help("Stop recording")
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 7)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.08), lineWidth: 1))
        .environment(\.colorScheme, .dark)
        .padding(6)
    }
}

// MARK: - Preview after recording

@MainActor
final class PreviewPresenter {
    static let shared = PreviewPresenter()
    private var panel: NSPanel?
    private var dismissTask: Task<Void, Never>?
    private var isHovering = false

    func show(url: URL, on screen: NSScreen) async {
        close()
        let asset = AVURLAsset(url: url)
        let duration = (try? await asset.load(.duration))?.seconds ?? 0
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        let time = CMTime(seconds: min(0.5, duration / 2), preferredTimescale: 600)
        let thumbnail = (try? await generator.image(at: time).image).map {
            NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height))
        }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0

        let card = PreviewCard(url: url, thumbnail: thumbnail, duration: duration, bytes: bytes,
                               onClose: { [weak self] in self?.close() },
                               onHover: { [weak self] hovering in self?.setHovering(hovering) })
        let panel = FloatingPanel.make(card, level: .floating, movable: false)
        let visible = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: visible.maxX - panel.frame.width - 16, y: visible.minY + 16))
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            panel.animator().alphaValue = 1
        }, completionHandler: nil)
        self.panel = panel
        scheduleDismiss()
    }

    private func setHovering(_ hovering: Bool) {
        isHovering = hovering
        if hovering { dismissTask?.cancel() } else { scheduleDismiss() }
    }

    private func scheduleDismiss() {
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, let self, !self.isHovering else { return }
            self.close()
        }
    }

    func close() {
        dismissTask?.cancel()
        panel?.orderOut(nil)
        panel = nil
        isHovering = false
    }
}

private struct PreviewCard: View {
    let url: URL
    let thumbnail: NSImage?
    let duration: Double
    let bytes: Int64
    let onClose: () -> Void
    let onHover: (Bool) -> Void
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let thumbnail {
                        Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Rectangle().fill(.quaternary)
                            .overlay(Image(systemName: "film").font(.title).foregroundStyle(.secondary))
                    }
                }
                .frame(width: 248, height: 140)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .bottomLeading) {
                    Text(Self.format(duration))
                        .font(.caption.monospacedDigit().weight(.medium))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.black.opacity(0.6), in: Capsule())
                        .foregroundStyle(.white)
                        .padding(8)
                }
                .onTapGesture { NSWorkspace.shared.open(url) }
                .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
                .help("Click to open, or drag into another app")

                if hovering {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .frame(width: 22, height: 22)
                            .background(.black.opacity(0.6), in: Circle())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .padding(6)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(url.deletingPathExtension().lastPathComponent)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(url.pathExtension.uppercased()) · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                action("Show in Finder", "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                    onClose()
                }
                action("Copy", "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([url as NSURL])
                    onClose()
                }
                action("Delete", "trash", role: .destructive) {
                    NSWorkspace.shared.recycle([url]) { _, _ in }
                    onClose()
                }
            }
        }
        .padding(12)
        .frame(width: 272)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.08)))
        .padding(8)
        .onHover { hovering = $0; onHover($0) }
    }

    private func action(_ title: String, _ icon: String, role: ButtonRole? = nil,
                        perform: @escaping () -> Void) -> some View {
        Button(role: role, action: perform) {
            Label(title, systemImage: icon)
                .labelStyle(.iconOnly)
                .frame(maxWidth: .infinity, minHeight: 22)
        }
        .buttonStyle(.bordered)
        .help(title)
    }

    static func format(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
