import AppKit
import SwiftUI

/// Borderless windows can't become key by default; overlays need key focus for Esc and Return.
final class KeyableWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Full-screen overlay on every display that lets the user drag, move and resize a recording area.
@MainActor
final class AreaSelector {
    struct Selection {
        let screen: NSScreen
        /// Rect in the screen's local points, bottom-left origin.
        let rect: NSRect
        var globalRect: NSRect { rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY) }
    }

    private var windows: [KeyableWindow] = []
    private var views: [SelectionView] = []
    private var completion: ((Selection?) -> Void)?
    private var keyMonitor: Any?

    var isActive: Bool { completion != nil }

    func begin(initialGlobalRect: NSRect?, completion: @escaping (Selection?) -> Void) {
        self.completion = completion
        let screens = NSScreen.screens

        for screen in screens {
            let window = KeyableWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.level = .screenSaver
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.isReleasedWhenClosed = false
            window.acceptsMouseMovedEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

            let view = SelectionView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.owner = self
            view.targetScreen = screen
            window.contentView = view
            window.setFrame(screen.frame, display: false)
            windows.append(window)
            views.append(view)
        }

        if let rect = initialGlobalRect,
           let index = screens.firstIndex(where: { $0.frame.contains(rect) }) {
            let local = rect.offsetBy(dx: -screens[index].frame.minX, dy: -screens[index].frame.minY)
            views[index].setSelection(local)
        }

        NSApp.activate()
        windows.forEach { $0.orderFrontRegardless() }
        let mouse = NSEvent.mouseLocation
        let keyIndex = screens.firstIndex { $0.frame.contains(mouse) } ?? 0
        if windows.indices.contains(keyIndex) {
            windows[keyIndex].makeKey()
            windows[keyIndex].makeFirstResponder(views[keyIndex])
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            switch event.keyCode {
            case 53: self.cancel(); return nil                 // Esc
            case 36, 76: self.confirmCurrent(); return nil     // Return, Enter
            default: return event
            }
        }
    }

    func selectionStarted(in view: SelectionView) {
        for other in views where other !== view { other.clearSelection() }
        if let index = views.firstIndex(where: { $0 === view }) {
            windows[index].makeKey()
            windows[index].makeFirstResponder(view)
        }
    }

    func confirm(_ view: SelectionView) {
        guard let rect = view.selection, let screen = view.targetScreen else { return }
        finish(Selection(screen: screen, rect: rect))
    }

    func confirmCurrent() {
        if let view = views.first(where: { $0.selection != nil }) { confirm(view) }
    }

    func cancel() { finish(nil) }

    private func finish(_ selection: Selection?) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        views.removeAll()
        let completion = self.completion
        self.completion = nil
        completion?(selection)
    }
}

// MARK: - Selection view

final class SelectionView: NSView {
    weak var owner: AreaSelector?
    var targetScreen: NSScreen?
    private(set) var selection: NSRect?

    private struct Edges: OptionSet {
        let rawValue: Int
        static let left = Edges(rawValue: 1 << 0)
        static let right = Edges(rawValue: 1 << 1)
        static let top = Edges(rawValue: 1 << 2)
        static let bottom = Edges(rawValue: 1 << 3)
    }

    private enum Drag {
        case none
        case creating(origin: NSPoint)
        case moving(start: NSPoint, original: NSRect)
        case resizing(edges: Edges, original: NSRect)
    }

