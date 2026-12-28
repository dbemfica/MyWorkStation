/// Edição do lado novo de um diff: o texto de cada bloco volta para o lugar dele no arquivo.
public enum GitDiffEdit {
    /// Acima deste número de linhas, o bloco fica só para leitura.
    public static let maximumLines = 5_000
    /// Acima deste número de linhas trocadas, a comparação custaria caro e o trecho inteiro conta como trocado.
    private static let maximumCompared = 1_000

    /// Linhas de um texto digitado. Vazio são zero linhas; qualquer separador que o editor quebra conta como quebra.
    public static func lines(in text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var lines: [String] = []
        var line = String.UnicodeScalarView()
        var afterReturn = false
        for scalar in text.unicodeScalars {
            if scalar == "\n", afterReturn { afterReturn = false; continue }
            afterReturn = scalar == "\r"
            if scalar == "\n" || isSeparator(scalar) {
                lines.append(String(line))
                line.removeAll()
            } else { line.append(scalar) }
        }
        lines.append(String(line))
        return lines
    }

    fileprivate static func isSeparator(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "\r" || scalar == "\u{85}" || scalar == "\u{2028}" || scalar == "\u{2029}"
    }

    /// Troca os blocos pelo texto novo; `nil` quando o arquivo já não tem as linhas do diff.
    public static func apply(_ edits: [Int: String], hunks: [GitDiff.Hunk], to file: String) -> String? {
        var parts = file.utf8.split(separator: 10, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        let endsWithBreak = parts.last?.isEmpty == true
        if endsWithBreak { parts.removeLast() }
        var lines = parts.enumerated().map { index, text in
            Row(text: text.withoutReturn, ending: index == parts.count - 1 && !endsWithBreak ? nil : text.utf8.last == 13 ? "\r\n" : "\n")
        }
        // Sem quebra final, um retorno de carro no fim faz parte do texto.
        if !endsWithBreak, let last = parts.last { lines[lines.count - 1].text = last }

        for index in edits.keys.sorted(by: >) {
            guard let text = edits[index], hunks.indices.contains(index) else { return nil }
            let hunk = hunks[index]
            let expected = hunk.newLines
            // Sem linhas novas, o Git informa a linha anterior ao ponto da remoção.
            let start = expected.isEmpty ? hunk.newStart : hunk.newStart - 1
            guard start >= 0, start + expected.count <= lines.count else { return nil }
            let range = start..<(start + expected.count)
            guard zip(lines[range], expected).allSatisfy({ $0.text.isIdentical(to: $1) || $0.text.withoutReturn.isIdentical(to: $1) }) else { return nil }
            let known = lines[range].compactMap(\.ending)
            let returns = known.count { $0 == "\r\n" }
            let ending = known.isEmpty ? lines.first?.ending ?? "\n" : returns * 2 > known.count ? "\r\n" : "\n"
            // Linhas mantidas guardam a própria quebra, mesmo num arquivo misto.
            let typed = self.lines(in: text)
            let kept = matches(expected, typed)
            lines.replaceSubrange(range, with: typed.indices.map { position in
                kept[position].map { lines[start + $0] } ?? Row(text: typed[position], ending: ending)
            })
        }
        let fallback = lines.lazy.compactMap(\.ending).first ?? "\n"
        var result = ""
        for (index, line) in lines.enumerated() {
            result += line.text
            if index < lines.count - 1 || endsWithBreak { result += line.ending ?? fallback }
        }
        return result
    }

    /// Linhas do bloco com o lado novo trocado pelo texto digitado. O que não foi tocado mantém a comparação do Git.
    public static func lines(of hunk: GitDiff.Hunk, editedTo text: String) -> [GitDiff.Line] {
        let source = hunk.lines.filter { $0.kind != .note }
        let original = hunk.newLines, typed = lines(in: text)
        var prefix = 0
        while prefix < min(original.count, typed.count), original[prefix].isIdentical(to: typed[prefix]) { prefix += 1 }
        var suffix = 0
        while suffix < min(original.count, typed.count) - prefix,
              original[original.count - 1 - suffix].isIdentical(to: typed[typed.count - 1 - suffix]) { suffix += 1 }

        var result: [(kind: GitDiff.Kind, text: String)] = []
        if prefix == original.count, prefix == typed.count {
            result = source.map { ($0.kind, $0.text) }
        } else {
            let positions = source.indices.filter { source[$0].kind != .removed }
            let head = prefix == 0 ? 0 : positions[prefix - 1] + 1
            let tail = suffix == 0 ? source.count : positions[positions.count - suffix]
            result = source[..<head].map { ($0.kind, $0.text) }
            let old = source[head..<tail].filter { $0.kind != .added }.map(\.text.withoutReturn)
            let new = Array(typed[prefix..<(typed.count - suffix)])
            let kept = matches(old, new)
            var next = 0
            for (position, line) in new.enumerated() {
                if let match = kept[position] {
                    result += old[next..<match].map { (.removed, $0) }
                    result.append((.context, line))
                    next = match + 1
                } else { result.append((.added, line)) }
            }
            result += old[next...].map { (.removed, $0) }
            result += source[tail...].map { ($0.kind, $0.text) }
        }
        var oldNumber = hunk.oldStart, newNumber = hunk.newStart
        if original.isEmpty { newNumber += 1 }
        if !source.contains(where: { $0.kind != .added }) { oldNumber += 1 }
        return result.map { kind, text in
            defer {
                if kind != .added { oldNumber += 1 }
                if kind != .removed { newNumber += 1 }
            }
            return GitDiff.Line(oldNumber: kind == .added ? nil : oldNumber, newNumber: kind == .removed ? nil : newNumber,
                                kind: kind, text: text.withoutReturn)
        }
    }

    private struct Row { var text: String; var ending: String? }

    /// Para cada linha nova, a posição da linha antiga igual a ela, em ordem crescente.
    private static func matches(_ old: [String], _ new: [String]) -> [Int?] {
        var result = [Int?](repeating: nil, count: new.count)
        var start = 0
        while start < min(old.count, new.count), old[start].isIdentical(to: new[start]) { result[start] = start; start += 1 }
        var oldEnd = old.count, newEnd = new.count
        while oldEnd > start, newEnd > start, old[oldEnd - 1].isIdentical(to: new[newEnd - 1]) {
            oldEnd -= 1
            newEnd -= 1
            result[newEnd] = oldEnd
        }
        guard oldEnd > start, newEnd > start, oldEnd - start + newEnd - start <= maximumCompared else { return result }
        let changes = Array(new[start..<newEnd]).difference(from: Array(old[start..<oldEnd])) { $0.isIdentical(to: $1) }
        var removed: Set<Int> = [], inserted: Set<Int> = []
        for change in changes {
            switch change {
            case .remove(let offset, _, _): removed.insert(start + offset)
            case .insert(let offset, _, _): inserted.insert(start + offset)
            }
        }
        var next = start
        for position in start..<newEnd where !inserted.contains(position) {
            while removed.contains(next) { next += 1 }
            result[position] = next
            next += 1
        }
        return result
    }
}

extension GitDiff.Hunk {
    /// Linhas do lado novo, sem o retorno de carro.
    fileprivate var newLines: [String] { lines.filter { $0.kind == .context || $0.kind == .added }.map(\.text.withoutReturn) }
    /// Texto editável do bloco: contexto e adições.
    public var newText: String { newLines.joined(separator: "\n") }

    public var isEditable: Bool {
        lines.count <= GitDiffEdit.maximumLines && lines.allSatisfy { !$0.text.withoutReturn.unicodeScalars.contains(where: GitDiffEdit.isSeparator) }
    }

    fileprivate var oldStart: Int { start(1) }
    fileprivate var newStart: Int { start(2) }

    private func start(_ field: Int) -> Int {
        let fields = header.split(separator: " ")
        return fields.count > field ? Int(fields[field].dropFirst().prefix { $0 != "," }) ?? 1 : 1
    }
}

private extension String {
    var withoutReturn: String { utf8.last == 13 ? String(decoding: utf8.dropLast(), as: UTF8.self) : self }
    /// A igualdade do Swift aceita acentos escritos de formas diferentes; no arquivo, os bytes contam.
    func isIdentical(to other: String) -> Bool { utf8.elementsEqual(other.utf8) }
}
