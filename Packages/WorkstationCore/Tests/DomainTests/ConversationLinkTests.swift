import Domain
import Foundation
import Testing

@Suite("Links locais na conversa")
struct ConversationLinkTests {
    @Test("reconhece caminhos locais absolutos, relativos, com til e file://")
    func extractsLocalPaths() throws {
        let cases: [(String, String)] = [
            ("/tmp/exemplo/tela.png", "/tmp/exemplo/tela.png"),
            ("/tmp/pasta%20com%20espaco/tela.png", "/tmp/pasta com espaco/tela.png"),
            ("file:///tmp/exemplo/tela.png", "/tmp/exemplo/tela.png"),
            ("file://localhost/tmp/exemplo/tela.png", "/tmp/exemplo/tela.png"),
            ("file:///tmp/exemplo/arquivo.swift#L10-L20", "/tmp/exemplo/arquivo.swift"),
            ("prints/tela.png", "prints/tela.png"),
            ("./prints/tela.png", "./prints/tela.png"),
            ("~/prints/tela.png", "~/prints/tela.png"),
        ]
        for (raw, expected) in cases {
            let url = try #require(URL(string: raw), "\(raw)")
            #expect(ConversationLink.localPath(for: url) == expected, "\(raw)")
        }
    }

    @Test("extrai o caminho de links gerados pelo parser de Markdown")
    func extractsFromMarkdownLinks() throws {
        let markdown = "[Janela ampla](/tmp/exemplo/janela-1280.png) e [Com espaço](</tmp/com espaco/janela.png>)"
        let attributed = try AttributedString(markdown: markdown,
                                              options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        let links = attributed.runs.compactMap(\.link)
        #expect(links.map(ConversationLink.localPath(for:)) == [
            "/tmp/exemplo/janela-1280.png",
            "/tmp/com espaco/janela.png",
        ])
    }

    @Test("ignora links externos, âncoras e file:// de outro host")
    func ignoresExternalLinksAndAnchors() throws {
        for raw in [
            "https://exemplo.invalid/tela.png",
            "http://exemplo.invalid/tela.png",
            "mailto:pessoa@exemplo.test",
            "//exemplo.invalid/tela.png",
            "file://outro-host/compartilhado/tela.png",
            "#secao",
        ] {
            let url = try #require(URL(string: raw), "\(raw)")
            #expect(ConversationLink.localPath(for: url) == nil, "\(raw)")
        }
    }

    @Test("normaliza links locais sem esquema para URLs clicáveis sem alterar links externos")
    func normalizesSchemelessLocalLinks() throws {
        let absolute = try #require(URL(string: "/tmp/pasta%20com%20espaco/tela.png"))
        let clickableAbsolute = ConversationLink.clickableURL(for: absolute)
        #expect(clickableAbsolute.scheme == "file")
        #expect(ConversationLink.localPath(for: clickableAbsolute) == "/tmp/pasta com espaco/tela.png")

        let relative = try #require(URL(string: "prints/tela%201.png"))
        let clickableRelative = ConversationLink.clickableURL(for: relative)
        #expect(clickableRelative.scheme != nil)
        #expect(ConversationLink.localPath(for: clickableRelative) == "prints/tela 1.png")

        let tilde = try #require(URL(string: "~/prints/tela.png"))
        let clickableTilde = ConversationLink.clickableURL(for: tilde)
        #expect(clickableTilde.scheme != nil)
        #expect(ConversationLink.localPath(for: clickableTilde) == "~/prints/tela.png")

        for unchanged in ["https://exemplo.invalid/tela.png", "file:///tmp/exemplo/tela.png", "#secao", "//exemplo.invalid/a.png"] {
            let url = try #require(URL(string: unchanged))
            #expect(ConversationLink.clickableURL(for: url) == url)
        }
    }

    @Test("oferece o caminho sem sufixo de linha e coluna como alternativa")
    func stripsLineAndColumnSuffixesAsFallback() {
        #expect(ConversationLink.candidatePaths(for: "/tmp/exemplo/tela.png") == ["/tmp/exemplo/tela.png"])
        #expect(ConversationLink.candidatePaths(for: "/tmp/exemplo/arquivo.swift:42") == [
            "/tmp/exemplo/arquivo.swift:42",
            "/tmp/exemplo/arquivo.swift",
        ])
        #expect(ConversationLink.candidatePaths(for: "/tmp/exemplo/arquivo.swift:42:10") == [
            "/tmp/exemplo/arquivo.swift:42:10",
            "/tmp/exemplo/arquivo.swift",
        ])
    }

    @Test("classifica formatos de imagem exibíveis na modal interna")
    func identifiesPreviewableImages() {
        for name in ["a.png", "a.PNG", "a.jpg", "a.jpeg", "a.gif", "a.webp", "a.heic", "a.heif", "a.tif", "a.tiff", "a.bmp"] {
            #expect(ConversationLink.isPreviewableImage(name), "\(name)")
        }
        for name in ["a.pdf", "a.svg", "a.swift", "a.md", "a.txt", "sem-extensao"] {
            #expect(!ConversationLink.isPreviewableImage(name), "\(name)")
        }
    }
}
