import AppKit
import UniformTypeIdentifiers


struct Mark {
    let tool: Command
    let color: NSColor
    var points: [CGPoint]
    var label = ""

    var width: CGFloat = 3
    var pixelSize: CGFloat = 12
    var rect: CGRect {
        guard let a = points.first, let b = points.last else { return .zero }
        return CGRect(x: a.x, y: a.y, width: b.x-a.x, height: b.y-a.y).standardized
    }
    var textStyle: [NSAttributedString.Key: Any] {
        [.font: NSFont.boldSystemFont(ofSize: 12 + width*2), .foregroundColor: color]
    }
    func path() -> NSBezierPath {
        let path = NSBezierPath()
        guard let a = points.first, let b = points.last else { return path }
        path.lineWidth = tool == .highlight ? width*4 + 6 : width
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.move(to: a)
        switch tool {
        case .pen, .highlight:
            for p in points.dropFirst() { path.line(to: p) }
        case .line: path.line(to: b)
        case .box: path.appendRect(rect)
        case .oval: path.appendOval(in: rect)
        case .arrow:
            path.line(to: b)
            let angle = atan2(b.y-a.y, b.x-a.x)
            for offset: CGFloat in [-0.48, 0.48] {
                path.move(to: b)
                path.line(to: CGPoint(x: b.x-14*cos(angle+offset), y: b.y-14*sin(angle+offset)))
            }
        default: break
        }
        return path
    }

    func contains(_ p: CGPoint) -> Bool {
        if tool == .mosaic { return rect.contains(p) }
        if tool == .text, let a = points.first {
            return CGRect(origin: a, size: (label as NSString).size(withAttributes: textStyle)).contains(p)
        }
        let stroke = path()
        // NSBezierPath.cgPath requires macOS 14. Preserve subpaths on older Macs.
        let outline = CGMutablePath()
        var pts = [CGPoint](repeating: .zero, count: 3)
        for i in 0..<stroke.elementCount {
            switch stroke.element(at: i, associatedPoints: &pts) {
            case .moveTo: outline.move(to: pts[0])
            case .lineTo: outline.addLine(to: pts[0])
            case .curveTo: outline.addCurve(to: pts[2], control1: pts[0], control2: pts[1])
            case .closePath: outline.closeSubpath()
            default: break
            }
        }
        return outline.copy(strokingWithWidth: stroke.lineWidth+10, lineCap: .round, lineJoin: .round, miterLimit: 1).contains(p)
    }

    func draw(source: CGImage, bounds: CGRect) {
        guard let a = points.first else { return }
        if tool == .text { (label as NSString).draw(at: a, withAttributes: textStyle); return }
        if tool == .mosaic {
            let area = rect.intersection(bounds)
            guard !area.isEmpty, let context = NSGraphicsContext.current?.cgContext else { return }
            let sx = CGFloat(source.width)/bounds.width, sy = CGFloat(source.height)/bounds.height
            let crop = CGRect(x: area.minX*sx, y: (bounds.height-area.maxY)*sy, width: area.width*sx, height: area.height*sy)
            let w = max(1, Int(area.width/pixelSize)), h = max(1, Int(area.height/pixelSize))
            guard let region = source.cropping(to: crop),
                  let small = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            small.interpolationQuality = .high
            small.draw(region, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let blocks = small.makeImage() else { return }
            context.saveGState()
            context.interpolationQuality = .none
            context.draw(blocks, in: area)
            context.restoreGState()
            return
        }
        (tool == .highlight ? color.withAlphaComponent(0.38) : color).setStroke()
        path().stroke()
    }
}

struct DrawingStyle {
    static let colors: [NSColor] = [.red, .systemOrange, .systemYellow, .systemGreen, .systemBlue, .systemPurple, .black, .white]
    static let widths: [CGFloat] = [1.5, 3, 6]
    private let defaults: UserDefaults
    var colorIndex: Int
    var widthIndex: Int

    init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let c = defaults.integer(forKey: "drawing.color")
        let w = defaults.object(forKey: "drawing.width") as? Int ?? 1
        colorIndex = Self.colors.indices.contains(c) ? c : 0
        widthIndex = Self.widths.indices.contains(w) ? w : 1
    }
    func store() {
        defaults.set(colorIndex, forKey: "drawing.color")
        defaults.set(widthIndex, forKey: "drawing.width")
    }
}

