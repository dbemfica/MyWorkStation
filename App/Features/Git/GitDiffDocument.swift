import SwiftUI
import Domain

/// Diff pronto para desenhar: linhas com cores de sintaxe, trechos trocados e pares lado a lado.
/// É preparado fora da thread principal, porque cresce com o arquivo.
struct GitDiffDocument: Sendable {
    /// Acima deste tamanho, em bytes, o diff não é exibido.
    static let maximumSize = 512_000

    struct Line: Sendable {
        let source: GitDiff.Line
        let text: AttributedString
    }

    struct Hunk: Sendable {
        let range: String
        let context: String
        let lines: [Line]
        let pairs: [GitDiffRows.Pair]
        let source: GitDiff.Hunk
        /// Posição e contexto na mesma linha.
        var title: String { context.isEmpty ? range : "\(range) \(context)" }
    }

    enum Row: Hashable, Sendable, Identifiable {
        case header(Int), line(hunk: Int, offset: Int), pair(hunk: Int, index: Int), editor(Int)
        var id: Row { self }
    }

    let patch: String
    let hunks: [Hunk]
    let totals: GitLineTotals
    let isBinary: Bool
    let isTooLarge: Bool
    let unifiedRows: [Row]
    let splitRows: [Row]
    /// Lado a lado com um editor por bloco; o que não dá para editar continua em linhas.
    let editableRows: [Row]
    let language: String
    /// Colunas da linha mais larga; define a largura rolável sem medir cada linha.
    let columns: Int

    static func prepare(_ patch: String, path: String) async -> GitDiffDocument {
        await Task.detached(priority: .userInitiated) { GitDiffDocument(patch, path: path) }.value
    }

    init(_ patch: String, path: String) {
        self.patch = patch
        isTooLarge = patch.utf8.count > Self.maximumSize
        let diff = isTooLarge ? nil : GitDiff(patch)
        isBinary = diff?.isBinary ?? false
        let sources = diff?.hunks ?? []
        totals = GitDiffRows.totals(sources)
        let language = SyntaxHighlighter.language(forPath: path)
        self.language = language
        let hunks = sources.map { Self.prepared($0, language: language) }
        self.hunks = hunks
        unifiedRows = hunks.indices.flatMap { hunk in
            [.header(hunk)] + hunks[hunk].lines.indices.map { .line(hunk: hunk, offset: $0) }
        }
        splitRows = hunks.indices.flatMap { hunk in
            [.header(hunk)] + hunks[hunk].pairs.indices.map { .pair(hunk: hunk, index: $0) }
        }
        editableRows = hunks.indices.flatMap { hunk in
            [.header(hunk)] + (hunks[hunk].source.isEditable ? [.editor(hunk)] : hunks[hunk].pairs.indices.map { .pair(hunk: hunk, index: $0) })
        }
        columns = sources.reduce(0) { $1.lines.reduce($0) { max($0, Self.columns($1.text)) } }
    }

    static func columns(_ text: String) -> Int {
        text.unicodeScalars.reduce(0) { $0 + ($1 == "\t" ? 8 : $1.value >= 0x1100 ? 2 : 1) }
    }

    private static func prepared(_ hunk: GitDiff.Hunk, language: String) -> Hunk {
        let pairs = GitDiffRows.pairs(hunk.lines)
        var texts = hunk.lines.map { AttributedString($0.text.last == "\r" ? String($0.text.dropLast()) : $0.text) }
        // Cada lado é lido inteiro, para comentários e textos de várias linhas saírem certos.
        for kind in [GitDiff.Kind.removed, .added] {
            let side = hunk.lines.indices.filter { hunk.lines[$0].kind == kind || hunk.lines[$0].kind == .context }
            for (offset, line) in zip(side, highlighted(side.map { String(texts[$0].characters) }, language: language)) { texts[offset] = line }
        }
        for pair in pairs {
            guard let old = pair.old, let new = pair.new, old != new else { continue }
            let words = GitWordDiff(old: String(texts[old].characters), new: String(texts[new].characters))
            mark(&texts[old], words.old, Palette.error.opacity(0.32))
            mark(&texts[new], words.new, Palette.success.opacity(0.28))
        }
        return Hunk(range: hunk.range, context: hunk.context,
                    lines: zip(hunk.lines, texts).map { Line(source: $0, text: $1) }, pairs: pairs, source: hunk)
    }

    /// Uma linha colorida para cada linha recebida; sem cor quando a linguagem é desconhecida ou o texto é grande.
    static func highlighted(_ lines: [String], language: String) -> [AttributedString] {
        let code = lines.joined(separator: "\n")
        guard code.utf8.count <= SyntaxHighlighter.maximumSize, let tokens = SyntaxHighlighter.tokens(code, language: language) else {
            return lines.map { AttributedString($0) }
        }
        let result = colored(tokens)
        return result.count == lines.count ? result : lines.map { AttributedString($0) }
    }

    private static func colored(_ tokens: [SyntaxHighlighter.Token]) -> [AttributedString] {
        var lines = [AttributedString()]
        for token in tokens {
            var attributes = AttributeContainer()
            attributes.swiftUI.foregroundColor = token.kind.color
            for (index, part) in token.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                if index > 0 { lines.append(AttributedString()) }
                if !part.isEmpty { lines[lines.count - 1].append(AttributedString(String(part), attributes: attributes)) }
            }
        }
        return lines
    }

    private static func mark(_ text: inout AttributedString, _ ranges: [Range<Int>], _ color: Color) {
        let count = text.characters.count
        for range in ranges where range.upperBound <= count {
            let start = text.index(text.startIndex, offsetByCharacters: range.lowerBound)
            let end = text.index(start, offsetByCharacters: range.count)
            text[start..<end].swiftUI.backgroundColor = color
        }
    }
}
