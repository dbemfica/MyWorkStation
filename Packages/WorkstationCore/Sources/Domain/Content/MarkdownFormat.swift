/// Reconhece markdown por marcação de bloco (títulos, listas, cercas, citações,
/// tabelas, regras) ou inline (negrito, código, links).
public struct MarkdownFormat: ContentFormat {
    public let id = ContentFormatID.markdown

    public init() {}

    public func matches(_ text: String) -> Bool {
        let lines = text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline)
        for (offset, line) in lines.enumerated() {
            switch MarkdownLine.classify(line) {
            case .heading, .fence, .rule, .quote, .bullet, .ordered: return true
            case .text, .blank:
                if offset + 1 < lines.count, line.contains("|"), MarkdownLine.tableAlignments(lines[offset + 1]) != nil {
                    return true
                }
            }
            if Self.hasInlineMarkup(line) { return true }
        }
        return false
    }

    /// Relê só as duas últimas linhas com texto do que já foi lido, que o fim novo pode completar: a última pode estar
    /// incompleta, e a anterior pode ser o cabeçalho de uma tabela.
    public func matches(_ text: String, after previous: String) -> Bool {
        matches(String(text.utf8.dropFirst(Self.settledBytes(previous))) ?? text)
    }

    static func settledBytes(_ text: String) -> Int {
        var text = text
        return text.withUTF8 { bytes in
            func isBreak(_ byte: UInt8) -> Bool { byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r") }
            var index = bytes.count
            for _ in 0..<2 {
                while index > 0, isBreak(bytes[index - 1]) { index -= 1 }
                while index > 0, !isBreak(bytes[index - 1]) { index -= 1 }
            }
            return index
        }
    }

    /// `**negrito**`, `` `código` `` ou `[texto](destino)`.
    static func hasInlineMarkup(_ line: Substring) -> Bool {
        hasPair(of: "**", in: line) || hasPair(of: "`", in: line) || hasLink(in: line)
    }

    private static func hasPair(of delimiter: String, in line: Substring) -> Bool {
        guard let open = line.range(of: delimiter) else { return false }
        let rest = line[open.upperBound...]
        guard let close = rest.range(of: delimiter) else { return false }
        return !rest[..<close.lowerBound].isEmpty
    }

    private static func hasLink(in line: Substring) -> Bool {
        guard let label = line.firstIndex(of: "["), let middle = line[label...].range(of: "](") else { return false }
        return line[middle.upperBound...].contains(")")
    }
}
