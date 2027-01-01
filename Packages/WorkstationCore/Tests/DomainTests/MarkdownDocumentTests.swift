import Testing
@testable import Domain

/// A resposta cresce pelo fim: só o que ainda pode mudar é lido de novo, e o resultado é o do parser completo.
@Suite("Leitura continuada de markdown")
struct MarkdownDocumentTests {
    static let samples = [
        "# Título\n\nTexto **negrito** 🙂 e [link](https://exemplo.test)\ncontinua\n\n- a\n  - b\n\n- c\n\n  recuado\n\ntexto\n\n> citação\n> mais\n\nfim\n",
        "a | b\n|---|---|\n| 1 | 2 |\n\nx | y\n--|--\n1 | 2\ntexto\n\n1. um\n2. dois\n\n\n3. três\n- outro\n* mais\n",
        "antes\n\n```swift\n\tlet a = 1\n\n# não é título\n```\ndepois\n~~~\naberta\n\n- x\n",
        "- ```\n  código\n\n  ```\n- b\n---\n***\nfim | tabela\n| - | - |\n",
        "linha\r\noutra\r\n\r\n# Título\r\n\r\n- a\r\n- b\r\n",
    ]

    @Test("cada trecho acrescentado dá os mesmos blocos do parser completo", arguments: samples, [1, 2, 3, 7])
    func everyStepMatchesTheFullParser(text: String, step: Int) {
        var document = MarkdownDocument("")
        let scalars = Array(text.unicodeScalars)
        for end in stride(from: 0, through: scalars.count, by: step) {
            var prefix = String.UnicodeScalarView()
            prefix.append(contentsOf: scalars[..<end])
            let partial = String(prefix)
            document = document.updated(partial)
            #expect(document.blocks == MarkdownParser.parse(partial), "prefixo de \(end)")
        }
    }

    @Test("texto reescrito é lido desde o começo")
    func rewrittenTextStartsOver() {
        let document = MarkdownDocument("# Um\n\ntexto\n\nmais\n\nfim\n")
        for text in ["# Dois\n\ntexto\n\nmais\n\nfim\n\noutro", "# Um", ""] {
            #expect(document.updated(text).blocks == MarkdownParser.parse(text))
        }
    }

    @Test("um bloco novo lê o mesmo tanto numa resposta curta e numa longa")
    func readingDoesNotGrowWithTheText() {
        let block = "Parágrafo de exemplo com `código`.\n\n"
        let read = [20, 20_000].map { count in
            let text = String(repeating: block, count: count)
            return MarkdownDocument(text).updated(text + block).readBytes
        }
        #expect(read[0] == read[1])
        #expect(read[1] <= block.utf8.count * 4)
    }

    @Test("o formato de um texto que cresce é o da leitura completa", arguments: samples + [
        "só texto\n\ncoluna a | coluna b\n\n| --- | --- |\n", "um `código\naberto` e\nfechado `aqui` já\n", "x\n\n-\n- a\n", "a\r\n**b\r\n**c** d",
    ])
    func growingTextKeepsTheDetectedFormat(text: String) {
        let registry = ContentFormatRegistry.standard
        var previous = "", format = registry.detect("")
        for end in text.indices.dropFirst() {
            let partial = String(text[..<end])
            format = registry.detect(partial, after: previous, detectedAs: format)
            #expect(format == registry.detect(partial), "prefixo de \(partial.count)")
            previous = partial
        }
        // Texto reescrito não aproveita a leitura anterior.
        #expect(registry.detect("# Título\n\n\n\nfim\n\nfim", after: "texto\n\nfim\n\nfim", detectedAs: .plain) == .markdown)
    }

    @Test("reconhecer o formato relê só as duas últimas linhas")
    func formatDetectionReadsOnlyTheEnd() {
        let text = String(repeating: "Frase de exemplo.\n\n", count: 5_000)
        #expect(text.utf8.count - MarkdownFormat.settledBytes(text) < 50)
    }
}
