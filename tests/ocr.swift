// Pass an optional screenshot path to test with a real local sample.
import AVFoundation
let suite = "SnipKitOCRTest." + UUID().uuidString
let prefs = UserDefaults(suiteName: suite)!
delegate.bindings = Shortcuts(defaults: prefs)
let board = NSPasteboard.withUniqueName()
func waitFor(_ description: String, _ condition: () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: 40)
    while !condition() && Date() < deadline {
        if let event = app.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.05),
                                     inMode: .default, dequeue: true) { app.sendEvent(event) }
    }
    precondition(condition(), description)
}
func key(_ w:NSWindow, _ code: Int, _ letter: String, _ flags: NSEvent.ModifierFlags) {
    let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,timestamp:0,
        windowNumber:w.windowNumber,context:nil,characters:letter,charactersIgnoringModifiers:letter,isARepeat:false,keyCode:UInt16(code))!
    app.postEvent(event,atStart:true)
}
func fixture() -> CGImage {
    let context = CGContext(data:nil,width:720,height:180,bitsPerComponent:8,bytesPerRow:0,
        space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(NSColor.white.cgColor)
    context.fill(CGRect(x:0,y:0,width:720,height:180))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext:context,flipped:false)
    ("截图识字 SnipKit 123" as NSString).draw(at:CGPoint(x:30,y:50),withAttributes:[.font:NSFont.systemFont(ofSize:46),.foregroundColor:NSColor.black])
    NSGraphicsContext.restoreGraphicsState()
    return context.makeImage()!
}
Timer.scheduledTimer(withTimeInterval:0.3,repeats:false) { _ in
    delegate.settings.window.orderOut(nil)
    let sample = CommandLine.arguments.count > 1
    let image = sample ? NSImage(contentsOfFile:CommandLine.arguments[1])!.cgImage(forProposedRect:nil,context:nil,hints:nil)! : fixture()
    let frame = CGRect(x:100,y:202,width:image.width/2,height:image.height/2)
    let e = Editor(image,frame:frame,clipboard:board)
    delegate.editors.append(e)
    e.show()
    assert(e.floating.buttons[.copy] == nil && e.floating.buttons[.done] != nil)
    delegate.busy = true
    let start = Date()
    e.floating.buttons[.recognize]!.performClick(nil)
    let reader = e.reader!
    assert(reader.window.isVisible && reader.window.level.rawValue > e.window.level.rawValue)
    waitFor("read failed"){reader.reading.ready}
    let text = reader.reading.text
    print("recognition",Date().timeIntervalSince(start),"s",text.components(separatedBy:"\n").count,"lines",reader.reading.info)
    assert(sample ? !text.isEmpty : text.contains("截图") && text.lowercased().contains("snip"))
    if sample { print("Recognized expected sample phrase:",text.contains("直接拖动图片")) }
    assert(board.string(forType:.string) == text)
    assert(delegate.busy)
    delegate.busy = false
    key(reader.window,kVK_Escape,"\u{1b}",[])
    waitFor("reader Esc"){ !reader.window.isVisible }
    assert(e.window.isVisible)
    e.floating.buttons[.recognize]!.performClick(nil)
    assert(reader.reading.ready && reader.window.isVisible)
    reader.window.close()
    e.show()
    waitFor("editor focus"){ e.window.isKeyWindow }
    key(e.window,kVK_ANSI_C,"c",[.command])
    waitFor("copy image"){ NSImage(pasteboard:board) != nil }
    assert(e.window.isVisible)
    e.floating.buttons[.done]!.performClick(nil)
    assert(!e.window.isVisible && NSImage(pasteboard:board) != nil)
    let second = Editor(fixture(),frame:frame,clipboard:board)
    delegate.editors.append(second)
    second.show()
    second.floating.buttons[.recognize]!.performClick(nil)
    board.clearContents()
    board.setString("newer",forType:.string)
    let secondReader = second.reader!
    waitFor("second OCR"){secondReader.reading.ready}
    assert(board.string(forType:.string) == "newer" && secondReader.reading.info.contains("新内容"))
    secondReader.reading.copyText()
    assert(board.string(forType:.string) == secondReader.reading.text)
    second.dismiss()
    let other = Editor(fixture(),frame:frame,clipboard:board)
    delegate.editors.append(other)
    other.show()
    other.floating.buttons[.recognize]!.performClick(nil)
    let before = board.changeCount
    other.reader?.window.close()
    let end = Date(timeIntervalSinceNow:0.5)
    waitFor("drain"){ Date() >= end }
    assert(before == board.changeCount)
    other.dismiss()
    let tiny = Editor(fixture(),frame:CGRect(x:120,y:200,width:30,height:80),clipboard:board)
    for _ in 0..<24 { tiny.zoom(steps:-1,at:tiny.window.frame.origin) }
    let small = tiny.window.frame.size
    for _ in 0..<24 { tiny.zoom(steps:1,at:tiny.window.frame.origin) }
    print("tiny zoom",small,"=>",tiny.window.frame.size)
    assert(tiny.window.frame == CGRect(x:120,y:200,width:30,height:80))
    let tinyAnchor = CGPoint(x:134,y:210)
    for _ in 0..<18 { tiny.zoom(steps:0.05,at:tinyAnchor) }
    assert(tiny.window.frame.height > 80)
    for _ in 0..<18 { tiny.zoom(steps:-0.05,at:tinyAnchor) }
    assert(tiny.window.frame == CGRect(x:120,y:200,width:30,height:80))
    tiny.dismiss()
    delegate.busy = true
    delegate.recognize(fixture(), board:board)
    assert(!delegate.busy)
    board.clearContents()
    board.setString("user copy",forType:.string)
    waitFor("quick OCR") { delegate.status.button?.toolTip == "剪贴板已改变" }
    assert(board.string(forType:.string) == "user copy")
    delegate.recognize(fixture(), board:board)
    waitFor("quick copy") { board.string(forType:.string)?.contains("截图") == true }
    let bindings = delegate.bindings
    assert(bindings.set(.save,bindings.values[.copy]) != nil)
    assert(bindings.values[.save]?.key == UInt32(kVK_ANSI_S))
    assert(bindings.set(.save,nil) == nil && Command.save.initial(prefs) == nil)
    let fallback = Reading(clipboard:board)
    fallback.ready = true
    fallback.text = "Hello world"
    fallback.start(.translate)
    assert(fallback.translating && !fallback.speaking)
    let voice = AVSpeechSynthesisVoice(language:"en-US")!
    let line = AVSpeechUtterance(string:"Hello world")
    line.voice = voice
    let synth = AVSpeechSynthesizer()
    let signal = DispatchSemaphore(value:0)
    synth.write(line) { buffer in if let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 { signal.signal() } }
    var receivedAudio = false
    waitFor("speech synthesis") {
        if !receivedAudio { receivedAudio = signal.wait(timeout:.now()) == .success }
        return receivedAudio
    }
    withExtendedLifetime(synth) {}
    print("PASS OCR, auto-copy, clipboard protection, close, Cmd+C, done, audio synthesis")
    board.releaseGlobally()
    prefs.removePersistentDomain(forName:suite)
    exit(0)
}
app.run()
