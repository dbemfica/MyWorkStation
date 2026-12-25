import Testing
@testable import Domain

@Suite("Parser de markdown em blocos")
struct MarkdownParserTests {
    private func parse(_ text: String) -> [MarkdownBlock] { MarkdownParser.parse(text) }

    @Test func parsesHeadingsAndParagraphs() {
        let blocks = parse("# Título\n\nPrimeira linha\nsegunda linha\n\n### Menor")
        #expect(blocks == [
            .heading(level: 1, text: "Título"),
            .paragraph("Primeira linha\nsegunda linha"),
            .heading(level: 3, text: "Menor"),
        ])
    }

    @Test func parsesFencedCodeWithLanguage() {
        let blocks = parse("Antes\n```swift\nlet a = 1\n\nlet b = 2\n```\nDepois")
        #expect(blocks == [
            .paragraph("Antes"),
            .codeBlock(language: "swift", code: "let a = 1\n\nlet b = 2"),
            .paragraph("Depois"),
        ])
    }

    @Test("Cerca sem fechamento (texto ainda chegando) vira bloco de código")
    func unclosedFenceIsCode() {
        #expect(parse("```\nlet a") == [.codeBlock(language: nil, code: "let a")])
    }

    @Test func markdownInsideFenceIsLiteral() {
        #expect(parse("```\n# não é título\n- nem item\n```") ==
                [.codeBlock(language: nil, code: "# não é título\n- nem item")])
    }

    @Test func parsesUnorderedList() {
        #expect(parse("- um\n* dois\n+ três") == [
            .list(ordered: false, start: 1, items: [.init(text: "um"), .init(text: "dois"), .init(text: "três")]),
        ])
    }

    @Test func parsesOrderedListKeepingStart() {
        #expect(parse("3. c\n4. d") == [
            .list(ordered: true, start: 3, items: [.init(text: "c"), .init(text: "d")]),
        ])
    }

    @Test func parsesNestedList() {
        let blocks = parse("- pai\n  - filho\n  - filha\n- outro")
        #expect(blocks == [
            .list(ordered: false, start: 1, items: [
                .init(text: "pai", children: [
                    .list(ordered: false, start: 1, items: [.init(text: "filho"), .init(text: "filha")]),
                ]),
                .init(text: "outro"),
            ]),
        ])
    }

    @Test func parsesTaskItems() {
        #expect(parse("- [x] feito\n- [ ] pendente") == [
            .list(ordered: false, start: 1, items: [
                .init(text: "feito", task: .done), .init(text: "pendente", task: .open),
            ]),
        ])
    }

    @Test func parsesBlockquoteRecursively() {
        #expect(parse("> # Nota\n> texto\n>\n> - item") == [
            .quote([
                .heading(level: 1, text: "Nota"),
                .paragraph("texto"),
                .list(ordered: false, start: 1, items: [.init(text: "item")]),
            ]),
        ])
    }

    @Test func parsesTableWithAlignment() {
        let blocks = parse("| Nome | Qtd |\n| :--- | ---: |\n| a | 1 |\n| b | 2 |")
        #expect(blocks == [
            .table(header: ["Nome", "Qtd"], alignments: [.leading, .trailing], rows: [["a", "1"], ["b", "2"]]),
        ])
    }

    @Test func parsesThematicBreak() {
        #expect(parse("a\n\n---\n\nb") == [.paragraph("a"), .thematicBreak, .paragraph("b")])
    }

    @Test func plainTextIsASingleParagraph() {
        #expect(parse("só texto") == [.paragraph("só texto")])
        #expect(parse("") == [])
    }

    @Test func pipeLineWithoutSeparatorIsNotATable() {
        #expect(parse("a | b\nc | d") == [.paragraph("a | b\nc | d")])
    }
}
