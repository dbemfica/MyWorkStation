import Foundation
import Testing
import Domain

@Suite("Bloco do refinamento no card")
struct CardBlockTests {
    static let formats: [CardBlock.Format] = [.markdown, .visibleMarkdown, .html]
    let content = "### Requisitos\n\n- RF-001: filtrar"

    func original(_ format: CardBlock.Format) -> String { format == .html ? "<div>Texto &amp; <b>mais</b></div>" : "Texto *original*\r\n\r\n- item\n" }

    @Test(arguments: formats) func addsOneBlockAtTheEndAndKeepsTheRest(_ format: CardBlock.Format) throws {
        let text = try CardBlock.writing(content, into: original(format), format: format)
        #expect(text.hasPrefix(original(format)))
        #expect(text.contains("RF-001: filtrar"))
        #expect(CardBlock.holds(content, in: text, format: format))
    }

    @Test(arguments: formats) func replacesOnlyTheBlock(_ format: CardBlock.Format) throws {
        let first = try CardBlock.writing(content, into: original(format), format: format) + "\nDepois"
        let second = try CardBlock.writing("Outro texto", into: first, format: format)
        #expect(second.hasPrefix(original(format)))
        #expect(second.hasSuffix("\nDepois"))
        #expect(!second.contains("RF-001"))
        #expect(second.ranges(of: CardBlock.opening).count == 1)
        #expect(!CardBlock.holds(content, in: second, format: format))
    }

    @Test(arguments: formats) func emptyDescriptionGetsOnlyTheBlock(_ format: CardBlock.Format) throws {
        let text = try CardBlock.writing(content, into: "", format: format)
        #expect(CardBlock.removing(from: text, format: format).isEmpty)
    }

    /// O bloco do próprio app não conta como mudança do card.
    @Test(arguments: formats) func readingIgnoresTheBlock(_ format: CardBlock.Format) throws {
        let text = CardBlock.removing(from: try CardBlock.writing(content, into: original(format), format: format), format: format)
        #expect(text.trimmingCharacters(in: .whitespacesAndNewlines) == original(format).trimmingCharacters(in: .whitespacesAndNewlines))
        #expect(CardBlock.removing(from: original(format), format: format) == original(format))
    }

    @Test(arguments: formats) func damagedMarkersNeverEraseText(_ format: CardBlock.Format) throws {
        let whole = try CardBlock.writing(content, into: original(format), format: format)
        let damaged = [
            whole.replacingOccurrences(of: CardBlock.closing, with: ""),
            whole.replacingOccurrences(of: CardBlock.opening, with: ""),
            whole + whole,
            whole.replacingOccurrences(of: CardBlock.opening, with: "x \(CardBlock.opening) y"),
            whole.replacingOccurrences(of: CardBlock.opening, with: "#").replacingOccurrences(of: CardBlock.closing, with: CardBlock.opening)
                .replacingOccurrences(of: "#", with: CardBlock.closing),
        ]
        for text in damaged {
            #expect(throws: CardBlock.Damaged.self) { try CardBlock.writing(content, into: text, format: format) }
            #expect(CardBlock.removing(from: text, format: format) == text)
        }
    }

    /// O editor do serviço pode reescrever a marcação em volta do marcador.
    @Test func htmlMarkersSurviveStyling() throws {
        let text = try CardBlock.writing(content, into: "<p>A</p>", format: .html)
            .replacingOccurrences(of: "<p>\(CardBlock.opening)</p>", with: "<div style=\"color:red\"><span><b>\(CardBlock.opening)</b></span> </div>")
        #expect(CardBlock.removing(from: text, format: .html) == "<p>A</p>")
    }

    /// Marcadores em recipientes diferentes: substituir deixaria a marcação da pessoa quebrada.
    @Test func unbalancedHtmlIsDamaged() {
        let text = "<div><p>\(CardBlock.opening)</p>x</div><div><p>\(CardBlock.closing)</p></div>"
        #expect(throws: CardBlock.Damaged.self) { try CardBlock.writing(content, into: text, format: .html) }
    }

