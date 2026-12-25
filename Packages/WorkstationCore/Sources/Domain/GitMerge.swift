/// Lado de um conflito. Num rebase, `current` é a base nova e `incoming` é o commit reaplicado.
public enum GitMergeSide: CaseIterable, Hashable, Sendable {
    case current, incoming
    public var other: GitMergeSide { self == .current ? .incoming : .current }
}

/// Mesclagem de um arquivo em conflito, dividida em trechos que esperam uma decisão.
/// As linhas guardam a própria quebra, então CRLF e a última linha sem quebra se mantêm.
public struct GitMerge: Equatable, Sendable {
    public enum Kind: Hashable, Sendable { case common, change(GitMergeSide), conflict }
    public enum Decision: Sendable { case applied, ignored }

    public struct Chunk: Identifiable, Equatable, Sendable {
        public let id: Int
        public let kind: Kind
        public let base: [String]
        let current: [String]
        let incoming: [String]
        public internal(set) var result: [String]
        public internal(set) var decisions: [GitMergeSide: Decision] = [:]
        public internal(set) var isEdited = false

        public func lines(_ side: GitMergeSide) -> [String] { side == .current ? current : incoming }

        /// Lados que precisam de uma decisão.
        public var sides: [GitMergeSide] {
            switch kind {
            case .common: []
            case .change(let side): [side]
            case .conflict: GitMergeSide.allCases
            }
        }
        public var isResolved: Bool { sides.allSatisfy { decisions[$0] != nil } }
    }

    public private(set) var chunks: [Chunk]
    private let lineEnding: String

    public init(base: String?, current: String, incoming: String) {
        let a = Self.lines(current), b = Self.lines(incoming)
        lineEnding = (a.first ?? b.first)?.hasSuffix("\r\n") == true ? "\r\n" : "\n"
        var ids: [String: Int] = [:]
        func numbers(_ lines: [String]) -> [Int] {
            lines.map { line in
                if let known = ids[line] { return known }
                ids[line] = ids.count
                return ids.count - 1
            }
        }
        let aNumbers = numbers(a), bNumbers = numbers(b)
        // Sem ancestral, as linhas iguais nos dois lados fazem o papel da base.
        let o: [String]
        if let base { o = Self.lines(base) } else {
            let shared = LineMatches.find(aNumbers[...], bNumbers[...])
            o = a.indices.filter { shared[$0] != nil }.map { a[$0] }
        }
        let oNumbers = numbers(o)
        let inA = LineMatches.find(oNumbers[...], aNumbers[...]), inB = LineMatches.find(oNumbers[...], bNumbers[...])

        let hasAncestor = base != nil
        var chunks: [Chunk] = []
        func append(_ base: ArraySlice<String>, _ current: ArraySlice<String>, _ incoming: ArraySlice<String>) {
            guard !(base.isEmpty && current.isEmpty && incoming.isEmpty) else { return }
            var kind: Kind = current == incoming ? .common : incoming == base ? .change(.current)
                : current == base ? .change(.incoming) : .conflict
            // Sem ancestral não dá para saber quem mudou: toda diferença é conflito.
            if case .change = kind, !hasAncestor { kind = .conflict }
            chunks.append(Chunk(id: chunks.count, kind: kind, base: Array(base), current: Array(current), incoming: Array(incoming),
                                result: Array(kind == .common ? current : base)))
        }
        var i = 0, x = 0, y = 0
        while i < o.count || x < a.count || y < b.count {
            let start = i
            while i < o.count, inA[i] == x + i - start, inB[i] == y + i - start { i += 1 }
            if i > start {
                append(o[start..<i], a[x..<(x + i - start)], b[y..<(y + i - start)])
                x += i - start
                y += i - start
                continue
            }
            var next = i
            while next < o.count, inA[next] == nil || inB[next] == nil { next += 1 }
            let nextA = next < o.count ? inA[next]! : a.count, nextB = next < o.count ? inB[next]! : b.count
            append(o[i..<next], a[x..<nextA], b[y..<nextB])
            (i, x, y) = (next, nextA, nextB)
        }
        self.chunks = chunks
    }

