import Foundation
import Domain

public struct PullRequestDraft: Sendable, Hashable {
    public var repository: String
    public var title: String
    public var body: String
    public var sourceBranch: String
    public var targetBranch: String
    public var isDraft: Bool
    public init(repository: String, title: String, body: String, sourceBranch: String, targetBranch: String, isDraft: Bool = false) {
        self.repository = repository
        self.title = title
        self.body = body
        self.sourceBranch = sourceBranch
        self.targetBranch = targetBranch
        self.isDraft = isDraft
    }
}

public protocol AssignedWorkHistoryPort: Sendable {
    func listAssignedIncludingCompleted() async throws -> [WorkItem]
    func listWorkItemTypes(in project: String) async throws -> [String]
}

public enum ReviewAction: String, Sendable, Hashable, CaseIterable { case approve, requestChanges, comment }
public enum MergeMethod: String, Sendable, Hashable, CaseIterable { case merge, squash, rebase }

public struct WorkItemDraft: Sendable, Hashable {
    public var scope: String
    public var title: String
    public var body: String
    public var kind: String
    public init(scope: String, title: String, body: String, kind: String = "Issue") {
        self.scope = scope
        self.title = title
        self.body = body
        self.kind = kind
    }
}

public enum WorkItemChange: Sendable, Hashable {
    case close
    case reopen
    case setState(String)
    case edit(title: String, body: String?)
}

public enum WorkError: Error, Sendable, Equatable {
    /// O item mudou no serviço desde a leitura; recarregue antes de editar.
    case conflict
    case notPermitted(AppText)
    case failed(NormalizedError)
}

public protocol RepositoriesPort: Sendable {
    func listRepositories() async throws -> [Repository]
    func listBranches(repository: String) async throws -> [String]
}

public protocol PullRequestsPort: Sendable {
    /// `repository == nil` lista PRs que envolvem o usuário em todos os repositórios.
    func listPullRequests(repository: String?) async throws -> [PullRequest]
    func createPullRequest(_ draft: PullRequestDraft) async throws -> PullRequest
    func review(_ pr: PullRequest, action: ReviewAction, body: String) async throws
    func merge(_ pr: PullRequest, method: MergeMethod) async throws
    /// Releitura usada para reconciliar após resultado desconhecido.
    func pullRequest(repository: String, number: Int) async throws -> PullRequest?
}

public protocol WorkItemsPort: Sendable {
    func listAssigned() async throws -> [WorkItem]
    func createWorkItem(_ draft: WorkItemDraft) async throws -> WorkItem
    func change(_ item: WorkItem, _ change: WorkItemChange) async throws -> WorkItem
    /// Estados válidos para o tipo de item, na ordem do processo (colunas do quadro).
    func states(scope: String, kind: String) async throws -> [String]
    /// Fase de cada estado do tipo de item; vazio quando o provedor não informa.
    func statePhases(scope: String, kind: String) async throws -> [String: WorkItemPhase]
}

extension WorkItemsPort {
    public func statePhases(scope: String, kind: String) async throws -> [String: WorkItemPhase] { [:] }
}

/// Leitura de um item com descrição e iteração.
public protocol WorkItemDetailPort: Sendable {
    func detail(of item: WorkItem) async throws -> WorkItemDetail
}

/// Leitura detalhada do card que vai ser refinado. Falha só nos comentários marca `limits.commentsUnavailable`.
public protocol RefinementCardPort: Sendable {
    func refinementCard(_ reference: RefinementCardReference) async throws -> RefinementCard
}

/// Descrição do card como o serviço a guarda, sem conversão, para gravar o bloco do refinamento.
public struct RefinementCardSource: Sendable, Hashable {
    public var reference: RefinementCardReference
    public var original: String
    public var format: CardBlock.Format
    /// Campo de onde veio a descrição, nos serviços que têm mais de um.
    public var field: String?
    public var version: String
    /// O que for gravado fica público; `nil` quando não se sabe ou não se aplica.
    public var isPublic: Bool?

    public init(reference: RefinementCardReference, original: String, format: CardBlock.Format, field: String? = nil, version: String,
                isPublic: Bool? = nil) {
        self.reference = reference
        self.original = original
        self.format = format
        self.field = field
        self.version = version
        self.isPublic = isPublic
    }
}

