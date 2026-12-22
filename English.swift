import AppKit
import SwiftUI
import Translation
import AVFoundation
import Vision

func extractText(_ image: CGImage, englishFirst: Bool = false, completion: @escaping (String?) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async {
        func recognize(revision: Int) -> String? {
            let request = VNRecognizeTextRequest()
            request.revision = revision
            request.recognitionLevel = englishFirst ? .fast : .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = englishFirst ? ["en-US"] : ["zh-Hans", "en-US"]
            do {
                try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
                return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                    .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            } catch { return nil }
        }
        // Revision 2 supports Chinese in accurate mode with lower first-use latency.
        let current = VNRecognizeTextRequest.defaultRevision
        let preferred = englishFirst ? current : VNRecognizeTextRequestRevision2
        var result = recognize(revision: preferred)
        if preferred != current && result == nil {
            result = recognize(revision: current)
        }
        let output = result
        DispatchQueue.main.async { completion(output) }
    }
}

final class Reading: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var text = "正在识别原图…"
    @Published var ready = false
    @Published var speaking = false
    @Published var translating = false
    @Published var info = ""
    let speaker = AVSpeechSynthesizer()
    let clipboard: NSPasteboard
    func copyText(ifUnchanged count: Int? = nil) {
        guard ready else { return }
        if let count, clipboard.changeCount != count {
            info = "剪贴板已有新内容。需要时请点「复制原文」。"
            return
        }
        clipboard.clearContents()
        info = clipboard.setString(text, forType: .string) ? "文字已复制，可直接粘贴" : "复制失败，请点「复制原文」重试。"
    }
    init(clipboard: NSPasteboard) {
        self.clipboard = clipboard
        super.init()
        speaker.delegate = self
    }
    func start(_ command: Command) {
        guard ready else { return }
        if command == .translate {
            if #available(macOS 14.4, *) { translating = true }
            else { info = "系统翻译需要 macOS 14.4 或更高版本，可复制原文后翻译。" }
            return
        }
        guard command == .speak else { return }
        if speaking { stop(); return }
        guard let voice = AVSpeechSynthesisVoice(language: "en-US") else { info = "请先在系统设置中安装英语语音。"; return }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = 0.46
        speaking = true
        speaker.speak(utterance)
    }
    func stop() {
        speaker.stopSpeaking(at: .immediate)
        speaking = false
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in self?.speaking = false }
    }
}

struct ReadingView: View {
    @ObservedObject var reading: Reading
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScrollView {
                Text(reading.text).textSelection(.enabled)
                    .font(.system(size: 16)).lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !reading.info.isEmpty { Text(reading.info).foregroundStyle(.secondary) }
            HStack {
                if #available(macOS 14.4, *) {
                    Button { reading.start(.translate) } label: { Label("翻译", systemImage: "character.bubble") }
                        .translationPresentation(isPresented: $reading.translating, text: reading.text)
                }
                Button { reading.start(.speak) } label: {
                    Label(reading.speaking ? "停止朗读" : "英文朗读", systemImage: reading.speaking ? "stop.fill" : "speaker.wave.2")
                }
                Spacer()
                Button("复制原文") { reading.copyText() }
            }.disabled(!reading.ready)
        }.padding(18).frame(minWidth: 380, minHeight: 180)
    }
}

final class ReaderWindow: NSObject, NSWindowDelegate {
    let reading: Reading
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 320),
                          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    private var generation = 0
    private var recognizing = false
    private var englishOnly = false
    private var pasteboardVersion: Int?
    private var pending: Command?
    init(clipboard: NSPasteboard) {
        reading = Reading(clipboard: clipboard)
        super.init()
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: ShotWindow.editingLevel.rawValue + 1)
        window.title = "原图文字 · 翻译与朗读"
        window.delegate = self
        window.contentView = NSHostingView(rootView: ReadingView(reading: reading))
        window.center()
    }
    func open(_ command: Command, image: CGImage) {
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }), !window.isVisible {
            let area = screen.visibleFrame
            window.setFrameOrigin(NSPoint(x: area.midX-window.frame.width/2, y: area.midY-window.frame.height/2))
        }
        window.makeKeyAndOrderFront(nil)
        window.title = command == .recognize ? "识别原图文字" : "原图文字 · 翻译与朗读"
        let english = command != .recognize
        pending = command
        pasteboardVersion = english ? nil : reading.clipboard.changeCount
        if englishOnly == english {
            if reading.ready { performPendingAction(); return }
            if recognizing { return }
        }
        generation += 1
        let requestID = generation
        englishOnly = english
        reading.stop()
        reading.translating = false
        reading.ready = false
        reading.info = ""
        reading.text = "正在识别原图…"
        recognizing = true
        extractText(image, englishFirst: english) { [weak self] text in
            guard let self, self.generation == requestID else { return }
            self.recognizing = false
            guard let text else { self.reading.text = "识别失败，请重新点击工具条上的识字按钮。"; return }
            guard !text.isEmpty else { self.reading.text = "未识别到文字，请重新框选清晰的文字。"; return }
            self.reading.text = text
            self.reading.ready = true
            self.performPendingAction()
        }
    }
    private func performPendingAction() {
        guard let action = pending, window.isVisible else { return }
        pending = nil
        if action == .recognize {
            reading.copyText(ifUnchanged: pasteboardVersion)
        } else {
            reading.start(action)
        }
    }
    func windowWillClose(_ notification: Notification) {
        generation += 1
        recognizing = false
        pending = nil
        pasteboardVersion = nil
        reading.translating = false
        reading.stop()
    }
}
