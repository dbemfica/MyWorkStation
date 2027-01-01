/// Converte markdown em blocos. Tolerante a texto incompleto, porque o parser
/// roda enquanto a resposta ainda chega: uma cerca de código aberta vira bloco
/// de código até o fim do texto.
public enum MarkdownParser {
    public static func parse(_ text: String) -> [MarkdownBlock] {
        let lines = text
            .replacingOccurrences(of: "\t", with: "    ")
            .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        return blocks(in: lines[...])
    }

    /// Os blocos e a linha em que cada um começa, com a posição dela em `text`.
    static func parseKeepingStarts(_ text: Substring) -> (blocks: [MarkdownBlock], starts: [(line: Int, position: String.Index)], lineCount: Int) {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let expanded = lines.map { $0.utf8.contains(UInt8(ascii: "\t")) ? Substring($0.replacingOccurrences(of: "\t", with: "    ")) : $0 }
        var starts: [Int] = []
        let blocks = blocks(in: expanded[...]) { starts.append($0) }
        return (blocks, starts.map { ($0, lines[$0].startIndex) }, lines.count)
    }

    /// `onStart` recebe a primeira linha de cada bloco devolvido, na mesma ordem.
    private static func blocks(in lines: ArraySlice<Substring>, onStart: (Int) -> Void = { _ in }) -> [MarkdownBlock] {
        var result: [MarkdownBlock] = []
        var paragraph: [String] = []
        var paragraphStart = lines.startIndex
        var index = lines.startIndex

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            onStart(paragraphStart)
            result.append(.paragraph(paragraph.joined(separator: "\n")))
            paragraph = []
        }

        while index < lines.endIndex {
            let line = lines[index]
            switch MarkdownLine.classify(line) {
            case .blank:
                flushParagraph()
                index += 1
            case let .heading(level, text):
                flushParagraph()
                onStart(index)
                result.append(.heading(level: level, text: text))
                index += 1
            case let .fence(marker, length, info):
                flushParagraph()
                onStart(index)
                let (block, next) = codeBlock(in: lines, from: index, marker: marker, length: length, info: info)
                result.append(block)
                index = next
            case .rule:
                flushParagraph()
                onStart(index)
                result.append(.thematicBreak)
                index += 1
            case .quote:
                flushParagraph()
                onStart(index)
                var inner: [Substring] = []
                while index < lines.endIndex, case let .quote(rest) = MarkdownLine.classify(lines[index]) {
                    inner.append(Substring(rest))
                    index += 1
                }
                result.append(.quote(blocks(in: inner[...])))
            case .bullet, .ordered:
                flushParagraph()
                onStart(index)
                let (block, next) = list(in: lines, from: index)
                result.append(block)
                index = next
            case let .text(text):
                if index + 1 < lines.endIndex, line.contains("|"),
                   let alignments = MarkdownLine.tableAlignments(lines[index + 1]) {
                    flushParagraph()
                    onStart(index)
                    let (block, next) = table(in: lines, from: index, alignments: alignments)
                    result.append(block)
                    index = next
                } else {
                    if paragraph.isEmpty { paragraphStart = index }
                    paragraph.append(text)
                    index += 1
                }
            }
        }
        flushParagraph()
        return result
    }

    private static func codeBlock(
        in lines: ArraySlice<Substring>, from start: Int, marker: Character, length: Int, info: String
    ) -> (MarkdownBlock, Int) {
        var code: [Substring] = []
        var index = start + 1
        let fenceIndent = MarkdownLine.indent(of: lines[start])
        while index < lines.endIndex {
            if case let .fence(closer, closerLength, closerInfo) = MarkdownLine.classify(lines[index]),
               closer == marker, closerLength >= length, closerInfo.isEmpty {
                index += 1
                break
            }
            // Preserva a indentação relativa à cerca de abertura.
            let remove = min(fenceIndent, MarkdownLine.indent(of: lines[index]))
            code.append(lines[index].dropFirst(remove))
            index += 1
        }
        let language = info.split(separator: " ").first.map(String.init)
        return (.codeBlock(language: language, code: code.joined(separator: "\n")), index)
    }

    private static func table(
        in lines: ArraySlice<Substring>, from start: Int, alignments: [MarkdownTableAlignment]
    ) -> (MarkdownBlock, Int) {
        let columns = alignments.count
        func normalized(_ line: Substring) -> [String] {
            var cells = MarkdownLine.tableCells(line)
            if cells.count > columns { cells = Array(cells.prefix(columns)) }
            while cells.count < columns { cells.append("") }
            return cells
        }
        var rows: [[String]] = []
        var index = start + 2
        while index < lines.endIndex, lines[index].contains("|"), MarkdownLine.classify(lines[index]) != .blank {
            rows.append(normalized(lines[index]))
            index += 1
        }
        return (.table(header: normalized(lines[start]), alignments: alignments, rows: rows), index)
    }

    private static func list(in lines: ArraySlice<Substring>, from start: Int) -> (MarkdownBlock, Int) {
        let first = MarkdownLine.classify(lines[start])
        let base: Int
        let ordered: Bool
        let startNumber: Int
        switch first {
        case let .bullet(indent, _): (base, ordered, startNumber) = (indent, false, 1)
        case let .ordered(indent, number, _): (base, ordered, startNumber) = (indent, true, number)
        default: return (.paragraph(String(lines[start])), start + 1)
        }

        /// Item do mesmo nível e do mesmo tipo da lista em construção.
        func itemRest(_ line: MarkdownLine) -> (text: String, markerWidth: Int)? {
            switch line {
            case let .bullet(indent, text) where indent == base && !ordered: (text, line.markerWidth)
            case let .ordered(indent, _, text) where indent == base && ordered: (text, line.markerWidth)
            default: nil
            }
        }
        func nextNonBlank(after index: Int) -> Int? {
            var next = index
            while next < lines.endIndex, MarkdownLine.classify(lines[next]) == .blank { next += 1 }
            return next < lines.endIndex ? next : nil
        }

        var items: [MarkdownListItem] = []
        var index = start
        while index < lines.endIndex, let (firstText, width) = itemRest(MarkdownLine.classify(lines[index])) {
            var raw: [Substring] = [Substring(firstText)]
            index += 1
            while index < lines.endIndex {
                let line = lines[index]
                if MarkdownLine.classify(line) == .blank {
                    // Linha em branco só continua o item se o conteúdo seguinte estiver recuado.
                    guard let next = nextNonBlank(after: index), MarkdownLine.indent(of: lines[next]) > base else { break }
                    raw.append(contentsOf: lines[index..<next].map { _ in Substring("") })
                    index = next
                    continue
                }
                guard MarkdownLine.indent(of: line) > base else { break }
                raw.append(line.dropFirst(min(MarkdownLine.indent(of: line), base + width)))
                index += 1
            }

            var task: MarkdownListItem.Task?
            if let marker = raw[0].prefix(4).lowercased() as String?, marker == "[ ] " || marker == "[x] " {
                task = marker == "[x] " ? .done : .open
                raw[0] = raw[0].dropFirst(4)
            }
            var children = blocks(in: raw[...])
            var text = ""
            if case let .paragraph(paragraph)? = children.first {
                text = paragraph
                children.removeFirst()
            }
            items.append(MarkdownListItem(text: text, task: task, children: children))

            // Linhas em branco entre itens do mesmo nível não encerram a lista.
            if let next = nextNonBlank(after: index), next > index,
               itemRest(MarkdownLine.classify(lines[next])) != nil {
                index = next
            }
        }
        return (.list(ordered: ordered, start: startNumber, items: items), index)
    }
}
