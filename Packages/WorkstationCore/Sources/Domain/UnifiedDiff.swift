import Foundation

/// Monta o diff unificado (formato do `git diff`) quando o provedor informa os textos em vez do patch.
public enum UnifiedDiff {
    private static let context = 3
    /// Acima disto, o trecho alterado é mostrado como substituição inteira: comparar cada linha ficaria caro.
    private static let comparisonLimit = 2_000

    private enum Line {
        case same(Substring), removed(Substring), added(Substring)

        var isChange: Bool { if case .same = self { false } else { true } }
        var text: String {
            switch self {
            case .same(let line): " \(line)"
            case .removed(let line): "-\(line)"
            case .added(let line): "+\(line)"
            }
        }
    }

    public static func header(_ path: String) -> String { "diff --git a/\(path) b/\(path)" }

    /// Caminho relativo à pasta da sessão, quando o arquivo está dentro dela.
    public static func relativePath(_ path: String, to folder: String?) -> String {
        guard let folder, !folder.isEmpty else { return path }
        let prefix = folder.hasSuffix("/") ? folder : folder + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }

    /// `old` nulo é um arquivo criado; `new` nulo, um arquivo apagado. Sem linhas diferentes, devolve `nil`.
    public static func patch(path: String, old: String?, new: String?) -> String? {
        let lines = compare(lines(old ?? ""), lines(new ?? ""))
        var parts = [header(path)]
        if old == nil { parts.append("new file mode 100644") }
        if new == nil { parts.append("deleted file mode 100644") }
        let hunks = hunks(lines)
        guard !hunks.isEmpty || (old == nil) != (new == nil) else { return nil }
        return (parts + hunks).joined(separator: "\n")
    }

    private static func lines(_ text: String) -> [Substring] {
        // `\r\n` é um único caractere em Swift.
        var lines = text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" }
        if lines.last?.isEmpty == true { lines.removeLast() }
        return lines
    }

    private static func compare(_ old: [Substring], _ new: [Substring]) -> [Line] {
        let limit = min(old.count, new.count)
        var start = 0
        while start < limit, old[start] == new[start] { start += 1 }
        var end = 0
        while end < limit - start, old[old.count - 1 - end] == new[new.count - 1 - end] { end += 1 }
        let before = Array(old[start..<(old.count - end)]), after = Array(new[start..<(new.count - end)])

        var middle: [Line] = []
        if before.count + after.count > comparisonLimit {
            middle = before.map(Line.removed) + after.map(Line.added)
        } else {
            var removed: Set<Int> = [], added: Set<Int> = []
            for change in after.difference(from: before) {
                switch change {
                case .remove(let offset, _, _): removed.insert(offset)
                case .insert(let offset, _, _): added.insert(offset)
                }
            }
            var i = 0, j = 0
            while i < before.count || j < after.count {
                if removed.contains(i) {
                    middle.append(.removed(before[i]))
                    i += 1
                } else if added.contains(j) {
                    middle.append(.added(after[j]))
                    j += 1
                } else {
                    middle.append(.same(before[i]))
                    i += 1
                    j += 1
                }
            }
        }
        return old.prefix(start).map(Line.same) + middle + old.suffix(end).map(Line.same)
    }

    private static func hunks(_ lines: [Line]) -> [String] {
        var ranges: [Range<Int>] = []
        for index in lines.indices where lines[index].isChange {
            let range = max(0, index - context)..<min(lines.count, index + context + 1)
            if let last = ranges.last, range.lowerBound <= last.upperBound {
                ranges[ranges.count - 1] = last.lowerBound..<range.upperBound
            } else {
                ranges.append(range)
            }
        }
        var hunks: [String] = []
        var position = 0, oldLine = 0, newLine = 0
        func count(_ slice: ArraySlice<Line>) -> (old: Int, new: Int) {
            slice.reduce(into: (old: 0, new: 0)) { total, line in
                switch line {
                case .same: total.old += 1; total.new += 1
                case .removed: total.old += 1
                case .added: total.new += 1
                }
            }
        }
        for range in ranges {
            let skipped = count(lines[position..<range.lowerBound])
            oldLine += skipped.old
            newLine += skipped.new
            let size = count(lines[range])
            // Sem linhas de um lado, o formato aponta para a linha anterior.
            hunks.append("@@ -\(size.old == 0 ? oldLine : oldLine + 1),\(size.old) +\(size.new == 0 ? newLine : newLine + 1),\(size.new) @@")
            hunks += lines[range].map(\.text)
            oldLine += size.old
            newLine += size.new
            position = range.upperBound
        }
        return hunks
    }
}
