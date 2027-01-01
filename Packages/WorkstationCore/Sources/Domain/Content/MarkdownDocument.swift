/// Markdown de uma resposta que cresce pelo fim. Guarda até onde os blocos já não mudam e só lê o resto.
public struct MarkdownDocument: Sendable {
    public let blocks: [MarkdownBlock]
    /// Bytes lidos para chegar a esta versão; usado pelos testes.
    public let readBytes: Int
    /// Começo do texto cujos blocos não mudam mais, e quantos são.
    private let settledText: Substring
    private let settledBlocks: Int

    public init(_ text: String) {
        self.init(text, settledBytes: 0, settled: [])
    }

    /// Blocos do texto novo. Se ele não continua o anterior, a leitura recomeça.
    public func updated(_ text: String) -> MarkdownDocument {
        guard text.hasBytes(of: settledText) else { return MarkdownDocument(text) }
        return MarkdownDocument(text, settledBytes: settledText.utf8.count, settled: blocks.prefix(settledBlocks))
    }

    private init(_ text: String, settledBytes: Int, settled: ArraySlice<MarkdownBlock>) {
        let start = text.utf8.index(text.startIndex, offsetBy: settledBytes)
        let rest = text[start...]
        let parsed = MarkdownParser.parseKeepingStarts(rest)
        blocks = settled + parsed.blocks
        readBytes = rest.utf8.count
        // O fim de um bloco é decidido até a segunda linha do seguinte, no cabeçalho de uma tabela. Com essas duas
        // linhas terminadas, nada que chegue depois muda os blocos anteriores.
        if let last = parsed.starts.lastIndex(where: { $0.line + 2 < parsed.lineCount }), last > 0 {
            settledText = text[..<parsed.starts[last].position]
            settledBlocks = settled.count + last
        } else {
            settledText = text[..<start]
            settledBlocks = settled.count
        }
    }
}
