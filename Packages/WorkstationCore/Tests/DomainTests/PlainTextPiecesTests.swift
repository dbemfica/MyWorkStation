import Testing
import Domain

@Suite("Divisão do texto puro longo")
struct PlainTextPiecesTests {
    private let paragraph = "Frase de exemplo com acentuação 🙂.\n\n"

    @Test("texto curto ou sem parágrafos fica inteiro")
    func shortTextIsNotSplit() {
        for text in ["", "oi\n\ntchau", String(repeating: "a", count: 100), String(repeating: "a\n", count: 50), String(repeating: "a", count: 48) + "\n\n\n"] {
            #expect(PlainTextPieces.split(text, limit: 50) == [text])
        }
    }

    @Test("os pedaços refazem o texto, e o que chega só muda o último")
    func piecesKeepTheTextAndThePrefix() {
        var text = "", last: [String] = []
        for number in 0..<60 {
            text += number % 5 == 0 ? paragraph + "\n" : paragraph
            let pieces = PlainTextPieces.split(text, limit: 200)
            #expect(pieces.joined(separator: "\n") == text)
            #expect(pieces.allSatisfy { $0.utf8.count <= 200 + paragraph.utf8.count * 2 })
            #expect(Array(pieces.prefix(max(0, last.count - 1))) == Array(last.dropLast()))
            last = pieces
        }
        #expect(last.count > 5)
    }
}
