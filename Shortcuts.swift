import AppKit
import Carbon

enum Command: Int, CaseIterable {
    case ocr = 2, region, window, full
    case pin, save, copy, recognize, undo, redo
    case pen, box, arrow, text, oval, line, highlight, mosaic, eraser, done, translate, speak

    static let groups: [[Command]] = [
        [.ocr, .region, .window, .full],
        [.pin, .save, .copy, .recognize, .translate, .speak, .undo, .redo, .done],
        [.box, .oval, .line, .arrow, .pen, .highlight, .mosaic, .text, .eraser]
    ]
    var global: Bool { Self.groups[0].contains(self) }
    var title: String {
        switch self {
        case .ocr: return "截图识字"
        case .region: return "区域截图"
        case .window: return "窗口截图"
        case .full: return "全屏截图"
        case .pin: return "置顶贴图"
        case .save: return "保存图片"
        case .copy: return "复制图片"
        case .recognize: return "识别原图文字"
        case .undo: return "撤销"
        case .redo: return "重做"
        case .translate: return "英文翻译"
        case .speak: return "英文朗读"
        case .done: return "完成并复制"
        case .oval: return "椭圆"
        case .line: return "直线"
        case .highlight: return "荧光笔"
        case .mosaic: return "马赛克"
        case .eraser: return "橡皮擦"
        case .pen: return "画笔"
        case .box: return "矩形"
        case .arrow: return "箭头"
        case .text: return "文字"
        }
    }
    var preference: String { "shortcut.\(self)" }
    func initial(_ defaults: UserDefaults) -> Shortcut? {
        // An empty dictionary explicitly disables a default or a legacy shortcut.
        if let stored = defaults.dictionary(forKey: preference) {
            guard let code = stored["key"] as? UInt32, let mods = stored["mods"] as? UInt32,
                  let name = stored["name"] as? String else { return nil }
            return Shortcut(key: code, mods: mods, name: name)
        }
        let captureMods = UInt32(controlKey | optionKey)
        switch self {
        case .ocr:
            if let code = defaults.object(forKey: "hotkeyCode") as? UInt32,
               let mods = defaults.object(forKey: "hotkeyMods") as? UInt32,
               let name = defaults.string(forKey: "hotkeyLabel") {
                return Shortcut(key: code, mods: mods, name: name)
            }
            return Shortcut(key: UInt32(kVK_ANSI_O), mods: captureMods, name: "⌃ ⌥ O")
        case .region: return Shortcut(key: UInt32(kVK_ANSI_S), mods: captureMods, name: "⌃ ⌥ S")
        case .pin: return Shortcut(key: UInt32(kVK_ANSI_P), mods: UInt32(cmdKey), name: "⌘ P")
        case .save: return Shortcut(key: UInt32(kVK_ANSI_S), mods: UInt32(cmdKey), name: "⌘ S")
        case .copy: return Shortcut(key: UInt32(kVK_ANSI_C), mods: UInt32(cmdKey), name: "⌘ C")
        case .undo: return Shortcut(key: UInt32(kVK_ANSI_Z), mods: UInt32(cmdKey), name: "⌘ Z")
        case .redo: return Shortcut(key: UInt32(kVK_ANSI_Z), mods: UInt32(cmdKey | shiftKey), name: "⇧ ⌘ Z")
        default: return nil
        }
    }
}

struct Shortcut {
    let key: UInt32
    let mods: UInt32
    let name: String
    func matches(_ other: Shortcut) -> Bool { key == other.key && mods == other.mods }

    static func from(_ event: NSEvent) -> Shortcut? {
        let f = event.modifierFlags
        var mods: UInt32 = 0
        var label = ""
        if f.contains(.control) { mods |= UInt32(controlKey); label += "⌃ " }
        if f.contains(.option) { mods |= UInt32(optionKey); label += "⌥ " }
        if f.contains(.shift) { mods |= UInt32(shiftKey); label += "⇧ " }
        if f.contains(.command) { mods |= UInt32(cmdKey); label += "⌘ " }
        let functions = [kVK_F1,kVK_F2,kVK_F3,kVK_F4,kVK_F5,kVK_F6,kVK_F7,kVK_F8,kVK_F9,kVK_F10,kVK_F11,kVK_F12,kVK_F13,kVK_F14,kVK_F15,kVK_F16,kVK_F17,kVK_F18,kVK_F19,kVK_F20]
        if let index = functions.firstIndex(of: Int(event.keyCode)) {
            label += "F\(index + 1)"
        } else {
            guard mods != 0, let key = event.charactersIgnoringModifiers, !key.isEmpty,
                  key.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && $0.value < 0xf700 }) else { return nil }
            label += key == " " ? "空格" : key.uppercased()
        }
        return Shortcut(key: UInt32(event.keyCode), mods: mods, name: label)
    }
}

