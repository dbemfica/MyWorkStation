import AppKit
import AVFoundation
import Observation
import Domain

@MainActor
protocol ConversationSpeech: AnyObject {
    func speak(_ text: String, completion: @escaping @MainActor () -> Void) -> Bool
    func stop()
}

/// Resultado do agente copiado para colar no compositor ou em outro app.
enum CopiedItem: Equatable {
    case file(URL)
    /// Imagem sem arquivo no disco.
    case image(Data)

    @discardableResult
    func write(to pasteboard: NSPasteboard) -> Bool {
        switch self {
        case .file(let url):
            pasteboard.clearContents()
            return pasteboard.writeObjects([url as NSURL])
        case .image(let data):
            // O compositor e a maioria dos apps leem PNG; a prévia pode ser JPEG ou WebP.
            guard let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) else { return false }
            pasteboard.clearContents()
            return pasteboard.setData(png, forType: .png)
        }
    }
}

@MainActor
@Observable
final class ConversationActions {
    private let writeText: (String) -> Bool
    private let writeItem: (CopiedItem) -> Bool
    private let speech: any ConversationSpeech
    private var playbackID: UUID?
    private(set) var speakingMessage: UUID?

    init(copy: @escaping (String) -> Bool, copyItem: @escaping (CopiedItem) -> Bool = { _ in false }, speech: any ConversationSpeech) {
        self.writeText = copy
        self.writeItem = copyItem
        self.speech = speech
    }

    static func make(simulated: Bool) -> ConversationActions {
        if simulated {
            return ConversationActions(copy: { _ in true }, copyItem: { _ in true }, speech: SilentConversationSpeech())
        }
        return ConversationActions(copy: { text in
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            return pasteboard.setString(text, forType: .string)
        }, copyItem: { $0.write(to: .general) }, speech: LocalConversationSpeech())
    }

    func copy(_ message: Message) -> UIText {
        writeText(message.text) ? UIText(.appCopied) : UIText(.appCouldntCopyTheMessage)
    }

    func copyCode(_ code: String) -> UIText {
        writeText(code) ? UIText(.appCodeCopied) : UIText(.appCouldntCopyTheCode)
    }

    /// Comando, entrada ou saída de uma ação, por inteiro.
    func copyText(_ text: String) -> UIText {
        writeText(text) ? UIText(.appCopied) : UIText(.appCouldntCopy)
    }

    func copyFile(_ url: URL) -> UIText {
        writeItem(.file(url)) ? UIText(.appFileCopied) : UIText(.appCouldntCopyTheFile)
    }

    func copyImage(_ item: CopiedItem) -> UIText {
        writeItem(item) ? UIText(.appImageCopied) : UIText(.appCouldntCopyTheImage)
    }

    func canSpeak(_ message: Message) -> Bool {
        message.role == .agent && !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func toggleSpeech(_ message: Message) -> UIText? {
        guard canSpeak(message) else { return nil }
        let stopOnly = speakingMessage == message.id
        stop()
        guard !stopOnly else { return nil }
        let id = UUID()
        playbackID = id
        speakingMessage = message.id
        if speech.speak(message.text, completion: { [weak self] in self?.finish(id) }) { return nil }
        finish(id)
        return UIText(.appNoLocalPortugueseVoiceIsAvailable)
    }

    func stop() {
        guard let id = playbackID else { return }
        finish(id)
        speech.stop()
    }

    private func finish(_ id: UUID) {
        guard playbackID == id else { return }
        playbackID = nil
        speakingMessage = nil
    }
}

/// Síntese no Mac com uma voz instalada em português, dando preferência a pt-BR.
@MainActor
private final class LocalConversationSpeech: NSObject, ConversationSpeech, AVSpeechSynthesizerDelegate {
    private lazy var synthesizer: AVSpeechSynthesizer = {
        let synthesizer = AVSpeechSynthesizer()
        synthesizer.delegate = self
        return synthesizer
    }()
    private var pending: (id: ObjectIdentifier, completion: @MainActor () -> Void)?

    func speak(_ text: String, completion: @escaping @MainActor () -> Void) -> Bool {
        let voices = AVSpeechSynthesisVoice.speechVoices()
        guard let voice = voices.first(where: { $0.language == "pt-BR" })
            ?? voices.first(where: { $0.language.hasPrefix("pt-") }) else { return false }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        pending = (ObjectIdentifier(utterance), completion)
        synthesizer.speak(utterance)
        return true
    }

    func stop() {
        pending = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        didEnd(ObjectIdentifier(utterance))
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        didEnd(ObjectIdentifier(utterance))
    }

    nonisolated private func didEnd(_ id: ObjectIdentifier) {
        Task { @MainActor [weak self] in
            guard let self, let pending, pending.id == id else { return }
            self.pending = nil
            pending.completion()
        }
    }
}

@MainActor
private final class SilentConversationSpeech: ConversationSpeech {
    func speak(_ text: String, completion: @escaping @MainActor () -> Void) -> Bool {
        completion()
        return true
    }

    func stop() {}
}
