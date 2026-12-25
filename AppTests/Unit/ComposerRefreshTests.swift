import AppKit
import SwiftUI
import Testing
import Domain
import Application

/// O editor só repinta o texto de ajuda e só mede a altura quando o que aparece muda.
@MainActor
@Suite("Atualizações do editor do compositor")
struct ComposerRefreshTests {
    final class Host {
        var text = ""
        var height: CGFloat = 40
        var triggers: [ComposerTrigger?] = []
    }

    private func editor(_ host: Host) -> (SubmitTextView, ComposerTextView.Coordinator) {
        let view = ComposerTextView(
            text: Binding(get: { host.text }, set: { host.text = $0 }), height: Binding(get: { host.height }, set: { host.height = $0 }),
            placeholder: "", canSend: { true }, onSend: { _ in }, focusToken: 0, accessibilityLabel: "",
            onTrigger: { host.triggers.append($0) })
        let coordinator = view.makeCoordinator()
        let editor = SubmitTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 40))
        editor.textContainer?.widthTracksTextView = true
        editor.delegate = coordinator
        editor.coordinator = coordinator
        coordinator.textView = editor
        return (editor, coordinator)
    }

    @Test("texto de ajuda igual não pede pintura; um texto novo no editor vazio pede uma")
    func placeholderPaintsOnlyWhenItChanges() {
        let (editor, coordinator) = editor(Host())
        withExtendedLifetime(coordinator) {
            for _ in 0..<10 { editor.placeholder = "Escreva" }
            #expect(editor.hintPaints == 1)
            editor.placeholder = "Oriente o turno"
            #expect(editor.hintPaints == 2)
            #expect(editor.accessibilityPlaceholderValue() == "Oriente o turno")
        }
    }

    @Test("com texto escrito, o texto de ajuda não pede pintura; esvaziar volta a pintar")
    func hiddenPlaceholderDoesNotPaint() {
        let (editor, coordinator) = editor(Host())
        withExtendedLifetime(coordinator) {
            editor.placeholder = "Escreva"
            editor.insertText("a", replacementRange: NSRange(location: 0, length: 0))
            let shown = editor.hintPaints
            #expect(shown == 2)
            editor.placeholder = "Outro"
            editor.insertText("b", replacementRange: NSRange(location: 1, length: 0))
            #expect(editor.hintPaints == shown)
            editor.insertText("", replacementRange: NSRange(location: 0, length: 2))
            #expect(editor.hintPaints == shown + 1)
        }
    }

    @Test("texto trocado pelo modelo também esconde o texto de ajuda")
    func modelTextHidesThePlaceholder() {
        let (editor, coordinator) = editor(Host())
        withExtendedLifetime(coordinator) {
            editor.placeholder = "Escreva"
            editor.string = "vindo do histórico"
            #expect(editor.hintPaints == 2)
        }
    }

    @Test("altura medida só quando texto, largura ou fonte mudam")
    func heightIsMeasuredOnlyWhenNeeded() {
        let host = Host()
        let (editor, coordinator) = editor(host)
        editor.string = "uma linha"
        for _ in 0..<5 { coordinator.recalculateHeight() }
        #expect(coordinator.heightMeasurements == 1)
        editor.string = String(repeating: "linha longa que quebra ", count: 12)
        coordinator.recalculateHeight()
        #expect(coordinator.heightMeasurements == 2)
        let wide = host.height
        editor.setFrameSize(NSSize(width: 160, height: 40))
        coordinator.recalculateHeight()
        #expect(coordinator.heightMeasurements == 3)
        #expect(host.height > wide)
        editor.font = .systemFont(ofSize: 22)
        coordinator.recalculateHeight()
        #expect(coordinator.heightMeasurements == 4)
    }

    @Test("uma tecla relata o gatilho uma vez")
    func oneTriggerReportPerKey() {
        let host = Host()
        let (editor, coordinator) = editor(host)
        withExtendedLifetime(coordinator) {
            editor.insertText("/", replacementRange: NSRange(location: 0, length: 0))
            #expect(host.triggers.count == 1)
            #expect(host.triggers.last??.query == "")
            editor.insertText("c", replacementRange: NSRange(location: 1, length: 0))
            #expect(host.triggers.count == 2)
            editor.setSelectedRange(NSRange(location: 0, length: 0))
            #expect(host.triggers.count == 3)
        }
    }
}
