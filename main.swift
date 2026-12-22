import AppKit
import Carbon

let applicationName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
    ?? ProcessInfo.processInfo.processName

final class CaptureOCR: NSObject, NSApplicationDelegate {
    var status: NSStatusItem!
    var busy = false
    private var captureID = 0
    var selection: CaptureSelection?
    lazy var bindings = Shortcuts()
    lazy var settings = ShortcutSettings(bindings)
    var items = [Command: NSMenuItem]()
    var editors = [Editor]()
    var handler: EventHandlerRef?
    var monitor: Any?
    func applicationDidFinishLaunching(_ notification: Notification) {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.image = menuIcon()
        status.button?.imagePosition = .imageOnly
        status.button?.toolTip = applicationName
        status.button?.title = ""
        settings.changed = { [weak self] in self?.updateMenu() }
        settings.run = { [weak self] command in self?.performCapture(command) }
        let menu = NSMenu()
        for command in Command.groups[0] {
            let item = menu.addItem(withTitle: command.title, action: #selector(menuCapture), keyEquivalent: "")
            item.tag = command.rawValue
            item.target = self
            items[command] = item
        }
        updateMenu()
        menu.addItem(.separator())
        let permission = menu.addItem(withTitle: "检查录屏权限…", action: #selector(checkPermission), keyEquivalent: "")
        permission.target = self
        let settingsItem = NSMenuItem(title: "打开设置…", action: #selector(showSettings), keyEquivalent: "")
        settingsItem.target = self; menu.addItem(settingsItem); menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出 " + applicationName, action: #selector(quit), keyEquivalent: "q")
        quit.target = self; menu.addItem(quit); status.menu = menu
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, ptr in
            guard let ptr = ptr else { return noErr }
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr, id.signature == 0x4f435254 else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<CaptureOCR>.fromOpaque(ptr).takeUnretainedValue()
            if let command = Command(rawValue: Int(id.id)) { owner.hotKeyPressed(command) }
            return noErr
        }, 1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &handler)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKey(event) == true ? nil : event
        }
        showSettings()
    }
    func handleKey(_ event: NSEvent) -> Bool {
        if settings.recording != nil && event.window === settings.window {
            settings.keyDown(event)
            return true
        }
        if event.keyCode == kVK_Escape, let window = event.window, window.isKeyWindow,
           editors.contains(where: { $0.reader?.window === window }) {
            window.close()
            return true
        }
        guard let editor = editors.first(where: { $0.window === event.window && $0.window.isKeyWindow }),
              event.window?.attachedSheet == nil else { return false }
        if editor.canvas.typing {
            if (event.window?.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
            if event.keyCode == kVK_Escape { editor.canvas.finishText(cancel:true); return true }
            if !event.modifierFlags.contains(.command) || ["a","c","v","x","z"].contains(event.charactersIgnoringModifiers?.lowercased() ?? "") { return false }
        }
        if event.keyCode == kVK_Escape { editor.dismiss(); return true }
        if editor.pinned { return false }
        guard let key = Shortcut.from(event),
              let command = Command.allCases.first(where: { !$0.global && bindings.values[$0]?.matches(key) == true }) else { return false }
        if !event.isARepeat { editor.execute(command) }
        return true
    }
    func hotKeyPressed(_ command: Command) {
        guard let key = bindings.values[command], !bindings.unavailable(command) else { return }
        if settings.recording != nil { settings.assign(key) }
        else { performCapture(command) }
    }
    func updateMenu() {
        for (command, item) in items {
            item.title = command.title
            if let key = bindings.values[command], !bindings.unavailable(command) { item.title += "    " + key.name }
        }
    }
    @objc func menuCapture(_ sender: NSMenuItem) {
        if let command = Command(rawValue: sender.tag) { performCapture(command) }
    }
    @objc func showSettings() {
        NSApp.activate(ignoringOtherApps: true)
        let granted = CGPreflightScreenCaptureAccess()
        settings.window.title = applicationName + (granted ? " · 设置" : " · 设置 · 请检查录屏权限")
        settings.window.makeKeyAndOrderFront(nil)
    }
    @objc func quit() { NSApp.terminate(nil) }
    func performCapture(_ command: Command) {
        settings.cancel()
        guard !busy, command.global, let main = NSScreen.screens.first else { return }
        captureID += 1
        busy = true
        settings.window.orderOut(nil)
        if command == .ocr {
            capture(["-i"], frame: nil)
        } else if command == .full {
            capture(["-m", "-T", "1"], frame: main.frame)
        } else {
            selection = CaptureSelection(windowOnly: command == .window) { [weak self] target in
                guard let self else { return }
                guard let target else { self.finish("已取消"); return }
                self.capture(target.arguments(primaryTop: main.frame.maxY), frame: target.frame)
            }
            selection?.show()
        }
    }
    func capture(_ mode: [String], frame: CGRect?) {
        status.button?.toolTip = "截图中…"
        let initial = NSPasteboard.general.changeCount
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = mode + ["-c", "-x"]
        process.terminationHandler = { [weak self] p in
            DispatchQueue.main.async { self?.captureFinished(code: p.terminationStatus, initial: initial, frame: frame) }
        }
        do { try process.run() } catch { finish("截图启动失败") }
    }
    func captureFinished(code: Int32, initial: Int, frame: CGRect?) {
        let board = NSPasteboard.general
        guard code == 0, board.changeCount != initial, let image = NSImage(pasteboard: board), let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            finish("已取消或截图失败")
            if !CGPreflightScreenCaptureAccess() { promptForCapturePermission() }
            return
        }
        if let frame {
            let editor = Editor(cg, frame: frame)
            editors.append(editor)
            editor.onClose = { [weak self] closed in self?.editors.removeAll { $0 === closed } }
            editor.show()
            finish("已复制截图")
            return
        }
        recognize(cg)
    }
    @objc func checkPermission() {
        if CGPreflightScreenCaptureAccess() {
            let dialog = NSAlert()
            dialog.messageText = "SnipKit 已有录屏权限"
            dialog.informativeText = Bundle.main.bundlePath
            NSApp.activate(ignoringOtherApps: true)
            dialog.runModal()
        } else {
            promptForCapturePermission()
        }
    }
    func promptForCapturePermission() {
        let dialog = NSAlert()
        dialog.messageText = "请允许 SnipKit 录屏"
        dialog.informativeText = "在系统设置的「录屏与系统录音」中开启 SnipKit。如果已开启但升级后无法截图，请移除旧条目，重新添加当前应用并重启。"
        dialog.addButton(withTitle: "打开系统设置")
        dialog.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        if dialog.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
    }
    func recognize(_ cg: CGImage, board: NSPasteboard = .general) {
        // Release the selector immediately. A late OCR result must not overwrite a new capture.
        busy = false
        let id = captureID
        let captured = board.changeCount
        status.button?.toolTip = "识别中…"
        extractText(cg) { result in
            guard id == self.captureID else { return }
            guard let result else { self.finish("识别失败"); return }
            guard board.changeCount == captured else { self.finish("剪贴板已改变"); return }
            guard !result.isEmpty else { self.finish("未识别到文字"); return }
            board.clearContents()
            self.finish(board.setString(result, forType: .string) ? "文字已复制 ✓" : "复制失败")
        }
    }
    func finish(_ message: String) {
        selection?.dismiss()
        selection = nil
        busy = false; status.button?.toolTip = message
        let id = captureID
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            if self.captureID == id && !self.busy { self.status.button?.toolTip = applicationName }
        }
    }
}
let app = NSApplication.shared
let delegate = CaptureOCR()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
