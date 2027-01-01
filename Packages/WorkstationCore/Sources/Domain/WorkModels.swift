import Foundation

/// Repositório de código em qualquer provedor. `scope` é o identificador completo
/// (ex.: "dono/repo" no GitHub, "org/projeto/repo" no Azure DevOps).
public struct Repository: Identifiable, Hashable, Sendable, Codable {
    public var id: String { scope }
    public var scope: String
    public var name: String
    public var detail: String?
    public var isPrivate: Bool
    public var defaultBranch: String?
    public var url: URL?
    public var updatedAt: Date?
    public init(scope: String, name: String, detail: String? = nil, isPrivate: Bool = false,
                defaultBranch: String? = nil, url: URL? = nil, updatedAt: Date? = nil) {
        self.scope = scope
        self.name = name
        self.detail = detail
        self.isPrivate = isPrivate
        self.defaultBranch = defaultBranch
        self.url = url
        self.updatedAt = updatedAt
    }
}

public enum ReviewState: String, Hashable, Sendable, Codable {
    case approved, changesRequested, reviewRequired, none
}

public enum ChecksState: String, Hashable, Sendable, Codable {
    case passing, failing, pending, none
}

public struct PullRequest: Identifiable, Hashable, Sendable, Codable {
    public enum State: String, Hashable, Sendable, Codable { case open, draft, merged, closed }
    public var id: String { "\(repository)#\(number)" }
    public var number: Int
    public var title: String
    public var repository: String
    public var author: String?
    public var sourceBranch: String?
    public var targetBranch: String?
    public var state: State
    public var review: ReviewState
    public var checks: ChecksState
    public var url: URL?
    public var updatedAt: Date?
    public init(number: Int, title: String, repository: String, author: String? = nil, sourceBranch: String? = nil,
                targetBranch: String? = nil, state: State = .open, review: ReviewState = .none, checks: ChecksState = .none,
                url: URL? = nil, updatedAt: Date? = nil) {
        self.number = number
        self.title = title
        self.repository = repository
        self.author = author
        self.sourceBranch = sourceBranch
        self.targetBranch = targetBranch
        self.state = state
        self.review = review
        self.checks = checks
        self.url = url
        self.updatedAt = updatedAt
    }
}

/// Item de trabalho: Issue do GitHub ou work item do Azure Boards.
public struct WorkItem: Identifiable, Hashable, Sendable, Codable {
    public var id: String { "\(scope)#\(number)" }
    public var number: Int
    public var title: String
    public var scope: String
    public var kind: String
    public var state: String
    public var isOpen: Bool
    public var assignee: String?
    public var labels: [String]
    public var url: URL?
    public var updatedAt: Date?
    public var completedAt: Date?
    /// Revisão usada para detectar conflito de edição (Azure DevOps).
    public var revision: Int?
    public init(number: Int, title: String, scope: String, kind: String = "Issue", state: String, isOpen: Bool,
                assignee: String? = nil, labels: [String] = [], url: URL? = nil, updatedAt: Date? = nil, revision: Int? = nil, completedAt: Date? = nil) {
        self.number = number
        self.title = title
        self.scope = scope
        self.kind = kind
        self.state = state
        self.isOpen = isOpen
        self.assignee = assignee
        self.labels = labels
        self.url = url
        self.updatedAt = updatedAt
        self.revision = revision
        self.completedAt = completedAt
    }
}

/// Etapa do trabalho a que um estado pertence, seja qual for o nome dele no processo do provedor.
public enum WorkItemPhase: String, Hashable, Sendable, Codable {
    case proposed, inProgress, resolved, completed, removed
}

/// Item lido na hora de abrir os detalhes, com os campos que a lista não traz.
public struct WorkItemDetail: Hashable, Sendable {
    public var item: WorkItem
    /// Texto simples; `nil` quando o item não tem descrição.
    public var description: String?
    /// Caminho completo, como `Projeto\Entrega\Sprint 12`.
    public var iterationPath: String?
    /// Último trecho do caminho.
    public var iteration: String? { iterationPath?.split(separator: "\\").last.map(String.init) }
    public init(item: WorkItem, description: String? = nil, iterationPath: String? = nil) {
        self.item = item
        self.description = description
        self.iterationPath = iterationPath
    }
}

public struct Pipeline: Identifiable, Hashable, Sendable, Codable {
    public var id: String
    public var name: String
    public var scope: String
    /// `true` quando o disparo manual é suportado (ex.: `workflow_dispatch`); `nil` se desconhecido.
    public var canDispatch: Bool?
    public init(id: String, name: String, scope: String, canDispatch: Bool? = nil) {
        self.id = id
        self.name = name
        self.scope = scope
        self.canDispatch = canDispatch
    }
}

public struct PipelineRun: Identifiable, Hashable, Sendable, Codable {
    public enum Status: String, Hashable, Sendable, Codable { case queued, running, succeeded, failed, cancelled, other }
    public var id: String
    public var title: String
    public var pipeline: String
    public var scope: String
    public var status: Status
    public var branch: String?
    public var event: String?
    public var url: URL?
    public var createdAt: Date?
    /// Identificador da definição que gerou a execução, quando o provedor exige para repetir.
    public var pipelineID: String?
    public var isActive: Bool { status == .queued || status == .running }
    public init(id: String, title: String, pipeline: String, scope: String, status: Status, branch: String? = nil,
                event: String? = nil, url: URL? = nil, createdAt: Date? = nil, pipelineID: String? = nil) {
        self.pipelineID = pipelineID
        self.id = id
        self.title = title
        self.pipeline = pipeline
        self.scope = scope
        self.status = status
        self.branch = branch
        self.event = event
        self.url = url
        self.createdAt = createdAt
    }
}

/// Item da Entrada, normalizado entre conectores.
public struct InboxItem: Identifiable, Hashable, Sendable, Codable {
    public enum Kind: String, Hashable, Sendable, Codable { case assignment, mention, reviewRequest, failure, update }
    /// Identificador estável: conector + tipo + id externo.
    public var id: String
    public var source: ConnectorID
    public var kind: Kind
    public var title: String
    public var detail: AppText
    public var url: URL?
    public var date: Date?
    public init(id: String, source: ConnectorID, kind: Kind, title: String, detail: AppText, url: URL? = nil, date: Date? = nil) {
        self.id = id
        self.source = source
        self.kind = kind
        self.title = title
        self.detail = detail
        self.url = url
        self.date = date
    }
}
