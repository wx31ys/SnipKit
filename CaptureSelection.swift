import AppKit
import Carbon

// AppKit uses global points from the bottom left. Quartz and screencapture
// use points from the top left of the primary display, even on a second screen.
struct CaptureTarget {
    let frame: CGRect
    var windowID: CGWindowID? = nil

    static func flip(_ rect: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryTop - rect.maxY, width: rect.width, height: rect.height)
    }
    func arguments(primaryTop: CGFloat) -> [String] {
        if let id = windowID { return ["-o", "-l", String(id)] }
        let r = Self.flip(frame, primaryTop: primaryTop)
        return ["-R\(Int(r.minX)),\(Int(r.minY)),\(Int(r.width)),\(Int(r.height))"]
    }
}

private final class SelectionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class SelectionView: NSView {
    weak var picker: CaptureSelection?
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.18).setFill()
        bounds.fill()
        guard let window, let target = picker?.target else { return }
        let r = window.convertFromScreen(target.frame)
        NSColor.black.withAlphaComponent(0.002).setFill()
        r.fill(using: .copy)
        NSColor.systemBlue.setStroke()
        NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)).stroke()
    }
    private func location(_ event: NSEvent) -> CGPoint {
        let p = window!.convertPoint(toScreen: event.locationInWindow)
        return CGPoint(x: p.x.rounded(), y: p.y.rounded())
    }
    override func mouseDown(with event: NSEvent) { picker?.begin(location(event)) }
    override func mouseDragged(with event: NSEvent) { picker?.move(location(event)) }
    override func mouseMoved(with event: NSEvent) { picker?.move(location(event)) }
    override func mouseUp(with event: NSEvent) { picker?.end(location(event)) }
    override func rightMouseDown(with event: NSEvent) { picker?.cancel() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == kVK_Escape { picker?.cancel() }
        if event.keyCode == kVK_Space && !event.isARepeat { picker?.toggle() }
    }
}

final class CaptureSelection {
    private let windowOnly: Bool
    private var pickingWindow: Bool
    private var panels: [NSPanel] = []
    private var windows: [CaptureTarget] = []
    private var start: CGPoint?
    private var draggingRegion = false
    private(set) var target: CaptureTarget?
    private var completion: ((CaptureTarget?) -> Void)?

    init(windowOnly: Bool, completion: @escaping (CaptureTarget?) -> Void) {
        self.windowOnly = windowOnly
        pickingWindow = windowOnly
        self.completion = completion
    }

    func show() {
        guard let main = NSScreen.screens.first else { cancel(); return }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let shots = Set(NSApp.windows.compactMap { window -> CGWindowID? in
            guard window is ShotWindow, window.isVisible, window.windowNumber > 0 else { return nil }
            return CGWindowID(window.windowNumber)
        })
        windows = list.compactMap { info in
            guard let number = info[kCGWindowNumber as String] as? CGWindowID,
                  let layer = info[kCGWindowLayer as String] as? Int, layer == 0 || shots.contains(number),
                  let raw = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: raw), !rect.isEmpty,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { return nil }
            return CaptureTarget(frame: CaptureTarget.flip(rect, primaryTop: main.frame.maxY), windowID: number)
        }
        for screen in NSScreen.screens {
            let panel = SelectionPanel(contentRect: screen.frame, styleMask: [.borderless,.nonactivatingPanel],
                                       backing: .buffered, defer: false)
            panel.setFrame(screen.frame, display: false)
            panel.animationBehavior = .none
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.acceptsMouseMovedEvents = true
            let view = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.picker = self
            panel.contentView = view
            panel.makeFirstResponder(view)
            panels.append(panel)
            panel.orderFrontRegardless()
        }
        (panels.first { $0.frame.contains(NSEvent.mouseLocation) } ?? panels.first)?.makeKey()
        move(NSEvent.mouseLocation)
    }
    func toggle() {
        guard !windowOnly, start == nil else { return }
        pickingWindow.toggle()
        target = nil
        move(NSEvent.mouseLocation)
    }
    func begin(_ p: CGPoint) {
        if !pickingWindow { start = p }
        move(p)
    }
    private func clickTarget(at point: CGPoint) -> CaptureTarget? {
        if let window = windows.first(where: { $0.frame.contains(point) }) { return window }
        guard !pickingWindow,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else { return nil }
        return CaptureTarget(frame: screen.frame)
    }
    func move(_ p: CGPoint) {
        guard completion != nil else { return }
        if let a = start {
            // Once a drag begins, returning to the origin must never capture a whole window.
            if max(abs(p.x - a.x), abs(p.y - a.y)) >= 4 { draggingRegion = true }
            if draggingRegion {
                let r = CGRect(x: a.x, y: a.y, width: p.x-a.x, height: p.y-a.y).standardized
                target = r.isEmpty ? nil : CaptureTarget(frame: r)
            } else {
                target = clickTarget(at: a)
            }
        } else {
            target = clickTarget(at: p)
        }
        for panel in panels { panel.contentView?.needsDisplay = true }
    }
    func end(_ p: CGPoint) {
        move(p)
        finish(target)
    }
    func cancel() { finish(nil) }
    private func finish(_ value: CaptureTarget?) {
        guard let action = completion else { return }
        completion = nil
        // Window capture reads only the requested ID. Keep the highlight until
        // the editor is ready, so there is no intervening frame of bare desktop.
        if value?.windowID != nil {
            // Never block a permission dialog behind a stalled screenshot.
            for panel in panels { panel.ignoresMouseEvents = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.dismiss() }
            action(value)
            return
        }
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { action(value) }
    }
    func dismiss() {
        for panel in panels { panel.orderOut(nil) }
        panels.removeAll()
    }
}
