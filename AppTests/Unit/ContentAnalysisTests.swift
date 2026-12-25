import Foundation
import SwiftUI
import Synchronization
import Testing
import Domain

/// Formato e blocos são calculados uma vez por versão do texto. Resposta longa em andamento é analisada fora da
/// thread principal, com no máximo uma análise em curso e só a versão mais nova na espera.
@MainActor
@Suite("Análise do conteúdo das mensagens")
struct ContentAnalysisTests {
    /// Conta análises e pode segurá-las. Reconhece qualquer texto.
    private final class Probe: ContentFormat {
        let id = ContentFormatID("sonda")
        private let state = Mutex<(texts: [String], gate: DispatchSemaphore?)>(([], nil))
        var texts: [String] { state.withLock { $0.texts } }
        func hold() -> DispatchSemaphore { let gate = DispatchSemaphore(value: 0); state.withLock { $0.gate = gate }; return gate }
        func matches(_ text: String) -> Bool {
            let gate = state.withLock { $0.texts.append(text); return $0.gate }
            gate?.wait()
            return true
        }
    }

    private struct ProbeRenderer: ContentRenderer {
        let format = ContentFormatID("sonda")
        func body(for text: String) -> AnyView { AnyView(Text(text)) }
    }

    private func make() -> (Probe, ContentRendererRegistry) {
        let probe = Probe()
        return (probe, ContentRendererRegistry(formats: ContentFormatRegistry(formats: [probe]), renderers: [ProbeRenderer()],
                                               fallback: PlainTextRenderer()))
    }

    private func wait(_ condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(3)) }
        #expect(condition())
    }

    @Test("o mesmo texto é analisado uma vez, inclusive quando a linha é montada de novo")
    func sameTextIsAnalyzedOnce() {
        let (probe, registry) = make()
        let cache = ContentCache(limit: 1_000_000), id = UUID()
        let row = ContentAnalysis(cache: cache)
        for _ in 0..<5 { #expect(row.content(for: "oi", message: id, registry: registry).text == "oi") }
        #expect(ContentAnalysis(cache: cache).content(for: "oi", message: id, registry: registry).text == "oi")
        #expect(probe.texts == ["oi"])
        // Mesma mensagem com outro texto não reaproveita o resultado antigo.
        #expect(ContentAnalysis(cache: cache).content(for: "tchau", message: id, registry: registry).text == "tchau")
        #expect(probe.texts == ["oi", "tchau"])
    }

    @Test("texto longo em andamento mantém a versão anterior e pula as intermediárias")
    func longTextIsAnalyzedInTheBackground() async {
        let (probe, registry) = make()
        let row = ContentAnalysis(cache: ContentCache(limit: 1_000_000)), id = UUID()
        let long = String(repeating: "a", count: ContentAnalysis.backgroundSize)
        #expect(row.content(for: long, message: id, registry: registry).text == long)

        let gate = probe.hold()
        for i in 1...5 { #expect(row.content(for: long + "\(i)", message: id, registry: registry).text == long) }
        await wait { probe.texts.count == 2 }
        gate.signal()
        await wait { probe.texts.count == 3 }
        gate.signal()
        await wait { row.content(for: long + "5", message: id, registry: registry).text == long + "5" }
        #expect(probe.texts == [long, long + "1", long + "5"])
    }

    @Test("resultado atrasado não aparece em outra mensagem")
    func lateResultDoesNotLeakIntoAnotherMessage() async {
        let (probe, registry) = make()
        let row = ContentAnalysis(cache: ContentCache(limit: 1_000_000)), first = UUID()
        let long = String(repeating: "a", count: ContentAnalysis.backgroundSize)
        _ = row.content(for: long, message: first, registry: registry)
        let gate = probe.hold()
        _ = row.content(for: long + "1", message: first, registry: registry)
        await wait { probe.texts.count == 2 }
        gate.signal(); gate.signal()
        let other = UUID()
        #expect(row.content(for: "outra", message: other, registry: registry).text == "outra")
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(30))
        #expect(row.content(for: "outra", message: other, registry: registry).text == "outra")
    }

    @Test("a memória guardada tem limite e descarta o menos usado")
    func cacheIsBounded() {
        let (probe, registry) = make()
        let cache = ContentCache(limit: 25), a = UUID(), b = UUID(), c = UUID()
        func show(_ id: UUID, _ text: String) { _ = ContentAnalysis(cache: cache).content(for: text, message: id, registry: registry) }
        show(a, "aaaaaaaaaa"); show(b, "bbbbbbbbbb"); show(a, "aaaaaaaaaa"); show(c, "cccccccccc")
        #expect(cache.size <= 25)
        show(a, "aaaaaaaaaa")
        #expect(probe.texts.count == 3)
        show(b, "bbbbbbbbbb")
        #expect(probe.texts.count == 4)
        show(UUID(), String(repeating: "x", count: 100))
        #expect(cache.size <= 25)
    }

    @Test("cada prefixo de uma resposta dá os mesmos blocos do parser completo")
    func everyPrefixMatchesTheFullParser() {
        let text = "# Título\n\nTexto **negrito** e [link](https://exemplo.com) 🙂\n- a\n  - b\n\n> citação\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n```swift\n\tlet a = 1\n"
        let row = ContentAnalysis(cache: ContentCache(limit: 1_000_000)), id = UUID()
        for end in text.indices {
            let prefix = String(text[..<end])
            let content = row.content(for: prefix, message: id, registry: .standard)
            #expect(content.text == prefix)
            #expect(content.renderer.format == ContentFormatRegistry.standard.detect(prefix))
            if content.renderer.format == .markdown { #expect(content.value as? [MarkdownBlock] == MarkdownParser.parse(prefix)) }
        }
    }
}
