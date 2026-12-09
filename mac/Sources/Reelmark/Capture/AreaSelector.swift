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

    /// Aspect-ratio lock, shared by every screen's overlay and remembered for next time.
    var aspect: AreaAspect = Prefs.areaAspect {
        didSet { Prefs.areaAspect = aspect }
    }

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
            // Typing in the toolbar's size fields: keys belong to the field. Esc just leaves the field.
            if let editor = event.window?.firstResponder as? NSTextView, editor.isFieldEditor {
                guard event.keyCode == 53 else { return event }
                event.window?.makeFirstResponder(event.window?.contentView)
                return nil
            }
            let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
            switch event.keyCode {
            case 53: self.cancel(); return nil                 // Esc
            case 36, 76: self.confirmCurrent(); return nil     // Return, Enter
            case 123: self.nudge(dx: -step, dy: 0); return nil // arrows move the area; ⇧ moves 10 points
            case 124: self.nudge(dx: step, dy: 0); return nil
            case 125: self.nudge(dx: 0, dy: -step); return nil
            case 126: self.nudge(dx: 0, dy: step); return nil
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

    private func nudge(dx: CGFloat, dy: CGFloat) {
        views.first(where: { $0.selection != nil })?.nudge(dx: dx, dy: dy)
    }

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

    /// `exact` keeps fractional points, so a typed pixel size isn't rounded away on Retina screens.
    func setSelection(_ rect: NSRect, exact: Bool = false) {
        let clipped = rect.intersection(bounds)
        selection = exact ? clipped : clipped.integral
        updateToolbar()
        needsDisplay = true
    }

    private var aspectRatio: CGFloat? { owner?.aspect.ratio }

    func nudge(dx: CGFloat, dy: CGFloat) {
        guard var r = selection else { return }
        r.origin.x = min(max(r.minX + dx, bounds.minX), bounds.maxX - r.width)
        r.origin.y = min(max(r.minY + dy, bounds.minY), bounds.maxY - r.height)
        setSelection(r, exact: true)
    }

    /// Locks the ratio and reshapes the current area to it, keeping its centre.
    func applyAspect(_ aspect: AreaAspect) {
        owner?.aspect = aspect
        guard let ratio = aspect.ratio, let sel = selection else {
            updateToolbar()
            needsDisplay = true
            return
        }
        var size = sel.size
        if size.width / size.height > ratio { size.width = size.height * ratio } else { size.height = size.width / ratio }
        setSelection(centered(size, around: NSPoint(x: sel.midX, y: sel.midY)), exact: true)
    }

    /// Sets an exact size in pixels (what the video will be at full resolution), shrunk to fit if needed.
    func applyPixelSize(width: Int, height: Int) {
        guard width > 0, height > 0 else { return }
        let scale = targetScreen?.backingScaleFactor ?? 2
        var size = NSSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale)
        let fit = min(1, bounds.width / size.width, bounds.height / size.height)
        size = NSSize(width: size.width * fit, height: size.height * fit)
        owner?.aspect = AreaAspect.matching(width: width, height: height)
        let center = selection.map { NSPoint(x: $0.midX, y: $0.midY) } ?? NSPoint(x: bounds.midX, y: bounds.midY)
        setSelection(centered(size, around: center), exact: true)
    }

    private func centered(_ size: NSSize, around center: NSPoint) -> NSRect {
        var r = NSRect(x: (center.x - size.width / 2).rounded(), y: (center.y - size.height / 2).rounded(),
                       width: size.width, height: size.height)
        r.origin.x = min(max(r.origin.x, bounds.minX), bounds.maxX - r.width)
        r.origin.y = min(max(r.origin.y, bounds.minY), bounds.maxY - r.height)
        return r
    }

    /// A new area dragged from `origin` towards `p` with a locked ratio, kept on screen.
    private func lockedRect(from origin: NSPoint, to p: NSPoint, ratio: CGFloat) -> NSRect {
        let towardsRight = p.x >= origin.x
        let towardsTop = p.y >= origin.y
        var w = max(abs(p.x - origin.x), abs(p.y - origin.y) * ratio)
        var h = w / ratio
        let roomX = towardsRight ? bounds.maxX - origin.x : origin.x - bounds.minX
        let roomY = towardsTop ? bounds.maxY - origin.y : origin.y - bounds.minY
        if w > roomX { w = roomX; h = w / ratio }
        if h > roomY { h = roomY; w = h * ratio }
        return NSRect(x: towardsRight ? origin.x : origin.x - w, y: towardsTop ? origin.y : origin.y - h,
                      width: w, height: h)
    }

    /// Reshapes a freely resized area to the locked ratio. Corners follow the larger change and keep the
    /// opposite corner fixed; edges keep the area centred the other way. Nil if it would leave the screen.
    private func lockedResize(_ r: NSRect, edges: Edges, original: NSRect, ratio: CGFloat) -> NSRect? {
        let horizontal = edges.contains(.left) || edges.contains(.right)
        let vertical = edges.contains(.top) || edges.contains(.bottom)
        var w = r.width, h = r.height, x = r.minX, y = r.minY
        if horizontal && vertical {
            if w / h > ratio { h = w / ratio } else { w = h * ratio }
            x = edges.contains(.left) ? original.maxX - w : original.minX
            y = edges.contains(.bottom) ? original.maxY - h : original.minY
        } else if horizontal {
            h = w / ratio
            y = original.midY - h / 2
        } else {
            w = h * ratio
            x = original.midX - w / 2
        }
        let result = NSRect(x: x, y: y, width: w, height: h)
        guard w >= minSize, h >= minSize, bounds.insetBy(dx: -0.5, dy: -0.5).contains(result) else { return nil }
        return result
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
            if let ratio = aspectRatio {
                selection = lockedRect(from: origin, to: p, ratio: ratio)
            } else {
                selection = NSRect(x: min(origin.x, p.x), y: min(origin.y, p.y),
                                   width: abs(p.x - origin.x), height: abs(p.y - origin.y))
            }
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
            let free = NSRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            if let ratio = aspectRatio {
                // Stops at the screen edge rather than breaking the ratio.
                guard let locked = lockedResize(free, edges: edges, original: original, ratio: ratio) else { return }
                selection = locked
            } else {
                selection = free
            }
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if case .creating = drag, let sel = selection, sel.width < minSize || sel.height < minSize {
            selection = nil
        }
        drag = .none
        if let sel = selection {
            selection = aspectRatio == nil ? sel.intersection(bounds).integral : sel.intersection(bounds)
        }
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
        var label = "\(Int((sel.width * scale).rounded())) × \(Int((sel.height * scale).rounded()))"
        if let aspect = owner?.aspect, aspect != .free { label += "  ·  \(aspect.label)" }
        let above = sel.maxY + 22 < bounds.maxY
        let y = above ? sel.maxY + 14 : sel.maxY - 16
        drawPill(label, leadingX: sel.minX, centerY: y, fontSize: 12)
    }

    private func handlePoints(for r: NSRect) -> [NSPoint] {
        [NSPoint(x: r.minX, y: r.minY), NSPoint(x: r.midX, y: r.minY), NSPoint(x: r.maxX, y: r.minY),
         NSPoint(x: r.minX, y: r.midY), NSPoint(x: r.maxX, y: r.midY),
         NSPoint(x: r.minX, y: r.maxY), NSPoint(x: r.midX, y: r.maxY), NSPoint(x: r.maxX, y: r.maxY)]
    }

    /// A pill whose left edge lines up with `leadingX`.
    private func drawPill(_ text: String, leadingX: CGFloat, centerY: CGFloat, fontSize: CGFloat) {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .medium)]
        let width = (text as NSString).size(withAttributes: attrs).width + 20
        let x = min(max(leadingX + width / 2, bounds.minX + width / 2 + 4), bounds.maxX - width / 2 - 4)
        drawPill(text, centeredAt: NSPoint(x: x, y: centerY), fontSize: fontSize)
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
        let scale = targetScreen?.backingScaleFactor ?? 2
        // Changes are applied on the next turn of the run loop: applying them rebuilds this toolbar,
        // which shouldn't happen while its own button is still handling the click.
        let bar = NSHostingView(rootView: SelectionToolbar(
            pixelWidth: Int((sel.width * scale).rounded()),
            pixelHeight: Int((sel.height * scale).rounded()),
            aspect: owner?.aspect ?? .free,
            onAspect: { [weak self] aspect in
                guard let view = self else { return }
                Task { @MainActor in view.applyAspect(aspect) }
            },
            onSize: { [weak self] w, h in
                guard let view = self else { return }
                Task { @MainActor in view.applyPixelSize(width: w, height: h) }
            },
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
    let pixelWidth: Int
    let pixelHeight: Int
    let aspect: AreaAspect
    let onAspect: (AreaAspect) -> Void
    let onSize: (Int, Int) -> Void
    let onCancel: () -> Void
    let onRecord: () -> Void

    @State private var widthText: String
    @State private var heightText: String

    init(pixelWidth: Int, pixelHeight: Int, aspect: AreaAspect,
         onAspect: @escaping (AreaAspect) -> Void, onSize: @escaping (Int, Int) -> Void,
         onCancel: @escaping () -> Void, onRecord: @escaping () -> Void) {
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.aspect = aspect
        self.onAspect = onAspect
        self.onSize = onSize
        self.onCancel = onCancel
        self.onRecord = onRecord
        _widthText = State(initialValue: String(pixelWidth))
        _heightText = State(initialValue: String(pixelHeight))
    }

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                Picker("Aspect ratio", selection: Binding(get: { aspect }, set: { onAspect($0) })) {
                    ForEach(AreaAspect.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
                Section("Size") {
                    ForEach(AreaSizePreset.all) { preset in
                        Button("\(preset.width) × \(preset.height)   \(preset.name)") {
                            onSize(preset.width, preset.height)
                        }
                    }
                }
            } label: {
                Label(aspect.label, systemImage: aspect == .free ? "aspectratio" : "lock")
            }
            .menuStyle(.button)
            .buttonStyle(.bordered)
            .controlSize(.large)
            .fixedSize()
            .help("Lock the aspect ratio or pick a common video size")

            HStack(spacing: 4) {
                sizeField($widthText)
                Text("×").foregroundStyle(.secondary)
                sizeField($heightText)
                Text("px").font(.callout).foregroundStyle(.secondary)
            }
            .help("Exact size in pixels. Press Return to apply.")

            Divider().frame(height: 22)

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

    private func sizeField(_ text: Binding<String>) -> some View {
        TextField("", text: text)
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(width: 58)
            .onSubmit(applyTypedSize)
    }

    private func applyTypedSize() {
        guard let w = Int(widthText.filter(\.isNumber)), let h = Int(heightText.filter(\.isNumber)),
              w >= 32, h >= 32 else {
            widthText = String(pixelWidth)
            heightText = String(pixelHeight)
            return
        }
        onSize(w, h)
    }
}
