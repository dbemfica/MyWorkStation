import SwiftUI
import Testing
import Application
import Domain

/// O que chega no fim de uma resposta longa não pode refazer o começo dela.
@MainActor
@Suite("Resposta longa em trechos")
struct LongAnswerTests {
    private func blocks(_ count: Int) -> [MarkdownBlock] { (0..<count).map { .paragraph("bloco \($0)") } }

    @Test("os trechos guardam a ordem, e um bloco novo só muda o último")
    func newBlockChangesOnlyTheLastChunk() {
        for count in 0..<40 {
            let before = MarkdownChunk.chunks(of: blocks(count)), after = MarkdownChunk.chunks(of: blocks(count + 1))
            #expect(before.flatMap(\.blocks) == blocks(count))
            #expect(before.allSatisfy { blocks(count)[$0.id] == $0.blocks.first })
            #expect(zip(before, after).filter { $0 != $1 }.count <= 1)
            #expect(after.count - before.count <= 1)
        }
    }

    @Test("trecho com imagem nunca é desmontado")
    func imagesStayMounted() {
        let image = "![foto](https://exemplo.test/a.png)"
        let nested: [MarkdownBlock] = [
            .paragraph(image), .heading(level: 2, text: image), .quote([.paragraph(image)]),
            .list(ordered: false, start: 1, items: [MarkdownListItem(text: "a", children: [.paragraph(image)])]),
            .table(header: ["a"], alignments: [.leading], rows: [[image]]),
        ]
        for block in nested { #expect(!MarkdownChunk(id: 0, blocks: [.paragraph("a"), block]).canRest) }
        #expect(MarkdownChunk(id: 0, blocks: [.paragraph("a"), .codeBlock(language: nil, code: image)]).canRest)
    }

    @Test("monta perto da área visível e só desmonta mais longe")
    func windowHasSlack() {
        func near(_ top: CGFloat, mounted: Bool) -> Bool {
            ChunkWindow.isNear(height: 500, viewport: CGRect(x: 0, y: top, width: 700, height: 800), isMounted: mounted)
        }
        #expect(near(0, mounted: false) && near(500 + 1000, mounted: false) && near(-800 - 1000, mounted: false))
        #expect(!near(500 + 1500, mounted: false) && near(500 + 1500, mounted: true))
        #expect(!near(-800 - 1500, mounted: false) && near(-800 - 1500, mounted: true))
        #expect(!near(500 + 2500, mounted: true) && !near(-800 - 2500, mounted: true))
        #expect(ChunkWindow.isNear(height: 500, viewport: nil, isMounted: false), "sem rolagem em volta, tudo aparece")
    }

    @Test("a medida só vale para o mesmo conteúdo e a mesma fonte")
    func measureIsTiedToItsContent() {
        let fonts = FontPreferences()
        var larger = fonts
        larger.sizeOffset += 2
        let place = ChunkPlace.away(.init(content: "a", fonts: fonts, size: CGSize(width: 10, height: 20), width: 10))
        #expect(place.resting("a", fonts: fonts)?.size.height == 20)
        #expect(place.resting("b", fonts: fonts) == nil)
        #expect(place.resting("a", fonts: larger) == nil)
        #expect(ChunkPlace<String>.near.resting("a", fonts: fonts) == nil)
    }

    /// A altura do texto dividido é a do texto inteiro: dividir não pode mexer no que já está na tela.
    @Test("dividir o texto puro não muda a altura")
    func splittingKeepsTheHeight() {
        let text = String(repeating: "Frase de exemplo com palavras suficientes para quebrar a linha na coluna estreita.\n\n", count: 12)
            + "\nFim depois de duas linhas vazias."
        func height(_ pieces: [String]) -> CGFloat {
            NSHostingView(rootView: PlainTextView(pieces: pieces).type(Typo.answer).frame(width: 300)).fittingSize.height
        }
        let pieces = PlainTextPieces.split(text, limit: 200)
        #expect(pieces.count > 3)
        #expect(abs(height(pieces) - height([text])) < 1)
    }

    @Test("a análise continuada dá os mesmos blocos e lê só o fim")
    func analysisResumesFromTheLastVersion() {
        let registry = ContentRendererRegistry.standard
        let block = "Parágrafo com `código`.\n\n"
        var text = String(repeating: block, count: 400)
        var content = registry.prepare(text)
        for _ in 0..<3 {
            text += block
            content = registry.prepare(text, after: content)
            #expect(content.value as? [MarkdownBlock] == MarkdownParser.parse(text))
        }
        #expect((content.progress as? MarkdownDocument)?.readBytes ?? .max < 200)
        // Mudança de formato ou de texto não aproveita nada do anterior.
        #expect(registry.prepare("só texto", after: content).renderer.format == .plain)
        #expect(registry.prepare("# Outro", after: content).value as? [MarkdownBlock] == [.heading(level: 1, text: "Outro")])
    }
}
