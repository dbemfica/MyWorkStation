import Foundation
import SwiftUI
import Testing
import Domain

/// Colorir código custa cerca de 2 ms por kB. Mensagem longa aparece sem cores e as recebe depois, fora da thread
/// principal, e o cache conta o que as cores ocupam, não só o texto.
@MainActor
@Suite("Trava de desempenho do realce")
struct HighlightBudgetTests {
    private func code(_ lines: Int) -> String { (0..<lines).map { "let v\($0): Int = 42" }.joined(separator: "\n") }
    private func registry(_ highlighter: SyntaxHighlighter) -> ContentRendererRegistry {
        ContentRendererRegistry(formats: .standard, renderers: [MarkdownRenderer(highlighter: highlighter)], fallback: PlainTextRenderer())
    }

    @Test("a primeira exibição de mensagem longa não colore nada na hora, e a cor chega depois")
    func firstDisplayDoesNotHighlight() async {
        let highlighter = SyntaxHighlighter(limit: 10_000_000)
        let code = code(400), text = "Veja:\n\n```swift\n\(code)\n```\n"
        #expect(text.utf8.count >= ContentAnalysis.backgroundSize)
        let row = ContentAnalysis(cache: ContentCache(limit: 1_000_000))
        let content = row.content(for: text, message: UUID(), registry: registry(highlighter))
        #expect(content.value as? [MarkdownBlock] == MarkdownParser.parse(text))
        #expect(highlighter.runs == 0)
        #expect(highlighter.cached(code, language: "swift") == nil)

        let colored = await highlighter.colored(code, language: "swift")
        #expect(colored.map { String($0.characters) } == code)
        #expect(highlighter.cached(code, language: "swift") == colored)
        #expect(highlighter.runs == 1)
    }

    @Test("mensagem curta já aparece com cores")
    func shortMessageIsReady() {
        let highlighter = SyntaxHighlighter(limit: 1_000_000)
        _ = ContentAnalysis(cache: ContentCache(limit: 1_000_000))
            .content(for: "```swift\nlet a = 1\n```", message: UUID(), registry: registry(highlighter))
        #expect(highlighter.cached("let a = 1", language: "swift") != nil)
    }

    @Test("resposta longa em andamento chega à tela já com as cores")
    func streamingArrivesColored() async {
        let highlighter = SyntaxHighlighter(limit: 10_000_000)
        let row = ContentAnalysis(cache: ContentCache(limit: 1_000_000)), id = UUID(), registry = registry(highlighter)
        let first = "```swift\n\(code(400))\n```\n", next = first + "\n```swift\nlet fim = 1\n```\n"
        _ = row.content(for: first, message: id, registry: registry)
        for _ in 0..<600 where row.content(for: next, message: id, registry: registry).text != next { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(row.content(for: next, message: id, registry: registry).text == next)
        #expect(highlighter.cached("let fim = 1", language: "swift") != nil)
        #expect(highlighter.cached(code(400), language: "swift") != nil)
    }

    @Test("consultar uma cor descartada não a recalcula")
    func lookupNeverHighlights() async {
        let highlighter = SyntaxHighlighter(limit: 0)
        #expect(await highlighter.colored("let a = 1", language: "swift") != nil)
        #expect(highlighter.runs == 1)
        for _ in 0..<5 { #expect(highlighter.cached("let a = 1", language: "swift") == nil) }
        #expect(highlighter.runs == 1)
    }

    @Test("pedidos iguais fazem um cálculo; pedido cancelado, nenhum")
    func requestsAreShared() async {
        let highlighter = SyntaxHighlighter(limit: 10_000_000), code = code(50)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<8 { group.addTask { _ = await highlighter.colored(code, language: "swift") } }
        }
        #expect(highlighter.runs == 1)
        // Esta função ocupa o ator principal: a tarefa só começa depois do cancelamento.
        let cancelled = Task { await highlighter.colored("let b = 2", language: "swift") }
        cancelled.cancel()
        #expect(await cancelled.value == nil)
        #expect(highlighter.runs == 1)
    }

    @Test("código com muitas cores custa mais que comentário do mesmo tamanho, e o limite vale para os dois")
    func costFollowsTheColors() {
        let dense = code(100), comment = "//" + String(repeating: "x", count: dense.utf8.count - 2)
        let a = SyntaxHighlighter(limit: 10_000_000), b = SyntaxHighlighter(limit: 10_000_000)
        _ = a.highlighted(dense, language: "swift")
        _ = b.highlighted(comment, language: "swift")
        #expect(a.size > b.size * 5)

        let small = SyntaxHighlighter(limit: a.size * 3)
        for i in 0..<10 {
            _ = small.highlighted(dense + "\n// \(i)", language: "swift")
            #expect(small.size <= a.size * 3)
        }
        #expect(small.size > 0)
    }
}
