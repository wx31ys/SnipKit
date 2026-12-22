import AppKit
import UniformTypeIdentifiers


struct Mark {
    let tool: Command
    let color: NSColor
    var points: [CGPoint]
    var label = ""
    var textSize: CGSize = .zero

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

    func draw(source: CGImage, bounds: CGRect) {
        guard let a = points.first else { return }
        if tool == .eraser, let context = NSGraphicsContext.current?.cgContext {
            context.saveGState()
            context.setBlendMode(.clear)
            context.setLineWidth(width)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.fillEllipse(in: CGRect(x:a.x-width/2,y:a.y-width/2,width:width,height:width))
            context.addLines(between: points)
            context.strokePath()
            context.restoreGState()
            return
        }
        if tool == .text {
            (label as NSString).draw(with:CGRect(origin:a,size:textSize),
                                     options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:textStyle)
            return
        }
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

private final class InlineText: NSTextView {
    weak var canvas: Canvas?
    override func insertNewline(_ sender: Any?) {
        if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
            super.insertNewline(sender)
        } else { canvas?.finishText() }
    }
    override func cancelOperation(_ sender: Any?) { canvas?.finishText(cancel: true) }
    override func didChangeText() {
        super.didChangeText()
        canvas?.layoutText()
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            switch event.charactersIgnoringModifiers {
            case "a": selectAll(nil)
            case "c": copy(nil)
            case "x": cut(nil)
            case "v": pasteAsPlainText(nil)
            case "z": undoManager?.undo()
            default: return super.performKeyEquivalent(with:event)
            }
            return true
        }
        return super.performKeyEquivalent(with:event)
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
    private var input: InlineText?
    private var textAnchor = CGPoint.zero
    var typing: Bool { input != nil }
    private func beginText(at p: CGPoint) {
        let field = InlineText(frame: NSRect(x:0,y:0,width:32,height:30))
        input = field
        textAnchor = p
        field.canvas = self
        field.drawsBackground = false
        field.isRichText = false
        field.allowsUndo = true
        field.isVerticallyResizable = false
        field.textContainerInset = .zero
        field.textContainer?.lineFragmentPadding = 0
        field.textContainer?.widthTracksTextView = false
        field.wantsLayer = true
        field.layer?.borderColor = NSColor.systemBlue.cgColor
        field.layer?.borderWidth = 1
        addSubview(field)
        layoutText()
        window?.makeFirstResponder(field)
    }
    func layoutText() {
        guard let field = input else { return }
        let scale = bounds.width / original.width
        let font = NSFont.boldSystemFont(ofSize:(12 + width*2)*scale)
        if field.font != font { field.font = font }
        if field.textColor != ink { field.textColor = ink }
        field.insertionPointColor = ink
        let size = ((field.string + "|") as NSString).size(withAttributes:[.font:font])
        let w = min(bounds.width, max(32, ceil(size.width)+8))
        field.textContainer?.containerSize = CGSize(width:w,height:100000)
        guard let layout = field.layoutManager, let container = field.textContainer else { return }
        layout.ensureLayout(for:container)
        let line = layout.defaultLineHeight(for:font)
        let h = min(bounds.height,ceil(max(line,layout.usedRect(for:container).height,layout.extraLineFragmentRect.maxY))+3)
        let top = min(bounds.height,textAnchor.y*scale + line/2)
        field.frame = CGRect(x:min(textAnchor.x*scale,bounds.width-w),
                             y:max(0,top-h),width:w,height:h)
    }
    func finishText(cancel: Bool = false) {
        guard let field = input else { return }
        input = nil
        let value = field.string
        let origin = imagePoint(field.frame.origin)
        let size = CGSize(width:field.frame.width*original.width/bounds.width,
                          height:field.frame.height*original.height/bounds.height)
        window?.makeFirstResponder(nil)
        field.removeFromSuperview()
        guard !cancel, !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        commit(marks + [Mark(tool:.text,color:ink,points:[origin],label:value,textSize:size,width:width)])
    }
    var eraserSize: CGFloat = 12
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
        // Clear only the annotation layer, leaving the captured image intact.
        guard !marks.isEmpty || draft != nil else { return }
        context.beginTransparencyLayer(auxiliaryInfo:nil)
        for mark in marks { mark.draw(source: source, bounds: original) }
        draft?.draw(source: source, bounds: original)
        context.endTransparencyLayer()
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

    override func resetCursorRects() { addCursorRect(bounds, cursor: canMove ? .openHand : (tool == .text ? .iBeam : .crosshair)) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { canMove }
    override func mouseDown(with event: NSEvent) {
        if typing { finishText(); return }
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
        if tool == .text { beginText(at:p); return }
        if tool == .eraser && marks.isEmpty { return }
        draft = Mark(tool: tool, color: ink, points: [p], width: tool == .eraser ? eraserSize : width, pixelSize: pixelSize)
    }
    override func mouseDragged(with event: NSEvent) {
        if let offset = dragOffset, let window {
            let p = window.convertPoint(toScreen: event.locationInWindow)
            window.setFrameOrigin(CGPoint(x: p.x - offset.x, y: p.y - offset.y))
            return
        }
        guard !canMove else { return }
        let p = imagePoint(convert(event.locationInWindow, from: nil))
        draft?.points.append(p)
    }
    override func mouseUp(with event: NSEvent) {
        dragOffset = nil
        guard let mark = draft else { return }
        draft = nil
        if mark.tool == .eraser || mark.points.count > 1 { commit(marks + [mark]) }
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
    let window: ShotWindow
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
        window.enterEditingMode()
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
        canvas.layoutText()
        floating.place()
    }

    func windowDidMove(_ notification: Notification) { floating.place() }
    func windowDidBecomeKey(_ notification: Notification) { floating.refresh() }

    func execute(_ command: Command) {
        canvas.finishText()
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
            window.enterEditingMode()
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
        var behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        if #available(macOS 13, *) { behavior.insert(.canJoinAllApplications) }
        window.collectionBehavior = behavior
        // Above ordinary panels and status windows, below menus and the selection overlay.
        window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        window.orderFrontRegardless()
    }
}
