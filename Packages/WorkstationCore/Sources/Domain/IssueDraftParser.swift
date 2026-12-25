import Foundation

/// Lê o texto livre de uma nova issue: a primeira linha é o título, o restante é a descrição e `#nome` é label.
public enum IssueDraftParser {
    public struct Result: Hashable, Sendable {
        public var title: String
        public var body: String
        /// Labels do repositório, com o nome original.
        public var labels: [String]
        /// Labels escritas que o repositório não tem.
        public var unknownLabels: [String]
    }

    public static func parse(_ text: String, known: [IssueLabel]) -> Result {
        let lines = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        var labels: [String] = []
        var unknown: [String] = []
        func collect(_ tag: String) {
            if let label = known.first(where: { key($0.name) == key(tag) })?.name {
                if !labels.contains(label) { labels.append(label) }
            } else if !unknown.contains(tag) { unknown.append(tag) }
        }
        var title: [Substring] = []
        for word in (lines.first ?? "").split(whereSeparator: \.isWhitespace) {
            if let tag = tag(word) { collect(tag) } else { title.append(word) }
        }
        // No corpo, `#` também é código ou Markdown: só linhas feitas apenas de labels são lidas.
        var body: [String] = []
        for line in lines.dropFirst() {
            let words = line.split(whereSeparator: \.isWhitespace)
            let tags = words.compactMap(tag)
            if !words.isEmpty, tags.count == words.count { tags.forEach(collect) } else { body.append(line) }
        }
        return Result(title: title.joined(separator: " "),
                      body: body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines),
                      labels: labels, unknownLabels: unknown)
    }

    /// `#api,` → `api`. `#12` é referência a outra issue, não label.
    private static func tag(_ word: Substring) -> String? {
        guard word.first == "#", let first = word.dropFirst().first, first.isLetter else { return nil }
        var name = word.dropFirst()
        while let last = name.last, ",;.!?)".contains(last) { name.removeLast() }
        return String(name)
    }

    private static func key(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: " ", with: "-")
    }
}
