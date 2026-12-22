import AppKit

final class ShotWindow: NSPanel {
    // Above floating palettes, below modal dialogs and pinned shots.
    static let editingLevel = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
    func enterEditingMode() {
        level = Self.editingLevel
        var behavior: NSWindow.CollectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        if #available(macOS 13, *) { behavior.insert(.canJoinAllApplications) }
        collectionBehavior = behavior
    }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class BarPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 320, height: 40), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        animationBehavior = .none
        level = ShotWindow.editingLevel
        hidesOnDeactivate = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        let v = contentView!
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor(white: 0.98, alpha: 1).cgColor
        v.layer?.borderColor = NSColor.systemBlue.cgColor
        v.layer?.borderWidth = 1.25
        v.layer?.cornerRadius = 7
        v.appearance = NSAppearance(named: .aqua)
    }
}

private final class Grip: NSImageView {
    override func mouseDown(with event: NSEvent) { window?.parent?.performDrag(with: event) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
}

final class FloatingBar: NSObject {
    weak var editor: Editor?
    let bar = BarPanel()
    let options = BarPanel()
    var buttons = [Command: NSButton]()
    let colors = DrawingStyle.colors
    let widths = DrawingStyle.widths
    var expanded = false

    init(_ editor: Editor) {
        super.init()
        self.editor = editor
        let grip = Grip(frame: NSRect(x: 3, y: 6, width: 19, height: 28))
        grip.image = NSImage(systemSymbolName: "circle.grid.2x2.fill", accessibilityDescription: "拖动截图")
        grip.contentTintColor = .secondaryLabelColor
        grip.toolTip = "拖动截图"
        bar.contentView?.addSubview(grip)
        let groups: [[(Command, String)]] = [
            [(.box,"rectangle"),(.oval,"oval"),(.line,"line.diagonal"),(.arrow,"arrow.up.right"),
             (.pen,"pencil"),(.highlight,"highlighter"),(.mosaic,"checkerboard.rectangle"),(.text,"textformat"),(.eraser,"eraser")],
            [(.undo,"arrow.uturn.backward"),(.redo,"arrow.uturn.forward")],
            [(.recognize,"text.viewfinder"),(.translate,"character.bubble"),(.speak,"speaker.wave.2")],
            [(.save,"square.and.arrow.down"),(.pin,"pin"),(.done,"checkmark")]
        ]
        var x: CGFloat = 23
        for (i, group) in groups.enumerated() {
            if i > 0 {
                let line = NSBox(frame: NSRect(x: x+3, y: 7, width: 1, height: 26))
                line.boxType = .separator
                bar.contentView?.addSubview(line)
                x += 8
            }
            for (command, icon) in group {
                let b = makeButton(bar, x, command.title, #selector(tap))
                b.tag = command.rawValue
                b.image = NSImage(systemSymbolName: icon, accessibilityDescription: command.title)
                if b.image == nil { b.title = String(command.title.prefix(1)) }
                b.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
                buttons[command] = b
                x += 30
            }
        }
        let close = makeButton(bar, x, "关闭截图（Esc）", #selector(closeShot))
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭")
        bar.setContentSize(NSSize(width: x+35, height: 40))
        refresh()
    }

    func makeButton(_ panel: NSPanel, _ x: CGFloat, _ title: String, _ action: Selector) -> NSButton {
        let b = NSButton(title: "", target: self, action: action)
        b.frame = NSRect(x: x, y: 5, width: 30, height: 30)
        b.isBordered = false
        b.toolTip = title
        b.setAccessibilityLabel(title)
        b.wantsLayer = true
        b.layer?.cornerRadius = 5
        panel.contentView?.addSubview(b)
        return b
    }

    func refresh() {
        guard let canvas = editor?.canvas else { return }
        for (command, button) in buttons {
            let active = command == canvas.tool
            button.layer?.backgroundColor = active ? NSColor.systemBlue.cgColor : nil
            button.contentTintColor = active ? .white : (command == .done ? .systemBlue : .darkGray)
            button.toolTip = command.title + (delegate.bindings.values[command].map { "  " + $0.name } ?? "")
        }
        buttons[.undo]?.isEnabled = !canvas.undoStack.isEmpty
        buttons[.redo]?.isEnabled = !canvas.redoStack.isEmpty
    }

    func place() {
        guard let editor, !editor.pinned, editor.window.isVisible else { return }
        let window = editor.window
        let rect = window.frame
        let area = (window.screen ?? NSScreen.main!).visibleFrame.insetBy(dx: 6, dy: 6)
        let aligned = rect.width < bar.frame.width ? rect.midX-bar.frame.width/2 : rect.maxX-bar.frame.width
        let x = max(area.minX, min(area.maxX-bar.frame.width, aligned))
        let below = rect.minY - 92 >= area.minY || rect.maxY + 92 > area.maxY
        let y = below ? max(area.minY+45, rect.minY-46) : rect.maxY+6
        bar.setFrameOrigin(NSPoint(x: x, y: y))
        if bar.parent == nil { window.addChildWindow(bar, ordered: .above) }
        bar.orderFront(nil)
        if expanded {
            options.setFrameOrigin(NSPoint(x: x, y: y + (below ? -44 : 44)))
            if options.parent == nil { window.addChildWindow(options, ordered: .above) }
            options.orderFront(nil)
        } else { options.orderOut(nil) }
    }
    func hide() {
        for panel in [bar, options] {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
    }
    @objc func closeShot() { editor?.dismiss() }
    @objc func tap(_ sender: NSButton) {
        guard let command = Command(rawValue: sender.tag) else { return }
        editor?.window.makeKeyAndOrderFront(nil)
        editor?.execute(command)
    }
    func select(_ tool: Command) {
        guard let canvas = editor?.canvas else { return }
        canvas.tool = canvas.tool == tool ? nil : tool
        expanded = canvas.tool != nil
        refresh()
        if expanded { rebuildOptions() }
        place()
    }
    func rebuildOptions() {
        guard let canvas = editor?.canvas, let v = options.contentView else { return }
        v.subviews.forEach { $0.removeFromSuperview() }
        if canvas.tool == .mosaic || canvas.tool == .eraser {
            let erase = canvas.tool == .eraser
            options.setContentSize(NSSize(width: 228, height: 40))
            let label = NSTextField(labelWithString: erase ? "橡皮大小" : "马赛克大小")
            label.frame = NSRect(x: 12, y: 10, width: 78, height: 20)
            v.addSubview(label)
            let slider = NSSlider(value: Double(erase ? canvas.eraserSize : canvas.pixelSize), minValue: erase ? 1 : 3, maxValue: 40, target: self, action: #selector(pixel))
            slider.frame = NSRect(x: 90, y: 8, width: 125, height: 24)
            slider.setAccessibilityLabel(label.stringValue)
            v.addSubview(slider)
            return
        }
        options.setContentSize(NSSize(width: 348, height: 40))
        for i in 0..<(widths.count+colors.count) {
            let size = i < widths.count
            let idx = size ? i : i-widths.count
            let name = size ? ["细","中","粗"][idx] : ["红","橙","黄","绿","蓝","紫","黑","白"][idx]
            let b = makeButton(options, 5+CGFloat(i)*30+(size ? 0 : 8), name, #selector(style))
            b.tag = i
            let selected = size ? canvas.width == widths[idx] : canvas.ink == colors[idx]
            b.layer?.borderWidth = selected ? 2 : 0
            b.layer?.borderColor = NSColor.systemBlue.cgColor
            let diameter: CGFloat = size ? 5 + CGFloat(idx)*6 : 18
            let color = size ? NSColor.darkGray : colors[idx]
            b.image = NSImage(size: NSSize(width: 22, height: 22), flipped: false) { r in
                let circle = NSBezierPath(ovalIn: r.insetBy(dx: (22-diameter)/2, dy: (22-diameter)/2))
                color.setFill()
                circle.fill()
                NSColor(white: 0, alpha: 0.18).setStroke()
                circle.stroke()
                return true
            }
        }
    }
    @objc func style(_ sender: NSButton) {
        guard let canvas = editor?.canvas else { return }
        if sender.tag < widths.count { canvas.style.widthIndex = sender.tag }
        else { canvas.style.colorIndex = sender.tag - widths.count }
        canvas.style.store()
        canvas.layoutText()
        rebuildOptions()
    }
    @objc func pixel(_ sender: NSSlider) {
        guard let canvas = editor?.canvas else { return }
        if canvas.tool == .eraser { canvas.eraserSize = CGFloat(sender.doubleValue) }
        else { canvas.pixelSize = CGFloat(sender.doubleValue) }
    }
}
