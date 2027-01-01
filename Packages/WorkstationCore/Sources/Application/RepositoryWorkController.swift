import Foundation
import Observation
import Domain

/// Área de um repositório: o que está aberto, o último resultado lido e os textos ainda não gravados.
/// Uma falha mantém os dados anteriores; uma resposta de outro repositório ou de outra página é descartada.
@MainActor
@Observable
public final class RepositoryWorkController {
    public enum Page: Hashable, Sendable { case issues, actions, issue(Int), pullRequest(Int) }

    public private(set) var repositories: [Repository] = []
    public private(set) var repository: String?
    public private(set) var page: Page = .issues

    public private(set) var issues: [RepositoryIssue] = []
    public private(set) var isTruncated = false
    public private(set) var issueTypes: [String] = []
    public private(set) var labels: [IssueLabel] = []
    public private(set) var pullRequests: [RepositoryPullRequest] = []
    public private(set) var hasIssueLinks = true
    public private(set) var isLoading = false
    /// O repositório atual já foi lido ao menos uma vez.
    public private(set) var hasLoaded = false
    public private(set) var repositoriesError: AppText?
    public private(set) var issuesError: AppText?
    public private(set) var pullRequestsError: AppText?

    public private(set) var issueDetail: RepositoryIssue?
    public private(set) var pullRequestDetail: PullRequestDetail?
    public private(set) var files: [PatchFile]?
    public private(set) var isLoadingDetail = false
    public private(set) var detailError: AppText?
    public private(set) var diffError: AppText?

    public var search = ""
    public var promptText = ""
    /// Issue em pré-visualização, ainda não criada.
    public var draft: IssueDraft?
    public private(set) var unknownLabels: [String] = []
    /// Edição em andamento da issue aberta.
    public var edit: IssueEdit?
    /// Issue lida quando a edição começou, para detectar mudanças feitas por outra pessoa.
    public private(set) var editBase: RepositoryIssue?
    public var hasConflict = false

    /// Chamado quando o usuário escolhe um repositório (para persistência).
    @ObservationIgnored public var onSelect: ((String) -> Void)?
    @ObservationIgnored private let work: @MainActor () -> (any RepositoryWorkPort)?
    @ObservationIgnored private let source: @MainActor () -> (any RepositoriesPort)?
    @ObservationIgnored private let describe: @MainActor (any Error) -> AppText
    @ObservationIgnored private var account: String?
    @ObservationIgnored private var order = LoadOrder()
    @ObservationIgnored private var loading = 0
    @ObservationIgnored private var detailLoad = 0
    /// Muda ao trocar de repositório ou conta: invalida as leituras em andamento.
    @ObservationIgnored private var generation = 0

    public init(work: @escaping @MainActor () -> (any RepositoryWorkPort)?,
                repositories: @escaping @MainActor () -> (any RepositoriesPort)?,
                describe: @escaping @MainActor (any Error) -> AppText) {
        self.work = work
        self.source = repositories
        self.describe = describe
    }

    // MARK: Repositório e conta

    public func restore(repository: String?) { self.repository = repository }

    public func select(repository: String) {
        guard repository != self.repository else { return }
        clearRepository()
        self.repository = repository
        onSelect?(repository)
    }

    /// Informa a conta conectada; `nil` quando não há conexão. Dados de uma conta não aparecem em outra.
    public func use(account: String?) {
        guard account != self.account else { return }
        let hadAccount = self.account != nil
        self.account = account
        guard hadAccount else { return }
        clearRepository()
        repositories = []
        repositoriesError = nil
        promptText = ""
    }

    private func clearRepository() {
        generation += 1
        issues = []
        isTruncated = false
        labels = []
        issueTypes = []
        pullRequests = []
        hasIssueLinks = true
        hasLoaded = false
        isLoading = false
        issuesError = nil
        pullRequestsError = nil
        search = ""
        discardPreview()
        open(.issues)
    }

    // MARK: Leitura

    public func load() async {
        guard let work = work() else { return }
        let load = order.begin()
        let started = generation
        loading = load
        isLoading = true
        defer { if loading == load { isLoading = false } }

        if repositories.isEmpty, let source = source() {
            let result = await Self.result { try await source.listRepositories() }
            guard started == generation else { return }
            switch result {
            case .success(let list): repositories = list; repositoriesError = nil
            case .failure(let error): repositoriesError = describe(error)
            }
        }
        if repository == nil { repository = repositories.first?.scope }
        guard let repository else { return }

        async let issueResult = Self.result { try await work.listIssuesWithHistory(repository: repository) }
        async let pullResult = Self.result { try await work.listRepositoryPullRequests(repository: repository) }
        async let labelResult = Self.result { try await work.listLabels(repository: repository) }
        let (newIssues, newPulls, newLabels) = await (issueResult, pullResult, labelResult)
        guard started == generation, order.accepts(load) else { return }
        switch newIssues {
        case .success(let listing):
            if issues != listing.issues { issues = listing.issues }
            issueTypes = Set(listing.issueTypes + listing.issues.compactMap(\.issueType))
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            isTruncated = listing.isTruncated
            issuesError = nil
        case .failure(let error): issuesError = describe(error)
        }
        switch newPulls {
        case .success(let listing):
            if pullRequests != listing.items { pullRequests = listing.items }
            hasIssueLinks = listing.hasIssueLinks
            pullRequestsError = nil
        case .failure(let error): pullRequestsError = describe(error)
        }
        // Sem as labels a tela continua útil; o preview só não reconhece novas.
        if case .success(let list) = newLabels { labels = list }
        hasLoaded = true
    }