struct ShotZoom {
    // Accumulate fractional scale before rounding the visible frame to screen points.
    private var scale: CGFloat = 1
    private var remainder = CGPoint.zero
    mutating func frame(_ old: CGRect, original: CGSize, anchor: CGPoint, factor: CGFloat) -> CGRect {
        let current = scale
        // Bound the window backing store even for large multi-display selections.
        let maxZoom = max(1, min(8, 8192/max(original.width, original.height),
                                 sqrt(16_000_000/(original.width*original.height))))
        scale = min(maxZoom, max(0.1, current * factor))
        guard scale != current else { return old }
        let ratio = scale / current
        let x = anchor.x + (old.minX + remainder.x - anchor.x) * ratio
        let y = anchor.y + (old.minY + remainder.y - anchor.y) * ratio
        remainder = CGPoint(x: x-x.rounded(), y: y-y.rounded())
        return CGRect(x: x.rounded(), y: y.rounded(),
                      width: max(1, (original.width * scale).rounded()),
                      height: max(1, (original.height * scale).rounded()))
    }
}

final class Canvas: NSView {
    weak var editor: Editor?
    let original: CGRect
    var style = DrawingStyle()
    var ink: NSColor { DrawingStyle.colors[style.colorIndex] }
    var width: CGFloat { DrawingStyle.widths[style.widthIndex] }
    let source: CGImage
    var tool: Command? {
        didSet { window?.invalidateCursorRects(for: self) }
    }
    private var dragOffset: CGPoint?
    var canMove: Bool { tool == nil || editor?.pinned == true }
    var marks = [Mark]() { didSet { needsDisplay = true } }
    var pixelSize: CGFloat = 12
    var undoStack = [[Mark]]()
    var redoStack = [[Mark]]()
    var changed: (() -> Void)?
    func commit(_ next: [Mark]) {
        undoStack.append(marks)
        marks = next
        redoStack.removeAll()
        changed?()
    }
    func erase(_ p: CGPoint) {
        guard let i = marks.lastIndex(where: { $0.contains(p) }) else { return }
        var next = marks
        next.remove(at: i)
        commit(next)
    }
    var draft: Mark? { didSet { needsDisplay = true } }

