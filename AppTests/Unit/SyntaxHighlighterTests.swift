import Foundation
import SwiftUI
import Testing

@Suite("Realce de sintaxe")
struct SyntaxHighlighterTests {
    private func kinds(_ code: String, _ language: String) -> [String: SyntaxHighlighter.Kind] {
        let tokens = SyntaxHighlighter.tokens(code, language: language) ?? []
        return Dictionary(tokens.map { ($0.text, $0.kind) }, uniquingKeysWith: { first, _ in first })
    }

    @Test(arguments: [
        ("swift", "let a = \"oi\" // fim\n\tfunc b() { 1.5 }", "let", "\"oi\"", "// fim"),
        ("javascript", "const a = 'oi' // fim\nreturn 2", "const", "'oi'", "// fim"),
        ("ts", "interface A { b: `x\ny` } /* fim */", "interface", "`x\ny`", "/* fim */"),
        ("python", "def a():\n    return \"\"\"x\ny\"\"\" # fim", "def", "\"\"\"x\ny\"\"\"", "# fim"),
    ])
    func highlightsEachLanguage(language: String, code: String, keyword: String, string: String, comment: String) {
        let found = kinds(code, language)
        #expect(found[keyword] == .keyword)
        #expect(found[string] == .string)
        #expect(found[comment] == .comment)
    }

    @Test func jsonSeparatesKeysFromValues() {
        let found = kinds("{\"nome\": \"valor\", \"n\": -12, \"ok\": true}", "json")
        #expect(found["\"nome\""] == .property)
        #expect(found["\"valor\""] == .string)
        #expect(found["-12"] == .number)
        #expect(found["true"] == .keyword)
    }

    /// Cada pedaço recebido no streaming mostra exatamente o que chegou, mesmo com texto ou comentário aberto.
    @Test(arguments: ["swift", "js", "typescript", "py", "json"])
    func everyPrefixKeepsTheText(language: String) {
        let code = "let é = \"a\\\"b 🙂\" /* x\n y */\n\t# z '''q\n1.2 { \"k\" : `t` }\r\n"
        for end in code.indices {
            let prefix = String(code[..<end])
            #expect(SyntaxHighlighter.tokens(prefix, language: language)?.map(\.text).joined() == prefix)
        }
    }

    @Test func unknownLanguageStaysPlain() {
        #expect(SyntaxHighlighter.tokens("let a", language: "cobol") == nil)
        #expect(SyntaxHighlighter.tokens("let a", language: nil) == nil)
    }

    @Test func sameCodeIsHighlightedOnce() {
        let highlighter = SyntaxHighlighter(limit: 10_000)
        for _ in 0..<5 { #expect(highlighter.highlighted("let a = 1", language: "swift") != nil) }
        #expect(highlighter.runs == 1)
        _ = highlighter.highlighted("let a = 12", language: "swift")
        #expect(highlighter.runs == 2)
        #expect(highlighter.size <= 10_000)
    }

    /// O preparo da mensagem deixa o realce pronto, para o desenho não analisar o código.
    @Test @MainActor func preparingTheMessageWarmsTheHighlight() {
        let code = "let unico_\(UInt32.random(in: 0...UInt32.max)) = 1"
        _ = MarkdownRenderer().prepare("- item\n\n  ```swift\n  \(code)\n  ```\n\n```swift\n\(code) + 2\n```\n")
        let before = SyntaxHighlighter.shared.runs(of: code + " + 2", language: "swift")
        #expect(before)
    }
}
