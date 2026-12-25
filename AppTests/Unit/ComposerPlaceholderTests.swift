import AppKit
import Testing

@MainActor
@Suite("Dica do compositor")
struct ComposerPlaceholderTests {
    @Test("a dica usa a largura do editor e termina em reticências quando não cabe")
    func fitsTheWidth() {
        let editor = SubmitTextView(frame: NSRect(x: 0, y: 0, width: 120, height: 40))
        editor.font = .systemFont(ofSize: 16)
        editor.placeholder = "Peça qualquer coisa. @ arquivos, $ skills"
        #expect(editor.placeholderRect.maxX <= 120)
        #expect(editor.placeholderText.size().width > 120)
        let style = editor.placeholderText.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        #expect(style?.lineBreakMode == .byTruncatingTail)
    }
}