    @Test(arguments: formats) func contentCannotForgeMarkers(_ format: CardBlock.Format) throws {
        let text = try CardBlock.writing("a \(CardBlock.closing) b\n\(CardBlock.opening)", into: "x", format: format)
        #expect(text.ranges(of: CardBlock.opening).count == 1)
        #expect(text.ranges(of: CardBlock.closing).count == 1)
    }

    @Test func htmlIsEscapedAndLinksAreWeb() throws {
        let text = try CardBlock.writing("## A <script>x</script>\n\n**b** `c<d` [ok](https://exemplo.test/?a=1&b=2) [ruim](javascript:x)\n\n1. um\n   - dois\n\n| a | b |\n| --- | --- |\n| <b> | c |",
                                         into: "", format: .html)
        #expect(!text.contains("<script") && !text.contains("href=\"javascript"))
        for part in ["<strong>b</strong>", "<code>c&lt;d</code>", "<a href=\"https://exemplo.test/?a=1&amp;b=2\">ok</a>", "<ol><li>um<ul><li>dois</li></ul></li></ol>", "<td>&lt;b&gt;</td>"] {
            #expect(text.contains(part), "\(part) em \(text)")
        }
    }

    // MARK: Conteúdo

    @Test func buildsFromTheSpecification() {
        let specification = SpecificationSection.allCases.map { "## \($0.title)\n\nTexto \($0.rawValue)" }.joined(separator: "\n\n")
        let text = CardBlock.content(specification: specification, revision: 3, workspace: nil)
        #expect(text.contains("revisão 3"))
        for section in [SpecificationSection.functional, .nonFunctional, .decisions, .acceptance, .plan] { #expect(text.contains("Texto \(section.rawValue)")) }
        for section in [SpecificationSection.goal, .evidence, .blocking] { #expect(!text.contains("Texto \(section.rawValue)")) }
    }

    @Test func thePlanIsSummarized() {
        let plan = "- etapa\n\n```swift\nlet segredo = 1\n```\n\n" + (0..<400).map { "- passo \($0)" }.joined(separator: "\n")
        let text = CardBlock.content(specification: "## Plano e testes\n\n\(plan)", revision: 1, workspace: nil)
        #expect(text.contains("etapa") && !text.contains("segredo") && !text.contains("passo 399") && text.hasSuffix("…"))
    }

    @Test(arguments: [
        ("/Users/exemplo/app/Sources/A.swift:12", "Sources/A.swift:12"), ("veja `/Users/exemplo/outro/B.swift`.", "veja `…/B.swift`."),
        ("/Users/exemplo", "…"), ("/home/exemplo/", "…"), ("~/notas/x.md", "…/x.md"), ("file:///private/tmp/log.txt", "…/log.txt"),
        (#"C:\Users\exemplo\x.cs"#, "…/x.cs"), ("GET /api/users/1 e a/Users/exemplo", "GET /api/users/1 e a/Users/exemplo"),
        ("https://exemplo.test/home/x", "https://exemplo.test/home/x"), ("em /Users/exemplo/app", "em ."),
    ]) func absolutePathsLeaveTheText(_ text: String, _ expected: String) {
        #expect(CardBlock.withoutLocalPaths(text, workspace: "/Users/exemplo/app") == expected)
    }

    @Test func dataFromOtherCardsIsFound() {
        let other = RefinementCardReference(source: RepositoryReference.gitHub, kind: .issue, number: 9, scope: "exemplo/app", title: "Outro card", link: URL(string: "https://exemplo.test/9"))
        #expect(CardBlock.mentions(of: [other], in: "Como em outro card, filtrar.") == [other])
        #expect(CardBlock.mentions(of: [other], in: "Ver https://exemplo.test/9.") == [other])
        #expect(CardBlock.mentions(of: [other], in: "Depende de #9.").isEmpty)
    }
}
