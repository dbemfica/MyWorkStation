import Foundation
import Testing
import Domain
import Application

@MainActor
@Suite("Ações da conversa")
struct ConversationActionsTests {
    @Test func copyPreservesBodyAndReportsPasteboardFailure() {
        let message = Message(role: .user, text: "Primeira linha\n\nSegunda linha")
        var copied: String?
        let success = ConversationActions(copy: { copied = $0; return true }, speech: FakeVoice())
        #expect(success.copy(message) == "Copiado")
        #expect(copied == message.text)
        let failure = ConversationActions(copy: { _ in false }, speech: FakeVoice())
        #expect(failure.copy(message) == "Não foi possível copiar a mensagem.")
    }

    @Test func readsOnlyResponseAndReplacesOrStopsPlayback() {
        let voice = FakeVoice()
        let actions = ConversationActions(copy: { _ in false }, speech: voice)
        let first = Message(role: .agent, text: "Resposta sintética")
        let second = Message(role: .agent, text: "Outra resposta")
        #expect(actions.toggleSpeech(first) == nil)
        #expect(voice.text == first.text)
        #expect(actions.speakingMessage == first.id)
        let oldCompletion = voice.completion
        #expect(actions.toggleSpeech(second) == nil)
        oldCompletion?()
        #expect(voice.text == second.text)
        #expect(actions.speakingMessage == second.id)
        #expect(voice.stops == 1)
        #expect(actions.toggleSpeech(second) == nil)
        #expect(voice.stops == 2)
        #expect(actions.speakingMessage == nil)
        voice.available = false
        #expect(actions.toggleSpeech(first) == "Nenhuma voz local em português está disponível.")
        #expect(actions.speakingMessage == nil)
        #expect(!actions.canSpeak(Message(role: .agent, text: " ")))
        #expect(!actions.canSpeak(Message(role: .user, text: "Exemplo")))
    }

    private final class FakeVoice: ConversationSpeech {
        var available = true
        var text: String?
        var stops = 0
        var completion: (@MainActor () -> Void)?

        func speak(_ text: String, completion: @escaping @MainActor () -> Void) -> Bool {
            guard available else { return false }
            self.text = text
            self.completion = completion
            return true
        }

        func stop() { stops += 1 }
    }
}
