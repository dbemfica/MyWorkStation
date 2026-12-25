import AppKit
import Testing

/// Cores do editor do resultado, com o editor de texto fora de qualquer janela.
@MainActor
@Suite("Git: cores do editor do resultado")
struct GitCodeEditorTests {
    private func editor(_ text: String, language: String = "swift") async -> (NSTextView, GitCodeEditor.Coordinator) {
        let view = GitCodeEditor.makeTextView()
        let coordinator = GitCodeEditor.Coordinator { _ in }
        view.delegate = coordinator
        coordinator.view = view
        coordinator.show(text, language: language)
        await coordinator.coloring?.value
        return (view, coordinator)
    }

    private func color(of word: String, in view: NSTextView) -> NSColor? {
        let range = (view.string as NSString).range(of: word)
        guard range.location != NSNotFound else { return nil }
        return view.layoutManager?.temporaryAttribute(.foregroundColor, atCharacterIndex: range.location, effectiveRange: nil) as? NSColor
    }

    @Test("o texto carregado recebe cores nas posições certas, mesmo depois de emoji e acento")
    func colorsLoadedText() async {
        let (view, _) = await editor("/* é 🙂 */ let ação = 12")
        #expect(color(of: "/*", in: view) == NSColor(Palette.syntaxComment))
        #expect(color(of: "let", in: view) == NSColor(Palette.syntaxKeyword))
        #expect(color(of: "ação", in: view) == nil)
        #expect(color(of: "12", in: view) == NSColor(Palette.syntaxNumber))
    }

    @Test("digitar atualiza as cores sem mexer no texto, no cursor nem no desfazer")
    func colorsWhileTyping() async {
        let (view, coordinator) = await editor("let a = 1")
        // O desfazer vem da janela; esta nunca é exibida.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [], backing: .buffered, defer: true)
        window.contentView = view
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.insertText("// ", replacementRange: view.selectedRange())
        await coordinator.coloring?.value
        #expect(view.string == "// let a = 1")
        #expect(view.selectedRange() == NSRange(location: 3, length: 0))
        #expect(color(of: "let", in: view) == NSColor(Palette.syntaxComment))
        #expect(view.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == NSColor(Palette.text))
        view.undoManager?.undo()
        #expect(view.string == "let a = 1")
        #expect(view.undoManager?.canUndo == false)
        await coordinator.coloring?.value
        #expect(color(of: "let", in: view) == NSColor(Palette.syntaxKeyword))
    }

    @Test("um resultado atrasado não colore o texto novo")
    func dropsStaleColors() async {
        let (view, coordinator) = await editor("a")
        coordinator.show("let a", language: "swift")
        let stale = coordinator.coloring
        coordinator.show("oi let", language: "yaml")
        await stale?.value
        await coordinator.coloring?.value
        #expect(color(of: "oi", in: view) == nil)
        #expect(color(of: "let", in: view) == nil)
    }

    @Test("mostrar o mesmo texto não refaz as cores")
    func sameTextIsColoredOnce() async {
        let (_, coordinator) = await editor("let a")
        let before = coordinator.coloring
        coordinator.show("let a", language: "swift")
        #expect(coordinator.coloring == before)
    }

    @Test("sem linguagem conhecida, o texto fica sem cores")
    func unknownLanguage() async {
        let (view, _) = await editor("let a", language: "")
        #expect(color(of: "let", in: view) == nil)
    }
}
