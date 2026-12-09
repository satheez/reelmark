import AppKit
import AVFoundation
import SwiftUI

// MARK: - Shared panel factory

/// Floating panels never become the active window, so every click on them is a "first click".
/// A plain NSHostingView may swallow that click instead of pressing the button under it.
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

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
        // Extra safety on top of the capture filter. REELMARK_SCREENSHOT_MODE=1 lets screenshot tools
        // see these panels, for documentation.
        panel.sharingType = ProcessInfo.processInfo.environment["REELMARK_SCREENSHOT_MODE"] == nil ? .none : .readOnly
        let hosting = FirstClickHostingView(rootView: content)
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

// MARK: - Preview after recording

@MainActor
final class PreviewPresenter {
    static let shared = PreviewPresenter()
    private var panel: NSPanel?
    private var dismissTask: Task<Void, Never>?
    private var isHovering = false

    func show(url: URL, on screen: NSScreen) async {
        close()
        let isGIF = url.pathExtension.lowercased() == "gif"
        var duration: Double = 0
        var thumbnail: NSImage?
        if isGIF {
            thumbnail = NSImage(contentsOf: url)
        } else {
            let asset = AVURLAsset(url: url)
            let seconds = (try? await asset.load(.duration))?.seconds ?? 0
            duration = seconds.isFinite ? seconds : 0
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 640, height: 640)
            let time = CMTime(seconds: min(0.5, duration / 2), preferredTimescale: 600)
            thumbnail = (try? await generator.image(at: time).image).map {
                NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height))
            }
        }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0

        let card = PreviewCard(url: url, thumbnail: thumbnail, duration: duration, bytes: bytes,
                               onClose: { [weak self] in self?.close() },
                               onTrim: { [weak self] in self?.trim(url: url, screen: screen) },
                               onExport: { [weak self] format in self?.export(url: url, as: format, screen: screen) },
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

    /// Hides the card while trimming, then shows it again for the (possibly shorter) file.
    private func trim(url: URL, screen: NSScreen) {
        close()
        Task {
            _ = await TrimWindow.run(url: url)
            await show(url: url, on: screen)
        }
    }

    /// Swaps the card for a progress card; the finished copy then gets its own preview card.
    /// If the export is cancelled or fails, the original card comes back.
    private func export(url: URL, as format: ShareFormat, screen: NSScreen) {
        close()
        Task {
            if await ShareExporter.run(url, as: format, on: screen) == nil {
                await show(url: url, on: screen)
            }
        }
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
    let onTrim: () -> Void
    let onExport: (ShareFormat) -> Void
    let onHover: (Bool) -> Void

    private var isGIF: Bool { url.pathExtension.lowercased() == "gif" }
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
                    if duration > 0 {
                        Text(Self.format(duration))
                            .font(.caption.monospacedDigit().weight(.medium))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(.black.opacity(0.6), in: Capsule())
                            .foregroundStyle(.white)
                            .padding(8)
                    }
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
                if !isGIF {
                    action("Trim", "scissors", perform: onTrim)
                    exportMenu
                }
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

    private var exportMenu: some View {
        Menu {
            Button(ShareFormat.hd1080.menuTitle) { onExport(.hd1080) }
            Button(ShareFormat.hd720.menuTitle) { onExport(.hd720) }
            Divider()
            if duration <= ShareFormat.gifMaxSeconds {
                Button(ShareFormat.gif.menuTitle) { onExport(.gif) }
            } else {
                Button("GIF (trim to under a minute first)") {}.disabled(true)
            }
        } label: {
            Label("Export", systemImage: "square.and.arrow.up")
                .labelStyle(.iconOnly)
                .frame(maxWidth: .infinity, minHeight: 22)
        }
        .menuStyle(.button)
        .buttonStyle(.bordered)
        .menuIndicator(.hidden)
        .help("Export a smaller copy or a GIF for sharing")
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