/// Gravação da descrição do card. Título, estado, etiquetas, responsáveis e comentários não mudam.
public protocol RefinementCardWritingPort: Sendable {
    func cardSource(_ reference: RefinementCardReference) async throws -> RefinementCardSource
    /// Lança `WorkError.conflict`, sem gravar, se a descrição mudou desde a leitura.
    func write(_ text: String, to source: RefinementCardSource) async throws
}

public protocol AutomationsPort: Sendable {
    func listPipelines(scope: String) async throws -> [Pipeline]
    func listRuns(scope: String) async throws -> [PipelineRun]
    func dispatch(_ pipeline: Pipeline, ref: String) async throws
    func cancel(_ run: PipelineRun) async throws
    func rerun(_ run: PipelineRun) async throws
    func log(_ run: PipelineRun) async throws -> String
}

public protocol InboxSourcePort: Sendable {
    func inboxItems() async throws -> [InboxItem]
}

/// Projetos que a conta alcança, para provedores que agrupam o trabalho por projeto.
public protocol ProjectsPort: Sendable {
    /// Só o projeto configurado, quando houver um.
    func listProjects() async throws -> [String]
}

/// Quadro com todos os itens abertos do projeto (além dos atribuídos ao usuário).
public protocol BoardPort: Sendable {
    func listOpenItems() async throws -> [WorkItem]
}

public struct IssueDraft: Sendable, Hashable {
    public var repository: String
    public var title: String
    public var body: String
    public var labels: [String]
    public init(repository: String, title: String, body: String = "", labels: [String] = []) {
        self.repository = repository
        self.title = title
        self.body = body
        self.labels = labels
    }
}

public struct IssueEdit: Sendable, Hashable {
    public var title: String
    public var body: String
    public var labels: [String]
    public init(title: String, body: String, labels: [String]) {
        self.title = title
        self.body = body
        self.labels = labels
    }
}

public struct IssueListing: Sendable, Hashable {
    public var issues: [RepositoryIssue]
    /// Há mais issues abertas do que as lidas.
    public var isTruncated: Bool
    public var issueTypes: [String]
    public init(issues: [RepositoryIssue], isTruncated: Bool = false, issueTypes: [String] = []) {
        self.issues = issues
        self.isTruncated = isTruncated
        self.issueTypes = issueTypes
    }
}

public struct PullRequestListing: Sendable, Hashable {
    /// Abertos primeiro, depois os encerrados recentes.
    public var items: [RepositoryPullRequest]
    /// `false` quando a ferramenta instalada não informa quais issues cada PR fecha.
    public var hasIssueLinks: Bool
    public init(items: [RepositoryPullRequest], hasIssueLinks: Bool = true) {
        self.items = items
        self.hasIssueLinks = hasIssueLinks
    }
}

/// Issues e pull requests de um repositório inteiro, com detalhe e diff.
public protocol RepositoryWorkPort: Sendable {
    func listIssues(repository: String) async throws -> IssueListing
    func listIssuesWithHistory(repository: String) async throws -> IssueListing
    func issue(repository: String, number: Int) async throws -> RepositoryIssue
    func listLabels(repository: String) async throws -> [IssueLabel]
    /// Devolve o número da issue criada.
    func createIssue(_ draft: IssueDraft) async throws -> Int
    /// Grava só o que mudou em relação a `original`. Lança `WorkError.conflict` se a issue mudou desde a leitura.
    func updateIssue(_ original: RepositoryIssue, _ edit: IssueEdit) async throws
    func deleteIssue(repository: String, number: Int) async throws
    func listRepositoryPullRequests(repository: String) async throws -> PullRequestListing
    func pullRequestDetail(repository: String, number: Int) async throws -> PullRequestDetail
    func pullRequestDiff(repository: String, number: Int) async throws -> String
}

public extension RepositoryWorkPort {
    func listIssuesWithHistory(repository: String) async throws -> IssueListing {
        try await listIssues(repository: repository)
    }
}

/// Leitura leve de issues, pull requests e cards para citar numa mensagem.
public protocol RepositoryReferencesPort: Sendable {
    func openReferences(repository: String) async throws -> [RepositoryReference]
    /// Encerrados recentes que atendem à busca. Um número é procurado diretamente, esteja o item aberto ou fechado.
    func closedReferences(repository: String, query: ReferenceQuery) async throws -> [RepositoryReference]
}