    init(_ image: CGImage, size: CGSize) {
        source = image
        original = CGRect(origin: .zero, size: size)
        super.init(frame: CGRect(origin: .zero, size: size))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func scrollWheel(with event: NSEvent) { editor?.zoom(event) }

    // Keep every annotation in original screen points, independent of preview zoom.
    func imagePoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x * original.width / bounds.width, y: point.y * original.height / bounds.height)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.scaleBy(x: bounds.width / original.width, y: bounds.height / original.height)
        render(context)
        context.restoreGState()
    }
    private func render(_ context: CGContext) {
        context.draw(source, in: original)
        for mark in marks { mark.draw(source: source, bounds: original) }
        draft?.draw(source: source, bounds: original)
    }

    // Render annotations in the same coordinates as the preview at native pixel resolution.
    func output() -> NSBitmapImageRep? {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: source.width, pixelsHigh: source.height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(source.width)/original.width, y: CGFloat(source.height)/original.height)
        render(context.cgContext)
        NSGraphicsContext.restoreGraphicsState()
        bitmap.size = original.size
        return bitmap
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: canMove ? .openHand : .crosshair) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { canMove }
    override func mouseDown(with event: NSEvent) {
        guard let tool, editor?.pinned != true else {
            window?.makeKeyAndOrderFront(nil)
            if editor?.pinned == true && event.clickCount == 2 {
                editor?.show()
            } else {
                dragOffset = event.locationInWindow
            }
            return
        }
        let p = imagePoint(convert(event.locationInWindow, from: nil))
        if tool == .eraser { erase(p); return }
        var mark = Mark(tool: tool, color: ink, points: [p], width: width, pixelSize: pixelSize)
        if tool == .text {
            let alert = NSAlert()
            alert.messageText = "添加文字"
            let field = NSTextField(frame: CGRect(x: 0, y: 0, width: 280, height: 26))
            alert.accessoryView = field
            alert.addButton(withTitle: "添加")
            alert.addButton(withTitle: "取消")
            alert.window.initialFirstResponder = field
            guard alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty else { return }
            mark.label = field.stringValue
            commit(marks + [mark])
        } else { draft = mark }
    }
    override func mouseDragged(with event: NSEvent) {
        if let offset = dragOffset, let window {
            let p = window.convertPoint(toScreen: event.locationInWindow)
            window.setFrameOrigin(CGPoint(x: p.x - offset.x, y: p.y - offset.y))
            return
        }
        guard !canMove else { return }
        let p = imagePoint(convert(event.locationInWindow, from: nil))
        if tool == .eraser { erase(p); return }
        draft?.points.append(p)
    }
    override func mouseUp(with event: NSEvent) {
        dragOffset = nil
        guard let mark = draft else { return }
        draft = nil
        if mark.points.count > 1 { commit(marks + [mark]) }
    }
    override func rightMouseDown(with event: NSEvent) {
        guard editor?.pinned == true else { return }
        let menu = NSMenu()
        for (name, action) in [("取消置顶并编辑", #selector(Editor.show)), ("复制", #selector(Editor.copyShot)), ("保存…", #selector(Editor.save)), ("关闭贴图", #selector(Editor.dismiss))] {
            menu.addItem(withTitle: name, action: action, keyEquivalent: "").target = editor
        }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}

final class Editor: NSObject, NSWindowDelegate {
    lazy var floating = FloatingBar(self)
    var reader: ReaderWindow?
    let clipboard: NSPasteboard
    let canvas: Canvas
    let window: NSWindow
    private(set) var pinned = false
    private var zoomState = ShotZoom()
    var onClose: ((Editor) -> Void)?


    init(_ image: CGImage, frame: CGRect, clipboard: NSPasteboard = .general) {
        self.clipboard = clipboard
        canvas = Canvas(image, size: frame.size)
        window = ShotWindow(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.animationBehavior = .none
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.hasShadow = false
        window.contentView = canvas
        window.setFrame(frame, display: false)
        canvas.editor = self
        canvas.wantsLayer = true
        canvas.layer?.borderColor = NSColor.systemBlue.cgColor
        canvas.layer?.borderWidth = 1
        canvas.changed = { [weak self] in self?.floating.refresh() }
    }

    func zoom(_ event: NSEvent) {
        guard let host = event.window, host === window, event.scrollingDeltaY != 0,
              canvas.draft == nil, event.momentumPhase.isEmpty else { return }
        let steps = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 12 : event.scrollingDeltaY
        zoom(steps: steps, at: host.convertPoint(toScreen: event.locationInWindow))
    }

    func zoom(steps: CGFloat, at anchor: CGPoint) {
        let factor = pow(1.1, min(4, max(-4, steps)))
        let frame = zoomState.frame(window.frame, original: canvas.original.size, anchor: anchor, factor: factor)
        guard frame != window.frame else { return }
        window.setFrame(frame, display: true)
        floating.place()
    }

    func windowDidMove(_ notification: Notification) { floating.place() }
    func windowDidBecomeKey(_ notification: Notification) { floating.refresh() }

    func execute(_ command: Command) {
        switch command {
        case .pin: stick()
        case .copy: copyShot()
        case .done: if writeImage() { dismiss() }
        case .save: save()
        case .recognize, .translate, .speak:
            if reader == nil { reader = ReaderWindow(clipboard: clipboard) }
            reader?.open(command, image: canvas.source)
        case .undo: undoMark()
        case .redo: redoMark()
        default: if Command.groups[2].contains(command) { floating.select(command) }
        }
    }

    func undoMark() {
        guard let previous = canvas.undoStack.popLast() else { return }
        canvas.redoStack.append(canvas.marks)
        canvas.marks = previous
        floating.refresh()
    }
    func redoMark() {
        guard let next = canvas.redoStack.popLast() else { return }
        canvas.undoStack.append(canvas.marks)
        canvas.marks = next
        floating.refresh()
    }
    @objc func show() {
        if pinned {
            pinned = false
            window.level = .normal
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            canvas.layer?.borderWidth = 1
            canvas.toolTip = nil
            window.invalidateCursorRects(for: canvas)
        }
        window.displayIfNeeded()
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        floating.place()
    }
    @objc func dismiss() { window.close() }
    func windowWillClose(_ notification: Notification) { floating.hide(); reader?.window.close(); onClose?(self) }
    @objc func copyShot() {
        if writeImage() { delegate.status.button?.toolTip = "截图已复制" }
    }
    func writeImage() -> Bool {
        guard let image = canvas.output()?.cgImage else { NSSound.beep(); return false }
        let board = clipboard
        board.clearContents()
        return board.writeObjects([NSImage(cgImage: image, size: canvas.original.size)])
    }
    @objc func save() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "截图-\(Int(Date().timeIntervalSince1970)).png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard let data = canvas.output()?.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: url, options: .atomic)
            window.title = "已保存  ·  " + url.lastPathComponent
        } catch { NSAlert(error: error).runModal() }
    }
    @objc func stick() {
        guard !pinned else { return }
        pinned = true
        floating.hide()
        reader?.window.close()
        canvas.layer?.borderWidth = 0
        canvas.toolTip = "滚轮缩放 · 拖动移动 · 双击编辑 · Esc 关闭"
        window.invalidateCursorRects(for: canvas)
        window.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        window.level = .floating
        window.orderFrontRegardless()
    }
}