    // MARK: - Progresso

    public var conflictCount: Int { chunks.count { $0.kind == .conflict } }
    public var resolvedConflicts: Int { chunks.count { $0.kind == .conflict && $0.isResolved } }
    public var pendingChanges: Int { chunks.count { $0.kind != .conflict && !$0.isResolved } }
    public var isComplete: Bool { chunks.allSatisfy(\.isResolved) }

    public var text: String {
        var text = ""
        for chunk in chunks where !chunk.result.isEmpty {
            // Uma última linha sem quebra pode ter vindo parar no meio do arquivo.
            if let last = text.utf8.last, last != 0x0A { text += lineEnding }
            text += Self.joined(chunk.result, lineEnding)
        }
        return text
    }

    /// Número da primeira linha de cada trecho no resultado.
    public var resultStarts: [Int] {
        var next = 1
        return chunks.map { chunk in
            defer { next += chunk.result.count }
            return next
        }
    }

    // MARK: - Decisões

    /// O primeiro lado aplicado substitui a base; o segundo, ou o que vier depois de uma edição, entra no fim.
    public mutating func apply(_ side: GitMergeSide, to id: Int) {
        guard chunks.indices.contains(id), chunks[id].sides.contains(side), chunks[id].decisions[side] != .applied else { return }
        let keeps = chunks[id].isEdited || chunks[id].decisions.values.contains(.applied)
        chunks[id].result = (keeps ? chunks[id].result : []) + chunks[id].lines(side)
        chunks[id].decisions[side] = .applied
    }

    public mutating func ignore(_ side: GitMergeSide, in id: Int) {
        guard chunks.indices.contains(id), chunks[id].sides.contains(side), chunks[id].decisions[side] == nil else { return }
        chunks[id].decisions[side] = .ignored
    }

    /// Troca o texto do trecho. Não conta como decisão: `confirm` encerra o que foi escrito à mão.
    public mutating func edit(_ id: Int, text: String) {
        guard chunks.indices.contains(id), chunks[id].kind != .common, text != editableText(id) else { return }
        var lines = Self.lines(text).map { Self.withoutEnding($0) + lineEnding }
        // O editor mostra o trecho sem a quebra final, que só falta de verdade no fim do arquivo.
        if text.utf8.last == 0x0A { lines.append(lineEnding) }
        chunks[id].result = lines
        chunks[id].isEdited = true
    }

    public mutating func confirm(_ id: Int) {
        guard chunks.indices.contains(id) else { return }
        for side in chunks[id].sides where chunks[id].decisions[side] == nil { chunks[id].decisions[side] = .ignored }
    }

    /// Aplica as mudanças sem conflito ainda pendentes, de um lado ou dos dois.
    public mutating func applyChanges(from side: GitMergeSide? = nil) {
        for chunk in chunks {
            guard case .change(let owner) = chunk.kind, !chunk.isResolved, side == nil || side == owner else { continue }
            apply(owner, to: chunk.id)
        }
    }

    /// Fica com a versão inteira de um lado.
    public mutating func accept(_ side: GitMergeSide) {
        for index in chunks.indices where chunks[index].kind != .common {
            chunks[index].result = chunks[index].lines(side)
            chunks[index].isEdited = false
            for owner in chunks[index].sides { chunks[index].decisions[owner] = owner == side ? .applied : .ignored }
        }
    }

    /// Texto do trecho para edição, com `\n` entre as linhas e sem a quebra final.
    public func editableText(_ id: Int) -> String { chunks[id].result.map(Self.withoutEnding).joined(separator: "\n") }

    // MARK: - Linhas