final class Shortcuts {
    private let defaults: UserDefaults
    private var registrations: [Command: EventHotKeyRef] = [:]
    private(set) var values: [Command: Shortcut] = [:]
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Give explicit choices priority over factory defaults on subsequent launches.
        let explicit = Command.allCases.filter { defaults.object(forKey: $0.preference) != nil }
        for command in explicit + Command.allCases.filter({ !explicit.contains($0) }) {
            guard let shortcut = command.initial(defaults) else { continue }
            values[command] = shortcut
            if command.global { registrations[command] = register(command, shortcut) }
        }
    }
    deinit { for ref in registrations.values { UnregisterEventHotKey(ref) } }
    private func register(_ command: Command, _ shortcut: Shortcut) -> EventHotKeyRef? {
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: 0x4f435254, id: UInt32(command.rawValue))
        guard RegisterEventHotKey(shortcut.key, shortcut.mods, id, GetApplicationEventTarget(), 0, &ref) == noErr else { return nil }
        return ref
    }
    func unavailable(_ command: Command) -> Bool {
        command.global && values[command] != nil && registrations[command] == nil
    }
    func set(_ command: Command, _ shortcut: Shortcut?) -> String? {
        var replacement: EventHotKeyRef?
        if let shortcut {
            if values[command]?.matches(shortcut) == true && !unavailable(command) { return nil }
            if let other = Command.allCases.first(where: { $0 != command && values[$0]?.matches(shortcut) == true }) {
                return "「\(other.title)」已使用这个快捷键。请换一个，或先清除原绑定。"
            }
            if command.global {
                replacement = register(command, shortcut)
                guard replacement != nil else { return "系统或其他应用已占用这个快捷键，请换一个。" }
            }
        }
        if let old = registrations[command], UnregisterEventHotKey(old) != noErr {
            if let replacement { UnregisterEventHotKey(replacement) }
            return "快捷键未能解除，请重试。"
        }
        registrations[command] = replacement
        values[command] = shortcut
        var stored: [String: Any] = [:]
        if let shortcut { stored = ["key": shortcut.key, "mods": shortcut.mods, "name": shortcut.name] }
        defaults.set(stored, forKey: command.preference)
        return nil
    }
}

