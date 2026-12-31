import Foundation

/// Diferença entre dois textos, linha a linha.
public enum TextDiff {
    public struct Line: Hashable, Sendable {
        /// `hidden` resume linhas iguais que ficaram longe das mudanças.
        public enum Kind: Hashable, Sendable { case same, added, removed, hidden }
        public var kind: Kind
        public var text: String
        /// Quantas linhas iguais um item `hidden` resume.
        public var hiddenCount: Int?
    }

    /// `context` limita as linhas iguais mostradas em volta de cada mudança; `nil` mostra todas.
    public static func lines(from old: String, to new: String, context: Int? = nil) -> [Line] {
        let before = split(old), after = split(new)
        let changes = after.difference(from: before)
        let removed = Set(changes.removals.map(\.offset)), inserted = Set(changes.insertions.map(\.offset))
        var lines: [Line] = []
        var i = 0, j = 0
        while i < before.count || j < after.count {
            if i < before.count, removed.contains(i) {
                lines.append(Line(kind: .removed, text: before[i]))
                i += 1
            } else if j < after.count, inserted.contains(j) {
                lines.append(Line(kind: .added, text: after[j]))
                j += 1
            } else {
                lines.append(Line(kind: .same, text: before[i]))
                i += 1
                j += 1
            }
        }
        return context.map { collapse(lines, around: $0) } ?? lines
    }

    private static func split(_ text: String) -> [String] {
        text.isEmpty ? [] : text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
    }

    private static func collapse(_ lines: [Line], around context: Int) -> [Line] {
        var visible = Array(repeating: false, count: lines.count)
        for index in lines.indices where lines[index].kind != .same {
            for near in max(0, index - context)...min(lines.count - 1, index + context) { visible[near] = true }
        }
        var result: [Line] = []
        var hidden = 0
        func close(_ result: inout [Line]) {
            if hidden > 0 { result.append(Line(kind: .hidden, text: hidden == 1 ? "1 linha igual" : "\(hidden) linhas iguais", hiddenCount: hidden)) }
            hidden = 0
        }
        for index in lines.indices {
            if visible[index] {
                close(&result)
                result.append(lines[index])
            } else {
                hidden += 1
            }
        }
        close(&result)
        return result
    }
}

private extension CollectionDifference.Change {
    var offset: Int {
        switch self {
        case .insert(let offset, _, _), .remove(let offset, _, _): offset
        }
    }
}