    /// Divide mantendo a quebra em cada linha. Lê bytes: para o Swift, `\r\n` é um caractere só.
    static func lines(_ text: String) -> [String] {
        text.utf8.split(separator: 0x0A, omittingEmptySubsequences: false).compactMap { part in
            let hasBreak = part.endIndex != text.utf8.endIndex
            return hasBreak || !part.isEmpty ? String(decoding: part, as: UTF8.self) + (hasBreak ? "\n" : "") : nil
        }
    }

    public static func withoutEnding(_ line: String) -> String {
        guard line.utf8.last == 0x0A else { return line }
        let body = line.unicodeScalars.dropLast()
        return String(body.last == "\r" ? body.dropLast() : body)
    }

    private static func joined(_ lines: [String], _ lineEnding: String) -> String {
        lines.enumerated().map { $0.offset < lines.count - 1 && $0.element.utf8.last != 0x0A ? $0.element + lineEnding : $0.element }.joined()
    }
}

/// Linhas correspondentes entre duas versões, em ordem crescente.
private enum LineMatches {
    /// Acima disto a comparação exata gasta memória demais; as linhas únicas dividem o trecho antes.
    private static let exactLimit = 2000

    /// Para cada linha de `a`, a posição dela em `b`.
    static func find(_ a: ArraySlice<Int>, _ b: ArraySlice<Int>) -> [Int?] {
        var matches = [Int?](repeating: nil, count: a.count)
        var pending = [(a, b)]
        while var (a, b) = pending.popLast() {
            while let first = a.first, first == b.first { matches[a.startIndex] = b.startIndex; a.removeFirst(); b.removeFirst() }
            while let last = a.last, last == b.last { matches[a.endIndex - 1] = b.endIndex - 1; a.removeLast(); b.removeLast() }
            guard !a.isEmpty, !b.isEmpty else { continue }
            if a.count + b.count <= exactLimit { exact(a, b, &matches); continue }
            let anchors = anchors(a, b)
            guard !anchors.isEmpty else { continue }
            var (i, j) = (a.startIndex, b.startIndex)
            for (x, y) in anchors {
                matches[x] = y
                pending.append((a[i..<x], b[j..<y]))
                (i, j) = (x + 1, y + 1)
            }
            pending.append((a[i..<a.endIndex], b[j..<b.endIndex]))
        }
        return matches
    }

    private static func exact(_ a: ArraySlice<Int>, _ b: ArraySlice<Int>, _ matches: inout [Int?]) {
        let difference = Array(b).difference(from: Array(a))
        var removed: Set<Int> = [], inserted: Set<Int> = []
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        let kept = (0..<a.count).lazy.filter { !removed.contains($0) }, targets = (0..<b.count).lazy.filter { !inserted.contains($0) }
        for (from, to) in zip(kept, targets) { matches[a.startIndex + from] = b.startIndex + to }
    }

    /// Linhas que aparecem uma única vez em cada lado, na maior sequência que mantém a ordem.
    private static func anchors(_ a: ArraySlice<Int>, _ b: ArraySlice<Int>) -> [(Int, Int)] {
        func unique(_ lines: ArraySlice<Int>) -> [Int: Int] {
            var seen: [Int: Int?] = [:]
            for index in lines.indices { seen[lines[index]] = seen[lines[index]] == nil ? .some(index) : .some(nil) }
            return seen.compactMapValues { $0 }
        }
        let inA = unique(a), inB = unique(b)
        let pairs = inA.compactMap { line, x in inB[line].map { (x, $0) } }.sorted { $0.0 < $1.0 }
        var tails: [Int] = [], previous = [Int?](repeating: nil, count: pairs.count)
        for index in pairs.indices {
            var low = 0, high = tails.count
            while low < high {
                let middle = (low + high) / 2
                if pairs[tails[middle]].1 < pairs[index].1 { low = middle + 1 } else { high = middle }
            }
            previous[index] = low > 0 ? tails[low - 1] : nil
            if low == tails.count { tails.append(index) } else { tails[low] = index }
        }
        var result: [(Int, Int)] = [], next = tails.last
        while let index = next { result.append(pairs[index]); next = previous[index] }
        return result.reversed()
    }
}