final class ShortcutSettings: NSObject, NSWindowDelegate {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 506, height: 452),
                          styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
    let bindings: Shortcuts
    let tabs = NSSegmentedControl(labels: ["截图与识字", "编辑与贴图", "标注工具"], trackingMode: .selectOne, target: nil, action: nil)
    let hint = NSTextField(labelWithString: "")
    let rows = NSBox()
    private(set) var recording: Command?
    var changed: (() -> Void)?
    var run: ((Command) -> Void)?

    init(_ bindings: Shortcuts) {
        self.bindings = bindings
        super.init()
        window.title = applicationName + " · 设置"
        window.center()
        window.isReleasedWhenClosed = false
        window.delegate = self
        let root = window.contentView!
        let title = NSTextField(labelWithString: "快捷键")
        title.font = .boldSystemFont(ofSize: 22)
        title.frame = NSRect(x: 24, y: 395, width: 110, height: 32)
        title.autoresizingMask = [.minYMargin]
        root.addSubview(title)
        tabs.target = self
        tabs.action = #selector(switchGroup)
        tabs.selectedSegment = 0
        tabs.frame = NSRect(x: 162, y: 397, width: 322, height: 30)
        tabs.autoresizingMask = [.minYMargin]
        root.addSubview(tabs)
        let help = NSTextField(labelWithString: "点击快捷键录入新组合，按 Esc 取消。清除后仍可使用按钮。")
        help.textColor = .secondaryLabelColor
        help.frame = NSRect(x: 24, y: 364, width: 460, height: 22)
        help.autoresizingMask = [.minYMargin]
        root.addSubview(help)
        rows.boxType = .custom
        rows.cornerRadius = 12
        rows.borderWidth = 1
        rows.borderColor = .separatorColor
        rows.fillColor = .controlBackgroundColor
        rows.contentViewMargins = .zero
        rows.titlePosition = .noTitle
        root.addSubview(rows)
        hint.font = .systemFont(ofSize: 12)
        root.addSubview(hint)
        refresh()
    }
    func windowDidResignKey(_ notification: Notification) { cancel() }
    func windowWillClose(_ notification: Notification) { cancel() }
    func cancel() { if recording != nil { recording = nil; refresh() } }
    @objc func switchGroup() { recording = nil; refresh() }
    @objc func record(_ sender: NSButton) {
        let command = Command(rawValue: sender.tag)
        recording = recording == command ? nil : command
        refresh()
    }
    @objc func clear(_ sender: NSButton) {
        guard let command = Command(rawValue: sender.tag) else { return }
        recording = command
        assign(nil)
    }
    @objc func launch(_ sender: NSButton) {
        cancel()
        if let command = Command(rawValue: sender.tag) { run?(command) }
    }
    func assign(_ shortcut: Shortcut?) {
        guard let command = recording else { return }
        if let error = bindings.set(command, shortcut) { warn(error); return }
        recording = nil
        refresh()
        changed?()
    }
    func warn(_ message: String) {
        hint.stringValue = message
        hint.textColor = .systemRed
    }
    func keyDown(_ event: NSEvent) {
        guard !event.isARepeat else { return }
        switch Int(event.keyCode) {
        case kVK_Escape: cancel()
        case kVK_Delete, kVK_ForwardDelete: assign(nil)
        default:
            guard let shortcut = Shortcut.from(event) else { warn("请按修饰键和字母、数字等按键，或使用 F1 至 F20。"); return }
            assign(shortcut)
        }
    }
    func refresh() {
        let commands = Command.groups[tabs.selectedSegment]
        let step = commands.count > 7 ? 41 : 49
        let height = CGFloat(commands.count * step + 2)
        let delta = 296 - height
        if window.contentView?.bounds.height != 452 - delta {
            let oldFrame = window.frame
            window.setContentSize(NSSize(width: 506, height: 452 - delta))
            window.setFrameOrigin(NSPoint(x: oldFrame.minX, y: oldFrame.maxY - window.frame.height))
        }
        rows.frame = NSRect(x: 22, y: 56, width: 462, height: height)
        hint.frame = NSRect(x: 24, y: 17, width: 466, height: 22)
        hint.textColor = .secondaryLabelColor
        hint.stringValue = recording != nil ? "按下组合键即可保存，按 Delete 清除，按 Esc 取消。" :
            (tabs.selectedSegment == 0 ? "全局生效 · 全屏截图仅截取主显示器。" : "仅在截图编辑窗口内生效。")
        let container = rows.contentView!
        container.subviews.forEach { $0.removeFromSuperview() }
        for (index, command) in commands.enumerated() {
            let y = CGFloat((commands.count - index - 1) * step + (step - 49)/2)
            if index > 0 {
                let line = NSBox(frame: NSRect(x: 14, y: y+CGFloat((step+49)/2)-1, width: 432, height: 1))
                line.boxType = .separator
                container.addSubview(line)
            }
            let label = NSTextField(labelWithString: command.title)
            label.frame = NSRect(x: 16, y: y+14, width: 120, height: 21)
            container.addSubview(label)
            func button(_ title: String, _ x: CGFloat, _ width: CGFloat, _ action: Selector) -> NSButton {
                let b = NSButton(title: title, target: self, action: action)
                b.tag = command.rawValue
                b.frame = NSRect(x: x, y: y+9, width: width, height: 31)
                b.setAccessibilityLabel(command.title + " " + title)
                container.addSubview(b)
                return b
            }
            let current = bindings.values[command]
            let active = recording == command
            let name = (current?.name ?? "未设置") + (bindings.unavailable(command) ? " · 不可用" : "")
            let key = button(active ? "请按快捷键…" : name, command.global ? 134 : 201, 176, #selector(record))
            if active { key.bezelColor = .controlAccentColor }
            else if bindings.unavailable(command) { key.contentTintColor = .systemRed }
            button("清除", command.global ? 315 : 382, 64, #selector(clear)).isEnabled = current != nil
            if command.global { _ = button("开始", 382, 64, #selector(launch)) }
        }
    }
}
