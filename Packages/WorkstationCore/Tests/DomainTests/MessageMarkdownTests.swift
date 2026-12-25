import Domain
import Foundation
import Testing

@Suite struct MessageMarkdownTests {
    @Test func separatesImagesFromTextAndPreservesFormatting() throws {
        let url = try #require(URL(string: "https://images.example.invalid/icon.png"))
        let link = try #require(URL(string: "https://docs.example.invalid/"))
        let markdown = "**Ícone**\n![Marca sintética](\(url))\n[Documentação](\(link))"

        let parts = MessageMarkdown.parts(of: markdown)

        #expect(parts.count == 3)
        let first = try #require(parts.first)
        let last = try #require(parts.last)
        guard case .text(let title) = first, case .text(let footer) = last else {
            Issue.record("Esperava o texto formatado antes e depois da imagem.")
            return
        }
        #expect(String(title.characters) == "Ícone\n")
        #expect(title.runs.first?.inlinePresentationIntent == .stronglyEmphasized)
        #expect(parts.dropFirst().first == .image(url: url, alternative: "Marca sintética"))
        #expect(String(footer.characters) == "\nDocumentação")
        #expect(footer.runs.last?.link == link)
    }

    @Test func keepsCodeExamplesAndLocalImageReferencesAsText() {
        let parts = MessageMarkdown.parts(of: """
            `![Exemplo](https://images.example.invalid/icon.png)`
            ![Ícone local](file:///synthetic/icon.png)
            """)

        #expect(parts.count == 1)
        guard case .text(let text) = parts.first else {
            Issue.record("Esperava somente texto.")
            return
        }
        #expect(String(text.characters) == "![Exemplo](https://images.example.invalid/icon.png)\nÍcone local")
    }

    @Test func supportsAdjacentImagesAndEmptyAlternativeText() throws {
        let url = try #require(URL(string: "https://images.example.invalid/icon.png"))
        let parts = MessageMarkdown.parts(of: "![Primeira](\(url))![Segunda](\(url))![](\(url))")
        #expect(parts == [
            .image(url: url, alternative: "Primeira"),
            .image(url: url, alternative: "Segunda"),
            .image(url: url, alternative: ""),
        ])
    }
}
