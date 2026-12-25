import AppKit
import SwiftUI
import Testing
import Domain
import Application

/// Teclas do compositor, entregues direto ao editor, sem janela na tela.
@MainActor
@Suite("Teclas do compositor")
struct ComposerKeysTests {
    final class Log { var events: [String] = [] }

    /// Editor ligado ao coordenador real; `handled` são as teclas que o menu, o histórico e a sugestão aceitam.
    private func editor(_ text: String, menuOpen: Bool = false, handles: Bool = true, log: Log) -> (SubmitTextView, ComposerTextView.Coordinator) {
        let view = ComposerTextView(
            text: .constant(text), height: .constant(40), placeholder: "", canSend: { true },
            onSend: { log.events.append($0 ? "enviar alternativo" : "enviar") }, focusToken: 0, accessibilityLabel: "",
            onMenuKey: { key in
                guard menuOpen else { return false }
                log.events.append("menu \(key)")
                return true
            },
            onHistory: { log.events.append($0 ? "histórico acima" : "histórico abaixo"); return handles },
            onAcceptSuggestion: { log.events.append("sugestão"); return handles })
        let coordinator = view.makeCoordinator()
        let editor = SubmitTextView()
        editor.coordinator = coordinator
        coordinator.textView = editor
        editor.string = text
        editor.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        return (editor, coordinator)
    }

    @Test("Enter envia; ⌘ + Enter faz o envio alternativo; Shift + Enter não envia")
    func returnKeySends() {
        let log = Log()
        let (editor, coordinator) = editor("oi", log: log)
        withExtendedLifetime(coordinator) {
            editor.keyDown(with: TestKey.enter.event())
            editor.keyDown(with: TestKey.enter.event(.command))
            editor.keyDown(with: TestKey.enter.event(.shift))
        }
        #expect(log.events == ["enviar", "enviar alternativo"])
    }

    @Test("com o menu aberto, Esc fecha, Tab e Enter escolhem e o texto não muda")
    func menuTakesTheKeys() {
        let log = Log()
        let (editor, coordinator) = editor("/mo", menuOpen: true, log: log)
        withExtendedLifetime(coordinator) {
            for key in [TestKey.escape, .tab, .enter, .up, .down] { editor.keyDown(with: key.event()) }
        }
        #expect(log.events == ["menu dismiss", "menu accept", "menu accept", "menu up", "menu down"])
        #expect(editor.string == "/mo")
    }

    @Test("↑ no início percorre o histórico; no fim de um texto, só ↓ percorre")
    func arrowsWalkTheHistoryOnlyAtTheEdges() {
        let log = Log()
        let (empty, first) = editor("", log: log)
        withExtendedLifetime(first) { empty.keyDown(with: TestKey.up.event()) }
        #expect(log.events == ["histórico acima"])

        let (typed, second) = editor("texto", log: log)
        withExtendedLifetime(second) {
            typed.keyDown(with: TestKey.up.event())
            typed.setSelectedRange(NSRange(location: 5, length: 0))
            typed.keyDown(with: TestKey.down.event())
        }
        #expect(log.events == ["histórico acima", "histórico abaixo"])
    }

    @Test("Tab com o compositor vazio aceita a sugestão")
    func tabAcceptsTheSuggestion() {
        let log = Log()
        let (editor, coordinator) = editor("", log: log)
        withExtendedLifetime(coordinator) { editor.keyDown(with: TestKey.tab.event()) }
        #expect(log.events == ["sugestão"])
    }
}
