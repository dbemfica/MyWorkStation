import Foundation

extension QuestionRequest {
    /// O texto só repete estas perguntas, com as mesmas opções e nada além disso. Alguns modelos perguntam pela
    /// ferramenta e escrevem a pergunta de novo, às vezes com outras palavras. Na dúvida, responde `false`.
    /// Com `partial`, o texto ainda está chegando: responde se ele pode virar uma repetição.
    public func isRestated(by text: String, partial: Bool = false) -> Bool {
        let expected = questions.reduce(0) { $0 + $1.text.utf8.count + $1.options.reduce(0) { $0 + $1.label.utf8.count + 8 } }
        guard text.utf8.count <= expected * 2 + 200 else { return false }
        var tokens = Self.tokens(text)
        guard partial || !tokens.isEmpty else { return false }
        let labels = questions.flatMap(\.options).map { Self.words($0.label) }
        guard !labels.contains(where: \.isEmpty) else { return false }

        let titles = questions.map { Self.words($0.text) }
        guard !labels.isEmpty else {
            let title = titles.flatMap { $0 }, words = tokens.compactMap(\.word)
            return partial ? Self.prefix(of: title, atEndOf: tokens) == words.count : title == words
        }

        // A última opção pode estar pela metade.
        if partial, let tail = labels.map({ Self.prefix(of: $0, atEndOf: tokens) }).max() { tokens.removeLast(tail) }
        for (label, short) in zip(labels, questions.flatMap(\.options).map({ Self.words(Self.name($0.label)) }))
            .sorted(by: { $0.0.count > $1.0.count }) {
            guard Self.remove(label, from: &tokens) || (!short.isEmpty && Self.remove(short, from: &tokens)) || partial else { return false }
        }

        let marks = tokens.indices.filter { tokens[$0] == .questionMark }
        guard partial ? marks.count <= questions.count : marks.count == questions.count else { return false }
        let end = marks.count == questions.count ? marks[marks.count - 1] : tokens.endIndex
        let before = tokens[..<end]
        guard !before.contains(.sentenceEnd),
              tokens[end...].allSatisfy({ $0.word.map(Self.isConnector) ?? true }) else { return false }
        let written = before.compactMap(\.word)
        guard written.count <= titles.reduce(0, { $0 + $1.count }) + 8 * questions.count else { return false }
        let known = Set(written)
        return partial || titles.allSatisfy { title in title.filter(known.contains).count * 2 >= title.count }
    }

    private enum Token: Equatable {
        case word(String), questionMark, sentenceEnd

        var word: String? {
            if case .word(let word) = self { return word }
            return nil
        }
    }

    /// Palavras sem acento, caixa nem marcação, com as interrogações e os fins de frase.
    private static func tokens(_ text: some StringProtocol) -> [Token] {
        let characters = Array(text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil))
        var result: [Token] = []
        var word = ""
        func close() {
            if !word.isEmpty { result.append(.word(word)) }
            word = ""
        }
        for (index, character) in characters.enumerated() {
            if character.isLetter || character.isNumber {
                word.append(character)
                continue
            }
            // “1.” numera um item; “Node.js” é um nome só.
            let endsSentence = !word.isEmpty && !word.allSatisfy(\.isNumber)
                && (index + 1 == characters.count || characters[index + 1].isWhitespace)
            close()
            if character == "?" {
                result.append(.questionMark)
            } else if character == "!" || character == "." && endsSentence {
                result.append(.sentenceEnd)
            }
        }
        close()
        return result
    }

    private static func words(_ text: some StringProtocol) -> [String] { tokens(text).compactMap(\.word) }

    /// A opção sem o detalhe: “SQLite” em “SQLite (local)” e em “SQLite — local”.
    private static func name(_ label: String) -> Substring {
        let ends = [" (", " — ", " – ", " - ", ": "].compactMap { label.range(of: $0)?.lowerBound }
        return label[..<(ends.min() ?? label.endIndex)]
    }

    private static func isConnector(_ word: String) -> Bool { word.count == 1 || ["ou", "or", "and"].contains(word) || Int(word) != nil }

    /// Quantas palavras no fim do texto são o começo de `label`, com a última possivelmente incompleta.
    private static func prefix(of label: [String], atEndOf tokens: [Token]) -> Int {
        for count in stride(from: min(label.count, tokens.count), to: 0, by: -1) {
            let tail = tokens.suffix(count).compactMap(\.word)
            if tail.count == count, tail.dropLast().elementsEqual(label.prefix(count - 1)), label[count - 1].hasPrefix(tail[count - 1]) { return count }
        }
        return 0
    }

    /// Tira a opção do texto. Citada mais de uma vez, a mensagem diz algo sobre ela: a segunda citação fica.
    private static func remove(_ label: [String], from tokens: inout [Token]) -> Bool {
        let target = label.map(Token.word)
        guard tokens.count >= target.count,
              let start = (0...(tokens.count - target.count)).last(where: { tokens[$0..<($0 + target.count)].elementsEqual(target) }) else { return false }
        tokens.removeSubrange(start..<(start + target.count))
        return true
    }
}