    private nonisolated static func result<T: Sendable>(_ body: @Sendable () async throws -> T) async -> Result<T, any Error> {
        do { return .success(try await body()) } catch { return .failure(error) }
    }

    /// Quadro com as colunas calculadas; `inSession` são as issues com sessão ligada.
    public func board(inSession: Set<Int>) -> IssueBoard {
        IssueBoard(issues: issues, inSession: inSession,
                   inPullRequest: Set(pullRequests.filter(\.isOpen).flatMap(\.closes)))
    }

    public func pullRequests(closing issue: Int) -> [RepositoryPullRequest] { pullRequests.filter { $0.closes.contains(issue) } }

    // MARK: Páginas

    public func open(_ page: Page) {
        guard page != self.page else { return }
        self.page = page
        detailLoad += 1
        issueDetail = nil
        pullRequestDetail = nil
        files = nil
        detailError = nil
        diffError = nil
        isLoadingDetail = false
        cancelEdit()
    }

    /// Lê a issue ou o PR aberto. Uma edição em andamento é preservada.
    public func loadDetail() async {
        guard let work = work(), let repository else { return }
        detailLoad += 1
        let load = detailLoad
        isLoadingDetail = true
        defer { if load == detailLoad { isLoadingDetail = false } }
        switch page {
        case .issues, .actions: return
        case .issue(let number):
            let result = await Self.result { try await work.issue(repository: repository, number: number) }
            guard load == detailLoad else { return }
            switch result {
            case .success(let issue): issueDetail = issue; detailError = nil
            case .failure(let error): detailError = describe(error)
            }
        case .pullRequest(let number):
            async let detail = Self.result { try await work.pullRequestDetail(repository: repository, number: number) }
            async let diff = Self.result { await Self.split(try await work.pullRequestDiff(repository: repository, number: number)) }
            let detailResult = await detail
            guard load == detailLoad else { return }
            switch detailResult {
            case .success(let value): pullRequestDetail = value; detailError = nil
            case .failure(let error): detailError = describe(error)
            }
            let diffResult = await diff
            guard load == detailLoad else { return }
            switch diffResult {
            case .success(let value): files = value; diffError = nil
            case .failure(let error): diffError = describe(error)
            }
        }
    }

    @concurrent private nonisolated static func split(_ patch: String) async -> [PatchFile] { PatchFile.split(patch) }

    /// A issue com a descrição, lida do serviço se ainda não estiver aberta.
    public func fullIssue(_ issue: RepositoryIssue) async throws -> RepositoryIssue {
        if let issueDetail, issueDetail.id == issue.id { return issueDetail }
        guard let work = work() else { return issue }
        return try await work.issue(repository: issue.repository, number: issue.number)
    }

    // MARK: Nova issue

    /// Monta o preview a partir do texto. Devolve `false` se faltar o título.
    public func makePreview() -> Bool {
        guard let repository else { return false }
        let parsed = IssueDraftParser.parse(promptText, known: labels)
        guard !parsed.title.isEmpty else { return false }
        draft = IssueDraft(repository: repository, title: parsed.title, body: parsed.body, labels: parsed.labels)
        unknownLabels = parsed.unknownLabels
        return true
    }

    /// Fecha o preview e mantém o texto digitado.
    public func discardPreview() {
        draft = nil
        unknownLabels = []
    }

    /// A issue foi criada: o rascunho não é mais necessário.
    public func finishCreation() {
        discardPreview()
        promptText = ""
    }

    // MARK: Edição

    public func beginEdit() {
        guard let issue = issueDetail else { return }
        editBase = issue
        hasConflict = false
        edit = IssueEdit(title: issue.title, body: issue.body ?? "", labels: issue.labels.map(\.name))
    }

    public func cancelEdit() {
        edit = nil
        editBase = nil
        hasConflict = false
    }

    /// Depois de um conflito, mantém o texto do usuário e passa a compará-lo com a versão atual da issue.
    public func keepEditOverCurrentVersion() async {
        await loadDetail()
        guard edit != nil, detailError == nil, let issueDetail else { return }
        editBase = issueDetail
        hasConflict = false
    }
}
