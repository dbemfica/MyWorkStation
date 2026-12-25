import Foundation
import Testing
import Domain
@testable import Application
import TestSupport

@Suite("Ditado local (adaptador simulado)")
@MainActor
struct DictationControllerTests {
    func make(_ speech: FakeSpeechRecognizer = FakeSpeechRecognizer()) -> (DictationController, FakeSpeechRecognizer, Inserted) {
        let inserted = Inserted()
        let controller = DictationController(speech: speech) { session, text in inserted.items.append((session, text)) }
        return (controller, speech, inserted)
    }

    final class Inserted { var items: [(SessionID, String)] = [] }

    @Test func happyPathTranscribesAndInsertsForReviewWithoutSending() async {
        let (c, speech, inserted) = make()
        let s = SessionID()
        await c.start(session: s, localeID: "pt-BR")
        #expect(c.phase == .listening(partial: ""))
        #expect(c.activeSession == s)
        #expect(speech.startedLocales == ["pt-BR"])
        speech.emit(.init(text: "revise o", isFinal: false))
        await c.waitForPartial("revise o")
        speech.emit(.init(text: "Revise o login.", isFinal: true))
        speech.emit(.init(text: " Obrigado.", isFinal: true))
        await c.stop()
        #expect(c.phase == .review)
        #expect(inserted.items.map(\.1) == ["Revise o login. Obrigado."])
        #expect(inserted.items.first?.0 == s)
        #expect(speech.stopped == 1)
        #expect(speech.cancelled == 0)
    }

    @Test func statusTextTellsWhatHappenedToTheDictation() {
        #expect(DictationPhase.review.message == "Revise o texto antes de enviar.")
        #expect(DictationPhase.cancelled.message == "Ditado cancelado. Nada foi inserido.")
    }

    @Test func cancelDiscardsCapture() async {
        let (c, speech, inserted) = make()
        await c.start(session: SessionID(), localeID: "pt-BR")
        speech.emit(.init(text: "não use isto", isFinal: true))
        await c.cancel()
        #expect(c.phase == .cancelled)
        #expect(inserted.items.isEmpty)
        #expect(speech.cancelled == 1)
    }

    @Test func deniedMicrophoneExplainsHowToResolve() async {
        let speech = FakeSpeechRecognizer()
        speech.permission = .microphoneDenied
        let (c, _, _) = make(speech)
        await c.start(session: SessionID(), localeID: "pt-BR")
        #expect(c.phase == .permissionDenied(.microphone))
        #expect(speech.startedLocales.isEmpty)
        #expect(c.phase.message.contains("Ajustes do Sistema"))
    }

    @Test func missingModelOffersInstallWithProgress() async {
        let speech = FakeSpeechRecognizer()
        speech.availability = ["en-US": .modelNotInstalled]
        let (c, _, _) = make(speech)
        await c.start(session: SessionID(), localeID: "en-US")
        #expect(c.phase == .modelMissing(localeID: "en-US"))
        speech.installProgress = [0.25, 1.0]
        await c.installModel()
        #expect(speech.installed == ["en-US"])
        #expect(c.progressHistory == [0.25, 1.0])
        #expect(c.phase == .idle)
    }

    @Test func installFailureIsReported() async {
        let speech = FakeSpeechRecognizer()
        speech.availability = ["en-US": .modelNotInstalled]
        speech.installError = true
        let (c, _, _) = make(speech)
        await c.start(session: SessionID(), localeID: "en-US")
        await c.installModel()
        guard case .failed(let message) = c.phase else { Issue.record("esperava falha"); return }
        #expect(message.contains("modelo"))
    }

    @Test func unsupportedLocaleKeepsTypingAvailable() async {
        let speech = FakeSpeechRecognizer()
        speech.availability = ["pt-BR": .unsupported]
        let (c, _, _) = make(speech)
        await c.start(session: SessionID(), localeID: "pt-BR")
        #expect(c.phase == .unsupported(localeID: "pt-BR"))
        #expect(c.phase.message.contains("digitar"))
    }

    @Test func deviceLossDuringListeningIsAnError() async {
        let (c, speech, inserted) = make()
        await c.start(session: SessionID(), localeID: "pt-BR")
        speech.emit(.init(text: "parcial", isFinal: true))
        speech.fail(.deviceLost)
        await c.waitForPhaseChange(from: .listening(partial: ""))
        guard case .failed(let message) = c.phase else { Issue.record("esperava falha: \(c.phase)"); return }
        #expect(message.contains("microfone"))
        #expect(inserted.items.isEmpty)
    }

    @Test func emptyTranscriptionInsertsNothing() async {
        let (c, _, inserted) = make()
        await c.start(session: SessionID(), localeID: "pt-BR")
        await c.stop()
        #expect(c.phase == .idle)
        #expect(c.notice == "Nenhuma fala reconhecida.")
        #expect(inserted.items.isEmpty)
    }

    @Test func startingAnotherSessionCancelsTheCurrentCapture() async {
        let (c, speech, _) = make()
        await c.start(session: SessionID(), localeID: "pt-BR")
        let other = SessionID()
        await c.start(session: other, localeID: "en-US")
        #expect(speech.cancelled == 1)
        #expect(c.activeSession == other)
        #expect(speech.startedLocales == ["pt-BR", "en-US"])
    }

    @Test func toggleStartsThenStops() async {
        let (c, speech, _) = make()
        let s = SessionID()
        await c.toggle(session: s, localeID: "pt-BR")
        #expect(c.isListening(s))
        await c.toggle(session: s, localeID: "pt-BR")
        #expect(!c.isListening(s))
        #expect(speech.stopped == 1)
    }
}
