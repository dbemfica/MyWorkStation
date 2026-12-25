import Foundation

/// Issue, pull request ou card citado no compositor com `#`.
public struct RepositoryReference: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable { case pullRequest, issue, workItem }
    public enum State: Hashable, Sendable { case open, draft, closed, merged }

    public static let gitHub = ConnectorID("github")

    /// Issues e pull requests de um repositório dividem a mesma numeração. Outra origem pode repetir nome e número.
    public var id: String { "\(source.rawValue):\(repository)#\(number)" }
    public var kind: Kind
    public var number: Int
    public var title: String
    /// Repositório ou, num card, o projeto.
    public var repository: String
    public var state: State
    public var url: URL?
    public var updatedAt: Date?
    /// Conector de onde o item veio.
    public var source: ConnectorID
    /// Tipo e estado do card no processo do projeto, como "Bug" e "Active".
    public var typeName: String?
    public var stateName: String?

    public init(kind: Kind, number: Int, title: String, repository: String, state: State, url: URL? = nil, updatedAt: Date? = nil,
                source: ConnectorID = Self.gitHub, typeName: String? = nil, stateName: String? = nil) {
        self.kind = kind
        self.number = number
        self.title = title
        self.repository = repository
        self.state = state
        self.url = url
        self.updatedAt = updatedAt
        self.source = source
        self.typeName = typeName
        self.stateName = stateName
    }

    public var isOpen: Bool { state == .open || state == .draft }
}

/// Texto digitado depois do `#`: `231`, `login`, `issue/231`, `pr/login` ou `card/482`.
public struct ReferenceQuery: Hashable, Sendable {
    public var kind: RepositoryReference.Kind?
    public var text: String

    public init(kind: RepositoryReference.Kind?, text: String) {
        self.kind = kind
        self.text = text
    }

    public init(_ raw: String) {
        let parts = raw.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        let kind: RepositoryReference.Kind? = switch parts.first?.lowercased() {
        case "issue", "issues": .issue
        case "pr", "prs", "pull": .pullRequest
        case "card", "cards": .workItem
        default: nil
        }
        self.init(kind: kind, text: kind == nil ? raw : parts.count > 1 ? String(parts[1]) : "")
    }

    public var number: Int? {
        guard !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }), let number = Int(text), number > 0 else { return nil }
        return number
    }
}

public enum ReferenceSearch {
    /// Número exato primeiro. Depois os abertos e, por fim, os fechados; em cada grupo, começo do número, título,
    /// cards, PRs e issues, nesta ordem, e os mais recentes antes. `limit` vale para abertos e fechados em separado.
    public static func results(_ items: [RepositoryReference], query: ReferenceQuery, limit: Int = 20) -> [RepositoryReference] {
        let text = fold(query.text)
        let found = items.compactMap { item -> (item: RepositoryReference, rank: Int)? in
            guard query.kind == nil || query.kind == item.kind, let rank = rank(item, text, query.number) else { return nil }
            return (item, rank)
        }.sorted { a, b in
            if (a.rank == 0) != (b.rank == 0) { return a.rank == 0 }
            if a.item.isOpen != b.item.isOpen { return a.item.isOpen }
            if a.rank != b.rank { return a.rank < b.rank }
            if a.item.kind != b.item.kind { return order(a.item.kind) < order(b.item.kind) }
            let (first, second) = (a.item.updatedAt ?? .distantPast, b.item.updatedAt ?? .distantPast)
            return first != second ? first > second : a.item.number > b.item.number
        }
        var open = 0, closed = 0
        return found.compactMap { entry in
            if entry.item.isOpen { open += 1 } else { closed += 1 }
            return (entry.item.isOpen ? open : closed) <= limit ? entry.item : nil
        }
    }

    private static func order(_ kind: RepositoryReference.Kind) -> Int {
        switch kind {
        case .workItem: 0
        case .pullRequest: 1
        case .issue: 2
        }
    }

    private static func rank(_ item: RepositoryReference, _ text: String, _ number: Int?) -> Int? {
        if text.isEmpty { return 1 }
        if let number {
            if item.number == number { return 0 }
            if String(item.number).hasPrefix(String(number)) { return 1 }
        }
        return fold(item.title).contains(text) ? 2 : nil
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
