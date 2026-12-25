import Foundation

/// Card, issue ou pull request citado numa sessão.
public struct SessionReference: Hashable, Sendable {
    public static let azure = ConnectorID("azure-devops")

    public var source: ConnectorID
    public var kind: RepositoryReference.Kind
    public var number: Int
    public var repository: String?
    /// Só é conhecido quando o item veio do menu `#` ou originou a sessão.
    public var title: String?
    /// Endereço informado pelo menu `#` ou escrito na mensagem.
    public var link: URL?

    public init(source: ConnectorID, kind: RepositoryReference.Kind, number: Int, repository: String? = nil, title: String? = nil,
                link: URL? = nil) {
        self.source = source
        self.kind = kind
        self.number = number
        self.repository = repository
        self.title = title
        self.link = link
    }

    /// Endereço para abrir no navegador. `AB#482` não diz a organização: usa a da conta conectada, se houver.
    public func webURL(azureOrganization: URL?) -> URL? {
        if let link { return link }
        if source == RepositoryReference.gitHub, let repository {
            // O GitHub leva `issues/N` ao pull request quando o número é de um.
            return Self.secureURL("https://github.com/\(repository)/\(kind == .pullRequest ? "pull" : "issues")/\(number)")
        }
        guard source == Self.azure, kind == .workItem, let azureOrganization else { return nil }
        return Self.secureURL(azureOrganization.appendingPathComponent("_workitems/edit/\(number)").absoluteString)
    }

    fileprivate static func secureURL(_ text: String?) -> URL? {
        guard let url = text.flatMap({ URL(string: $0) }), url.scheme?.lowercased() == "https", url.host?.isEmpty == false else { return nil }
        return url
    }

    public var label: String {
        if kind == .workItem { return "AB#\(number)" }
        return source == RepositoryReference.gitHub ? "#\(number)" : "!\(number)"
    }

    /// No GitHub, issues e PRs dividem a numeração do repositório. No Azure, o número é único por tipo.
    fileprivate var key: String {
        source == RepositoryReference.gitHub ? "github:\(repository?.lowercased() ?? "")#\(number)" : "\(source.rawValue):\(kind)#\(number)"
    }
}

public enum SessionReferences {
    /// Referências que o usuário citou, na ordem e sem repetição. A issue que originou a sessão vem primeiro.
    public static func mentioned(in session: AgentSession) -> [SessionReference] {
        var found = Collected()
        if let issue = session.linkedIssue {
            found.add(SessionReference(source: issue.connector, kind: .issue, number: issue.number, repository: issue.repository, title: issue.title))
        }
        for message in session.messages where message.role == .user {
            message.contextSnapshot.compactMap(reference(from:)).forEach { found.add($0) }
            references(in: message.text).forEach { found.add($0) }
        }
        return found.items
    }

    /// Referências que só o agente citou nas respostas.
    public static func mentionedByAgent(in session: AgentSession) -> [SessionReference] {
        let known = Set(mentioned(in: session).map(\.key))
        var found = Collected()
        for message in session.messages where message.role == .agent {
            for reference in references(in: message.text) where !known.contains(reference.key) { found.add(reference) }
        }
        return found.items
    }

    private struct Collected {
        private(set) var items: [SessionReference] = []
        private var positions: [String: Int] = [:]

        mutating func add(_ reference: SessionReference) {
            if let i = positions[reference.key] {
                if items[i].title == nil { items[i].title = reference.title }
                if items[i].link == nil { items[i].link = reference.link }
            } else {
                positions[reference.key] = items.count
                items.append(reference)
            }
        }
    }

    /// O item do menu `#` guarda o título como "#482 Título".
    private static func reference(from item: ContextItem) -> SessionReference? {
        let kind: RepositoryReference.Kind
        switch item.kind {
        case .workItem: kind = .workItem
        case .issue: kind = .issue
        case .pullRequest: kind = .pullRequest
        default: return nil
        }
        guard let source = item.source, item.title.first == "#" else { return nil }
        let parts = item.title.dropFirst().split(separator: " ", maxSplits: 1)
        guard let number = parts.first.flatMap({ Int($0) }) else { return nil }
        return SessionReference(source: source, kind: kind, number: number, repository: item.scope,
                                title: parts.count > 1 ? String(parts[1]) : nil, link: SessionReference.secureURL(item.externalID))
    }

    /// Grupos: 1 card; 2 e 3 repositório e número; 4, 5 e 6 link do GitHub; 7 link de card; 8 e 9 link de PR do Azure.
    private static let pattern = try! NSRegularExpression(pattern: [
        #"(?<![\w/])AB#(\d+)\b"#,
        #"(?<![\w./-])([\w-][\w.-]*/[\w.-]+)#(\d+)\b"#,
        #"(?<![\w.-])(?:www\.)?github\.com/([\w.-]+/[\w.-]+)/(issues|pull)/(\d+)\b"#,
        #"(?<![\w.-])(?:dev\.azure\.com|[\w-]+\.visualstudio\.com)/[^\s?#]*?(?:_workitems/edit/(\d+)\b|_git/([^\s/?#]+)/pullrequest/(\d+)\b)"#,
    ].joined(separator: "|"), options: .caseInsensitive)

    private static func references(in text: String) -> [SessionReference] {
        guard text.contains("#") || text.contains("://") else { return [] }
        return pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            func group(_ i: Int) -> String? { Range(match.range(at: i), in: text).map { String(text[$0]) } }
            // Nos formatos de link, o trecho achado começa no domínio.
            var link: URL? { SessionReference.secureURL(group(0).map { "https://" + $0 }) }
            if let number = (group(1) ?? group(7)).flatMap({ Int($0) }) {
                return SessionReference(source: SessionReference.azure, kind: .workItem, number: number, link: group(7) == nil ? nil : link)
            }
            if let repository = group(2), let number = group(3).flatMap({ Int($0) }) {
                return SessionReference(source: RepositoryReference.gitHub, kind: .issue, number: number, repository: repository)
            }
            if let repository = group(4), let number = group(6).flatMap({ Int($0) }) {
                return SessionReference(source: RepositoryReference.gitHub, kind: group(5)?.lowercased() == "pull" ? .pullRequest : .issue,
                                        number: number, repository: repository, link: link)
            }
            if let repository = group(8), let number = group(9).flatMap({ Int($0) }) {
                return SessionReference(source: SessionReference.azure, kind: .pullRequest, number: number,
                                        repository: repository.removingPercentEncoding ?? repository, link: link)
            }
            return nil
        }
    }
}
