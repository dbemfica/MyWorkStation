/// Organização das linhas de um bloco para desenhar o diff.
public enum GitDiffRows {
    /// Posições, no bloco, das linhas que ficam lado a lado.
    public struct Pair: Hashable, Sendable {
        public let old: Int?
        public let new: Int?
    }

    public static func pairs(_ lines: [GitDiff.Line]) -> [Pair] {
        var pairs: [Pair] = []
        var removed: [Int] = []
        var added: [Int] = []

        func flush() {
            for index in 0..<max(removed.count, added.count) {
                pairs.append(Pair(old: index < removed.count ? removed[index] : nil,
                                  new: index < added.count ? added[index] : nil))
            }
            removed.removeAll(keepingCapacity: true)
            added.removeAll(keepingCapacity: true)
        }

        for (offset, line) in lines.enumerated() {
            switch line.kind {
            case .removed: removed.append(offset)
            case .added: added.append(offset)
            // "Sem quebra no fim" fala da linha anterior e fica do lado dela.
            case .note where offset > 0 && lines[offset - 1].kind == .removed: removed.append(offset)
            case .note where offset > 0 && lines[offset - 1].kind == .added: added.append(offset)
            case .context, .note:
                flush()
                pairs.append(Pair(old: offset, new: offset))
            }
        }
        flush()
        return pairs
    }

    public static func totals(_ hunks: [GitDiff.Hunk]) -> GitLineTotals {
        var added = 0, removed = 0
        for hunk in hunks {
            for line in hunk.lines {
                if line.kind == .added { added += 1 } else if line.kind == .removed { removed += 1 }
            }
        }
        return GitLineTotals(added: added, removed: removed)
    }
}

extension GitDiff.Hunk {
    /// "@@ -1,4 +1,6 @@", sem o trecho de contexto.
    public var range: String { header.components.range }
    /// Função ou tipo em volta do bloco, quando o Git informa.
    public var context: String { header.components.context }
}

private extension String {
    var components: (range: String, context: String) {
        let fields = split(separator: " ", maxSplits: 4, omittingEmptySubsequences: false)
        guard fields.count >= 4, fields[3] == "@@" else { return (self, "") }
        return (fields[0...3].joined(separator: " "), fields.count > 4 ? String(fields[4].prefix { $0 != "\r" }) : "")
    }
}

/// Trechos que mudaram entre duas versões de uma linha, em posições de caractere.
public struct GitWordDiff: Sendable {
    public let old: [Range<Int>]
    public let new: [Range<Int>]

    /// Acima deste número de palavras no miolo, a comparação custaria caro e o miolo inteiro é destacado.
    private static let maximumWords = 200

    public init(old oldText: String, new newText: String) {
        let old = Self.words(oldText), new = Self.words(newText)
        var start = 0
        while start < old.count, start < new.count, old[start].text == new[start].text { start += 1 }
        var oldEnd = old.count, newEnd = new.count
        while oldEnd > start, newEnd > start, old[oldEnd - 1].text == new[newEnd - 1].text { oldEnd -= 1; newEnd -= 1 }
        var oldChanged = Set(start..<oldEnd), newChanged = Set(start..<newEnd)
        if oldChanged.count <= Self.maximumWords, newChanged.count <= Self.maximumWords {
            for (a, b) in Self.common(old, start..<oldEnd, new, start..<newEnd) {
                oldChanged.remove(a)
                newChanged.remove(b)
            }
        }
        // Quase nada em comum: é outra linha, e destacar tudo não ajuda.
        func kept(_ words: [Word], _ changed: Set<Int>) -> Int {
            words.indices.reduce(0) { $0 + (changed.contains($1) || !words[$1].isName ? 0 : words[$1].range.count) }
        }
        let names = max(1, max(kept(old, []), kept(new, [])))
        guard kept(old, oldChanged) * 4 >= names else {
            self.old = []
            self.new = []
            return
        }
        self.old = Self.ranges(old, oldChanged)
        self.new = Self.ranges(new, newChanged)
    }

    private struct Word {
        let text: Substring
        let range: Range<Int>
        let isName: Bool
        let isSpace: Bool
    }

    private static func words(_ text: String) -> [Word] {
        var words: [Word] = []
        var index = text.startIndex
        var position = 0
        while index < text.endIndex {
            let start = index, first = position
            let isName = text[index].isWordPart
            repeat {
                index = text.index(after: index)
                position += 1
            } while isName && index < text.endIndex && text[index].isWordPart
            words.append(Word(text: text[start..<index], range: first..<position, isName: isName, isSpace: text[start].isWhitespace))
        }
        return words
    }

    private static func common(_ old: [Word], _ a: Range<Int>, _ new: [Word], _ b: Range<Int>) -> [(Int, Int)] {
        guard !a.isEmpty, !b.isEmpty else { return [] }
        let width = b.count + 1
        var lengths = [Int](repeating: 0, count: (a.count + 1) * width)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                lengths[i * width + j] = old[a.lowerBound + i].text == new[b.lowerBound + j].text
                    ? lengths[(i + 1) * width + j + 1] + 1 : max(lengths[(i + 1) * width + j], lengths[i * width + j + 1])
            }
        }
        var result: [(Int, Int)] = []
        var i = 0, j = 0
        while i < a.count, j < b.count {
            if old[a.lowerBound + i].text == new[b.lowerBound + j].text {
                result.append((a.lowerBound + i, b.lowerBound + j))
                i += 1
                j += 1
            } else if lengths[(i + 1) * width + j] >= lengths[i * width + j + 1] { i += 1 } else { j += 1 }
        }
        return result
    }

    /// Junta palavras vizinhas, inclusive separadas só por espaço.
    private static func ranges(_ words: [Word], _ changed: Set<Int>) -> [Range<Int>] {
        var result: [Range<Int>] = []
        var last: Int?
        for index in words.indices where changed.contains(index) {
            if let last, words[(last + 1)..<index].allSatisfy(\.isSpace) {
                result[result.count - 1] = result[result.count - 1].lowerBound..<words[index].range.upperBound
            } else { result.append(words[index].range) }
            last = index
        }
        return result
    }
}

private extension Character {
    var isWordPart: Bool { isLetter || isNumber || self == "_" }
}
