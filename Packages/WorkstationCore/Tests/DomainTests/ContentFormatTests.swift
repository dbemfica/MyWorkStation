import Testing
@testable import Domain

@Suite("Detecção de formato do conteúdo")
struct ContentFormatTests {
    private let registry = ContentFormatRegistry.standard

    @Test(arguments: [
        "# Título\ntexto",
        "Veja:\n\n- item um\n- item dois",
        "1. primeiro\n2. segundo",
        "```swift\nlet a = 1\n```",
        "> citação",
        "| a | b |\n| --- | --- |\n| 1 | 2 |",
        "texto\n\n---\n\noutro",
        "Isto é **importante**.",
        "Use `swift test` para rodar.",
        "Leia [a doc](https://example.com).",
    ])
    func detectsMarkdown(text: String) {
        #expect(registry.detect(text) == .markdown)
    }

    @Test(arguments: [
        "",
        "Olá, tudo bem?",
        "Linha um\nLinha dois",
        "Custa 3 * 4 = 12 e 5 - 2 = 3.",
        "Use # como comentário.",
        "a | b",
    ])
    func fallsBackToPlain(text: String) {
        #expect(registry.detect(text) == .plain)
    }

    @Test("Novos formatos entram no registro sem alterar os existentes")
    func customFormatsAreConsultedInOrder() {
        struct Shouting: ContentFormat {
            let id = ContentFormatID("shout")
            func matches(_ text: String) -> Bool { text == text.uppercased() && text.contains("!") }
        }
        let extended = ContentFormatRegistry.standard.registering(Shouting())
        #expect(extended.detect("SOCORRO!") == ContentFormatID("shout"))
        #expect(extended.detect("# Título") == .markdown)
        #expect(extended.detect("oi") == .plain)
    }

    @Test("O primeiro formato registrado que reconhece o texto vence")
    func earlierFormatWins() {
        struct Always: ContentFormat {
            let id: ContentFormatID
            func matches(_ text: String) -> Bool { true }
        }
        let registry = ContentFormatRegistry(formats: [Always(id: "a"), Always(id: "b")])
        #expect(registry.detect("x") == "a")
    }
}
