import Foundation

public struct IssueLabel: Hashable, Sendable, Codable, Identifiable {
    public var id: String { name }
    public var name: String
    /// Cor em hexadecimal, sem `#`.
    public var color: String?
    public init(name: String, color: String? = nil) {
        self.name = name
        self.color = color
    }
}

/// Issue de um repositório, com ou sem responsável.
public struct RepositoryIssue: Identifiable, Hashable, Sendable {
    public var id: String { "\(repository)#\(number)" }
    public var number: Int
    public var title: String
    public var repository: String
    public var isOpen: Bool
    /// `nil` na lista; preenchida ao abrir o detalhe.
    public var body: String?
    public var author: String?
    public var assignees: [String]
    public var labels: [IssueLabel]
    public var url: URL?
    public var createdAt: Date?
    public var updatedAt: Date?
    public var closedAt: Date?
    public var issueType: String?

    public init(number: Int, title: String, repository: String, isOpen: Bool, body: String? = nil, author: String? = nil,
                assignees: [String] = [], labels: [IssueLabel] = [], url: URL? = nil, createdAt: Date? = nil, updatedAt: Date? = nil,
                closedAt: Date? = nil, issueType: String? = nil) {
        self.number = number
        self.title = title
        self.repository = repository
        self.isOpen = isOpen
        self.body = body
        self.author = author
        self.assignees = assignees
        self.labels = labels
        self.url = url
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.closedAt = closedAt
        self.issueType = issueType
    }

    /// A mesma issue no formato usado pelas operações comuns a todos os provedores.
    public var workItem: WorkItem {
        WorkItem(number: number, title: title, scope: repository, state: isOpen ? "open" : "closed", isOpen: isOpen,
                 assignee: assignees.first, labels: labels.map(\.name), url: url, updatedAt: updatedAt)
    }
}

/// Pull request com as issues do mesmo repositório que ele fecha.
public struct RepositoryPullRequest: Identifiable, Hashable, Sendable {
    public var id: String { pullRequest.id }
    public var pullRequest: PullRequest
    public var closes: [Int]
    public init(pullRequest: PullRequest, closes: [Int] = []) {
        self.pullRequest = pullRequest
        self.closes = closes
    }
    public var isOpen: Bool { pullRequest.state == .open || pullRequest.state == .draft }
}

public struct PullRequestDetail: Hashable, Sendable {
    public var item: RepositoryPullRequest
    public var body: String
    public var createdAt: Date?
    public var additions: Int
    public var deletions: Int
    public var changedFiles: Int
    public init(item: RepositoryPullRequest, body: String, createdAt: Date? = nil, additions: Int = 0, deletions: Int = 0, changedFiles: Int = 0) {
        self.item = item
        self.body = body
        self.createdAt = createdAt
        self.additions = additions
        self.deletions = deletions
        self.changedFiles = changedFiles
    }
}

/// Issue que originou a sessão.
public struct LinkedIssue: Hashable, Sendable, Codable {
    public var connector: ConnectorID
    public var repository: String
    public var number: Int
    public var title: String
    public init(connector: ConnectorID, repository: String, number: Int, title: String) {
        self.connector = connector
        self.repository = repository
        self.number = number
        self.title = title
    }
}

/// Prompt inicial da sessão que implementa uma issue.
public enum IssuePrompt {
    public static func text(for issue: RepositoryIssue) -> String {
        var parts = ["Implemente a issue \(issue.id): \(issue.title)"]
        if !issue.labels.isEmpty { parts.append("Labels: " + issue.labels.map(\.name).joined(separator: ", ")) }
        if let body = issue.body?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty { parts.append("Descrição da issue:\n" + body) }
        parts.append("Objetivo: aplicar a menor alteração necessária, manter os testes passando e resumir o diff ao final.")
        return parts.joined(separator: "\n\n")
    }
}
