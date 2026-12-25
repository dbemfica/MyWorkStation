/// Classificação de uma linha de markdown, compartilhada pelo detector de formato e pelo parser.
enum MarkdownLine: Equatable {
    case blank
    case heading(level: Int, text: String)
    case fence(marker: Character, length: Int, info: String)
    case rule
    case quote(String)
    case bullet(indent: Int, text: String)
    case ordered(indent: Int, number: Int, text: String)
    case text(String)

    static func indent(of line: Substring) -> Int {
        line.prefix { $0 == " " }.count
    }

    /// Largura do marcador mais o espaço, usada para recuar o conteúdo de um item.
    var markerWidth: Int {
        switch self {
        case .bullet: 2
        case let .ordered(_, number, _): String(number).count + 2
        default: 0
        }
    }

    static func classify(_ line: Substring) -> MarkdownLine {
        let indent = indent(of: line)
        let body = line.dropFirst(indent)
        guard let first = body.first, !body.allSatisfy(\.isWhitespace) else { return .blank }

        switch first {
        case "#":
            let level = body.prefix { $0 == "#" }.count
            let rest = body.dropFirst(level)
            if (1...6).contains(level), rest.first == " " {
                var text = rest.trimmingSpaces()
                // Remove a sequência de fechamento: "## Título ##".
                var stripped = text
                while stripped.last == "#" { stripped.removeLast() }
                if stripped.isEmpty || stripped.last == " " { text = stripped.trimmingSpaces() }
                if !text.isEmpty { return .heading(level: level, text: String(text)) }
            }
        case "`", "~":
            let length = body.prefix { $0 == first }.count
            let info = body.dropFirst(length).trimmingSpaces()
            if length >= 3, first == "~" || !info.contains("`") {
                return .fence(marker: first, length: length, info: String(info))
            }
        case ">":
            var rest = body.dropFirst()
            if rest.first == " " { rest = rest.dropFirst() }
            return .quote(String(rest))
        default: break
        }

        if isRule(body) { return .rule }
        if "-*+".contains(first), body.dropFirst().first == " " {
            let text = body.dropFirst(2).trimmingSpaces()
            if !text.isEmpty { return .bullet(indent: indent, text: String(text)) }
        }
        let digits = body.prefix { $0.isASCII && $0.isNumber }
        if (1...9).contains(digits.count) {
            let rest = body.dropFirst(digits.count)
            if let mark = rest.first, mark == "." || mark == ")", rest.dropFirst().first == " " {
                let text = rest.dropFirst(2).trimmingSpaces()
                if !text.isEmpty, let number = Int(digits) {
                    return .ordered(indent: indent, number: number, text: String(text))
                }
            }
        }
        return .text(String(body.trimmingSpaces()))
    }

    /// Três ou mais `-`, `*` ou `_` iguais, com espaços opcionais entre eles.
    private static func isRule(_ body: Substring) -> Bool {
        let marks = body.filter { $0 != " " }
        guard marks.count >= 3, let mark = marks.first, "-*_".contains(mark) else { return false }
        return marks.allSatisfy { $0 == mark }
    }

    // MARK: Tabelas

    /// Linha separadora de cabeçalho de tabela, como `| --- | :-: |`.
    static func tableAlignments(_ line: Substring) -> [MarkdownTableAlignment]? {
        guard line.contains("|") else { return nil }
        let cells = tableCells(line)
        guard !cells.isEmpty else { return nil }
        var result: [MarkdownTableAlignment] = []
        for cell in cells {
            let dashes = cell.drop { $0 == ":" }.reversed().drop { $0 == ":" }
            guard dashes.count >= 1, dashes.allSatisfy({ $0 == "-" }), cell.count >= 3 || cell.contains(":") else { return nil }
            switch (cell.hasPrefix(":"), cell.hasSuffix(":")) {
            case (true, true): result.append(.center)
            case (false, true): result.append(.trailing)
            default: result.append(.leading)
            }
        }
        return result
    }

    static func tableCells(_ line: Substring) -> [String] {
        let text = line.trimmingSpaces()
        var cells: [String] = []
        var current = ""
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            let next = text.index(after: index)
            if character == "\\", next < text.endIndex, text[next] == "|" {
                current.append("|")
                index = text.index(after: next)
                continue
            }
            if character == "|" {
                cells.append(current.trimmingSpaces())
                current = ""
            } else {
                current.append(character)
            }
            index = next
        }
        cells.append(current.trimmingSpaces())
        if text.hasPrefix("|") { cells.removeFirst() }
        if text.hasSuffix("|"), !text.hasSuffix("\\|"), !cells.isEmpty { cells.removeLast() }
        return cells
    }
}

extension StringProtocol {
    func trimmingSpaces() -> String {
        var slice = Substring(self)
        while slice.first?.isWhitespace == true { slice = slice.dropFirst() }
        while slice.last?.isWhitespace == true { slice = slice.dropLast() }
        return String(slice)
    }

}
