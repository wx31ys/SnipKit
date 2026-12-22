// Run in a standalone AppKit event loop with isolated preferences.
let suite = "SnipKitTests." + UUID().uuidString
let prefs = UserDefaults(suiteName: suite)!
delegate.bindings = Shortcuts(defaults: prefs)
Timer.scheduledTimer(withTimeInterval:0.4,repeats:false) { _ in
delegate.settings.window.orderOut(nil)
func waitBriefly() {
    let end = Date(timeIntervalSinceNow:0.10)
    while Date() < end {
        if let e = app.nextEvent(matching:.any, until:end, inMode:.default, dequeue:true) { app.sendEvent(e) }
    }
}
func awaitFocus(_ window: NSWindow, line: Int = #line) {
    let deadline = Date(timeIntervalSinceNow:2)
    repeat { waitBriefly() } while !window.isKeyWindow && Date() < deadline
    assert(window.isKeyWindow, "line \(line) visible: \(window.isVisible) keyable: \(window.canBecomeKey) key window: \(String(describing: app.keyWindow)), active: \(app.isActive)")
}
func escape(_ window: NSWindow) {
    let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,
        context:nil,characters:"\u{1b}",charactersIgnoringModifiers:"\u{1b}",isARepeat:false,keyCode:UInt16(kVK_Escape))!
    app.postEvent(event, atStart:true)
    waitBriefly()
}
// Eraser hit testing must include curves and closed paths on pre-14 systems.
for tool in [Command.box, .oval, .line, .arrow] {
    let mark = Mark(tool:tool,color:.red,points:[.zero,CGPoint(x:100,y:100)])
    let hit = CGPoint(x:50,y:(tool == .oval || tool == .box) ? 0 : 50)
    assert(mark.contains(hit) && !mark.contains(CGPoint(x:150,y:150)))
}
let r = CGRect(x:104,y:214,width:360,height:180)
let screens = NSScreen.screens
let top = screens[0].frame.maxY
assert(CaptureTarget(frame:r).arguments(primaryTop:900) == ["-R104,506,360,180"])
for screen in screens {
    let rect = screen.frame
    assert(CaptureTarget.flip(CaptureTarget.flip(rect, primaryTop:top),primaryTop:top) == rect)
}
let ctx = CGContext(data:nil,width:720,height:360,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.setFillColor(NSColor.white.cgColor)
ctx.fill(CGRect(x:0,y:0,width:720,height:360))
let e = Editor(ctx.makeImage()!,frame:r)
delegate.editors.append(e)
e.show()
awaitFocus(e.window)
assert(e.window.styleMask.contains(.nonactivatingPanel) && e.window.animationBehavior == .none)
assert(e.window.frame == r && e.canvas.bounds.size == r.size)
func drag(_ editor: Editor) {
    let canvas = editor.canvas
    func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
        NSEvent.mouseEvent(with:type,location:CGPoint(x:x,y:y),modifierFlags:[],timestamp:0,
            windowNumber:editor.window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
    }
    canvas.mouseDown(with:mouse(.leftMouseDown,40,50))
    canvas.mouseDragged(with:mouse(.leftMouseDragged,64,60))
    canvas.mouseUp(with:mouse(.leftMouseUp,40,50))
}
assert(e.canvas.tool == nil && e.canvas.canMove)
drag(e)
assert(e.window.frame == r.offsetBy(dx:24,dy:10) && e.canvas.marks.isEmpty)
e.floating.buttons[.pen]!.performClick(nil)
assert(!e.canvas.canMove && e.canvas.tool == .pen)
drag(e)
assert(e.window.frame == r.offsetBy(dx:24,dy:10) && e.canvas.marks.count == 1)
e.undoMark()
e.floating.buttons[.pen]!.performClick(nil)
assert(e.canvas.canMove && !e.floating.options.isVisible)
e.window.setFrameOrigin(r.origin)
waitBriefly()
// Without show(), the window list is empty, simulating a bare desktop.
for screen in screens {
    let point = CGPoint(x:screen.frame.midX, y:screen.frame.midY)
    var result: CaptureTarget?
    let desktop = CaptureSelection(windowOnly:false) { result = $0 }
    desktop.begin(point)
    assert(desktop.target?.frame == screen.frame)
    desktop.end(point)
    waitBriefly()
    assert(result?.frame == screen.frame && result?.windowID == nil)
    assert(result?.arguments(primaryTop:top).first?.hasPrefix("-R") == true)
    let dragDesktop = CaptureSelection(windowOnly:false) { result = $0 }
    dragDesktop.begin(point)
    dragDesktop.end(CGPoint(x:point.x+80,y:point.y+50))
    waitBriefly()
    assert(result?.frame == CGRect(origin:point,size:CGSize(width:80,height:50)))
    let onlyWindow = CaptureSelection(windowOnly:true) { _ in }
    onlyWindow.move(point)
    assert(onlyWindow.target == nil)
}
let region = CaptureSelection(windowOnly:false) { value in assert(value?.frame == r) }
region.show()
region.begin(CGPoint(x:r.maxX,y:r.maxY))
region.end(r.origin)
waitBriefly()
let center = CGPoint(x:r.midX,y:r.midY)
for offset in [0, 2] {
    var clicked: CaptureTarget?
    let auto = CaptureSelection(windowOnly:false) { clicked = $0 }
    auto.show()
    auto.move(center)
    assert(auto.target?.windowID == CGWindowID(e.window.windowNumber))
    auto.begin(center)
    auto.end(CGPoint(x:center.x + CGFloat(offset), y:center.y))
    waitBriefly()
    assert(app.windows.contains { $0.level == .screenSaver && $0.isVisible })
    auto.dismiss()
    assert(clicked?.arguments(primaryTop:top) == ["-o", "-l", String(e.window.windowNumber)])
}
let backtrack = CaptureSelection(windowOnly:false) { assert($0 == nil) }
backtrack.show()
backtrack.begin(center)
backtrack.move(r.origin)
assert(backtrack.target?.windowID == nil)
backtrack.end(center)
waitBriefly()
let pick = CaptureSelection(windowOnly:true) { _ in }
pick.show()
pick.move(CGPoint(x:r.midX,y:r.midY))
let windowRect = pick.target!.frame
assert(abs(windowRect.minX-r.minX) <= 1 && abs(windowRect.maxX-r.maxX) <= 1 && windowRect.minY == r.minY && windowRect.height == r.height)
assert(pick.target?.windowID == CGWindowID(e.window.windowNumber), "expected \(e.window.windowNumber) frame \(e.window.frame) picked \(String(describing:pick.target))")
pick.cancel()
waitBriefly()
var didCancel = false
let cancel = CaptureSelection(windowOnly:false) { value in didCancel = value == nil }
cancel.show()
waitBriefly()
let panel = app.windows.first { $0.level == .screenSaver && $0.isVisible }!
escape(panel)
assert(didCancel && !panel.isVisible)
e.window.makeKeyAndOrderFront(nil)
e.canvas.style = DrawingStyle(prefs)
assert(e.canvas.width == 3 && e.canvas.ink == .red)
let button = NSButton()
button.tag = 2
e.floating.style(button)
button.tag = 7
e.floating.style(button)
let style = DrawingStyle(prefs)
assert(style.colorIndex == 4 && style.widthIndex == 2)
e.canvas.commit([Mark(tool:.box,color:e.canvas.ink,points:[CGPoint(x:50,y:20),CGPoint(x:128,y:91)],width:e.canvas.width)])
let first = e.canvas.output()!.representation(using:.png,properties:[:])!
let point = CGPoint(x:r.minX+80,y:r.minY+60)
final class TestWheel: NSEvent {
    var host: NSWindow!
    var pointer = CGPoint.zero
    var amount: CGFloat = 1
    override var window: NSWindow? { host }
    override var scrollingDeltaY: CGFloat { amount }
    override var locationInWindow: NSPoint { host.convertPoint(fromScreen:pointer) }
    override var momentumPhase: NSEvent.Phase { [] }
    override var hasPreciseScrollingDeltas: Bool { false }
}
let wheel = TestWheel()
wheel.host = e.window
wheel.pointer = point
e.canvas.scrollWheel(with:wheel)
assert(e.window.frame == CGRect(x:96,y:208,width:396,height:198),"\(e.window.frame)")
assert(e.canvas.imagePoint(CGPoint(x:88,y:66)) == CGPoint(x:80,y:60))
let id = e.window.windowNumber
let clipboard = NSPasteboard.general.changeCount
e.floating.buttons[.pin]!.performClick(nil)
waitBriefly()
assert(e.pinned && e.window.level == .floating && e.window.isVisible)
assert(e.window.windowNumber == id && e.window.frame.width == 396)
assert(!e.floating.bar.isVisible && !e.floating.options.isVisible)
assert(clipboard == NSPasteboard.general.changeCount)
wheel.amount = -1
e.canvas.scrollWheel(with:wheel)
assert(e.window.frame == r)
drag(e)
assert(e.window.frame == r.offsetBy(dx:24,dy:10))
e.zoom(steps:2,at:point)
let moved = e.window.frame
e.show()
awaitFocus(e.window)
assert(!e.pinned && e.window.level == .normal && e.window.frame == moved)
assert(e.canvas.output()!.representation(using:.png,properties:[:])! == first)
assert(e.canvas.width == 6 && e.canvas.ink == .systemBlue)
assert(e.floating.bar.isVisible && e.window.isKeyWindow)
escape(e.window)
assert(!e.window.isVisible)
let pinTest = Editor(ctx.makeImage()!,frame:r)
delegate.editors.append(pinTest)
pinTest.show()
pinTest.stick()
awaitFocus(pinTest.window)
escape(pinTest.window)
assert(!pinTest.window.isVisible)
for screen in screens {
    let full = Editor(ctx.makeImage()!,frame:screen.frame)
    assert(full.window.frame == screen.frame, "full \(full.window.frame) != \(screen.frame)")
    full.dismiss()
}
print("PASS move/draw/move + selection + window + coordinates, style, zoom + export, single pin + clipboard, Esc")
prefs.removePersistentDomain(forName:suite)
exit(0)
}
app.run()