    private var drag: Drag = .none
    private var toolbar: NSView?
    private let minSize: CGFloat = 16
    private let handleTolerance: CGFloat = 7

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate],
                                       owner: self))
    }

    func setSelection(_ rect: NSRect) {
        selection = rect.intersection(bounds).integral
        updateToolbar()
        needsDisplay = true
    }

    func clearSelection() {
        guard selection != nil else { return }
        selection = nil
        removeToolbar()
        needsDisplay = true
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        owner?.selectionStarted(in: self)
        removeToolbar()

        if let sel = selection {
            let edges = hitEdges(at: p, in: sel)
            if !edges.isEmpty {
                drag = .resizing(edges: edges, original: sel)
                return
            }
            if sel.contains(p) {
                if event.clickCount == 2 { owner?.confirm(self); return }
                drag = .moving(start: p, original: sel)
                NSCursor.closedHand.set()
                return
            }
        }
        selection = nil
        drag = .creating(origin: p)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let p = clamp(convert(event.locationInWindow, from: nil))
        switch drag {
        case .none:
            return
        case .creating(let origin):
            selection = NSRect(x: min(origin.x, p.x), y: min(origin.y, p.y),
                               width: abs(p.x - origin.x), height: abs(p.y - origin.y))
        case .moving(let start, let original):
            var r = original.offsetBy(dx: p.x - start.x, dy: p.y - start.y)
            r.origin.x = min(max(r.origin.x, bounds.minX), bounds.maxX - r.width)
            r.origin.y = min(max(r.origin.y, bounds.minY), bounds.maxY - r.height)
            selection = r
        case .resizing(let edges, let original):
            var minX = original.minX, maxX = original.maxX, minY = original.minY, maxY = original.maxY
            if edges.contains(.left) { minX = min(p.x, maxX - minSize) }
            if edges.contains(.right) { maxX = max(p.x, minX + minSize) }
            if edges.contains(.bottom) { minY = min(p.y, maxY - minSize) }
            if edges.contains(.top) { maxY = max(p.y, minY + minSize) }
            selection = NSRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if case .creating = drag, let sel = selection, sel.width < minSize || sel.height < minSize {
            selection = nil
        }
        drag = .none
        if let sel = selection { selection = sel.intersection(bounds).integral }
        updateToolbar()
        needsDisplay = true
        updateCursor(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        updateCursor(at: convert(event.locationInWindow, from: nil))
    }

    override func cursorUpdate(with event: NSEvent) {
        updateCursor(at: convert(event.locationInWindow, from: nil))
    }

    private func updateCursor(at p: NSPoint) {
        guard let sel = selection else { NSCursor.crosshair.set(); return }
        let edges = hitEdges(at: p, in: sel)
        if edges == [.left] || edges == [.right] {
            NSCursor.resizeLeftRight.set()
        } else if edges == [.top] || edges == [.bottom] {
            NSCursor.resizeUpDown.set()
        } else if !edges.isEmpty {
            NSCursor.crosshair.set()
        } else if sel.contains(p) {
            NSCursor.openHand.set()
        } else {
            NSCursor.crosshair.set()
        }
    }

    private func hitEdges(at p: NSPoint, in r: NSRect) -> Edges {
        let t = handleTolerance
        guard r.insetBy(dx: -t, dy: -t).contains(p) else { return [] }
        var edges: Edges = []
        if abs(p.x - r.minX) <= t { edges.insert(.left) }
        if abs(p.x - r.maxX) <= t { edges.insert(.right) }
        if abs(p.y - r.minY) <= t { edges.insert(.bottom) }
        if abs(p.y - r.maxY) <= t { edges.insert(.top) }
        return edges
    }

    private func clamp(_ p: NSPoint) -> NSPoint {
        NSPoint(x: min(max(p.x, bounds.minX), bounds.maxX), y: min(max(p.y, bounds.minY), bounds.maxY))
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let dim = NSBezierPath(rect: bounds)
        if let sel = selection {
            dim.append(NSBezierPath(rect: sel))
            dim.windingRule = .evenOdd
        }
        NSColor.black.withAlphaComponent(0.4).setFill()
        dim.fill()

        guard let sel = selection else {
            drawPill("Drag to select an area  ·  Esc to cancel",
                     centeredAt: NSPoint(x: bounds.midX, y: bounds.midY), fontSize: 14)
            return
        }

        let border = NSBezierPath(rect: sel.insetBy(dx: -0.5, dy: -0.5))
        border.lineWidth = 1
        NSColor.white.setStroke()
        border.stroke()

        for point in handlePoints(for: sel) {
            let r = NSRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)
            let handle = NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2)
            NSColor.white.setFill()
            handle.fill()
            NSColor.black.withAlphaComponent(0.35).setStroke()
            handle.lineWidth = 0.5
            handle.stroke()
        }

        let scale = targetScreen?.backingScaleFactor ?? 2
        let label = "\(Int(sel.width * scale)) × \(Int(sel.height * scale))"
        let above = sel.maxY + 22 < bounds.maxY
        let y = above ? sel.maxY + 14 : sel.maxY - 16
        drawPill(label, centeredAt: NSPoint(x: sel.minX + 44, y: y), fontSize: 12)
    }

    private func handlePoints(for r: NSRect) -> [NSPoint] {
        [NSPoint(x: r.minX, y: r.minY), NSPoint(x: r.midX, y: r.minY), NSPoint(x: r.maxX, y: r.minY),
         NSPoint(x: r.minX, y: r.midY), NSPoint(x: r.maxX, y: r.midY),
         NSPoint(x: r.minX, y: r.maxY), NSPoint(x: r.midX, y: r.maxY), NSPoint(x: r.maxX, y: r.maxY)]
    }

    private func drawPill(_ text: String, centeredAt center: NSPoint, fontSize: CGFloat) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let pill = NSRect(x: center.x - size.width / 2 - 10, y: center.y - size.height / 2 - 5,
                          width: size.width + 20, height: size.height + 10)
        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
        (text as NSString).draw(at: NSPoint(x: pill.minX + 10, y: pill.minY + 5), withAttributes: attrs)
    }

    // MARK: Toolbar

    private func updateToolbar() {
        removeToolbar()
        guard let sel = selection else { return }
        let bar = NSHostingView(rootView: SelectionToolbar(
            onCancel: { [weak self] in self?.owner?.cancel() },
            onRecord: { [weak self] in
                guard let self else { return }
                self.owner?.confirm(self)
            }))
        let size = bar.fittingSize
        var origin = NSPoint(x: sel.midX - size.width / 2, y: sel.minY - size.height - 12)
        if origin.y < bounds.minY + 8 { origin.y = sel.minY + 12 }   // no room below: sit inside the area
        origin.x = min(max(origin.x, bounds.minX + 8), bounds.maxX - size.width - 8)
        bar.frame = NSRect(origin: origin, size: size)
        addSubview(bar)
        toolbar = bar
    }

    private func removeToolbar() {
        toolbar?.removeFromSuperview()
        toolbar = nil
    }
}

private struct SelectionToolbar: View {
    let onCancel: () -> Void
    let onRecord: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button("Cancel", action: onCancel)
                .buttonStyle(.bordered)
                .controlSize(.large)
            Button(action: onRecord) {
                Label("Record", systemImage: "record.circle")
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.large)
        }
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .environment(\.colorScheme, .dark)
    }
}
