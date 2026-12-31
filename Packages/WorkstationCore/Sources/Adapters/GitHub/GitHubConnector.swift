import Foundation
import Domain
import Application

/// Conector GitHub via GitHub CLI oficial (`gh`). Reutiliza a sessão do `gh`; nunca lê,
/// pede ou exibe tokens. O login é aberto no Terminal por ação do usuário.
public final class GitHubConnector: WorkstationConnector, ConnectorConfigurable, RepositoriesPort, PullRequestsPort,
    WorkItemsPort, AutomationsPort, InboxSourcePort, @unchecked Sendable {
    public typealias RunnerFactory = @Sendable (_ host: String) -> any CommandRunning

    public let descriptor = ConnectorDescriptors.gitHub
    public static let minimumVersion = SemanticVersion("2.60.0")!

    private let locator: ExecutableLocator
    private let runnerFactory: RunnerFactory
    private let openTerminal: @Sendable ([String]) -> Void
    private let lock = NSLock()
    private var manualPath: String?
    private var host = "github.com"
    private var resolved: (path: String, version: SemanticVersion)?
    private var account: String?

    public init(locator: ExecutableLocator = ExecutableLocator(),
                runnerFactory: @escaping RunnerFactory = GitHubConnector.defaultRunner,
                openTerminal: @escaping @Sendable ([String]) -> Void) {
        self.locator = locator
        self.runnerFactory = runnerFactory
        self.openTerminal = openTerminal
    }

    /// Ambiente saneado (sem GH_TOKEN/GITHUB_TOKEN), sem prompts interativos e com o host escolhido.
    public static let defaultRunner: RunnerFactory = { host in
        var env = EnvironmentSanitizer.sanitize(ProcessInfo.processInfo.environment)
        env["GH_PROMPT_DISABLED"] = "1"
        env["GH_NO_UPDATE_NOTIFIER"] = "1"
        env["NO_COLOR"] = "1"
        env["GH_HOST"] = host
        return ProcessRunner(environment: env)
    }

    // MARK: Configuração

    public var configurationFields: [ConnectorConfigurationField] {
        [ConnectorConfigurationField(key: "host", label: AppText("adapters.gitHubHost", "Host do GitHub"),
                                     help: AppText("adapters.optionalUseItForGitHubEnterprise", "Opcional. Use para GitHub Enterprise Server; o padrão é github.com."),
                                     placeholder: .verbatim("github.com"), kind: .text),
         ConnectorConfigurationField(key: "executablePath", label: AppText("adapters.pathToTheGhExecutable", "Caminho do executável gh"),
                                     help: AppText("adapters.optionalUseItWhenGhIsnt", "Opcional. Use quando o gh não for encontrado automaticamente."),
                                     placeholder: .verbatim("/opt/homebrew/bin/gh"), kind: .executablePath)]
    }

    public func apply(configuration: [String: String]) async {
        lock.withLock {
            manualPath = configuration["executablePath"]
            let h = configuration["host"]?.trimmingCharacters(in: .whitespaces) ?? ""
            host = h.isEmpty ? "github.com" : h
            resolved = nil
            account = nil
        }
    }

    static func isValidHost(_ host: String) -> Bool {
        host.wholeMatch(of: /[A-Za-z0-9]([A-Za-z0-9\-\.]{0,251}[A-Za-z0-9])?(:[0-9]{1,5})?/) != nil
    }

    // MARK: Ciclo de vida

    public func checkPrerequisites() async -> ConnectionState {
        let manual = lock.withLock { manualPath }
        guard let found = await locator.locate("gh", manualPath: manual) else { return .toolMissing(tool: "gh") }
        guard let result = try? await runnerFactory(currentHost).run(found.path, ["--version"], workingDirectory: nil, timeout: 10),
              result.exitCode == 0, let version = SemanticVersion(result.stdout) else {
            return .error(NormalizedError(code: "version-unreadable", message: AppText("adapters.couldntReadTheGhVersionAt", "Não foi possível ler a versão do gh em \(found.path).", found.path)))
        }
        guard version >= Self.minimumVersion else {
            return .incompatibleVersion(found: version.description, required: AppText("adapters.minimumVersionOrLater", "\(Self.minimumVersion) ou mais recente", "\(Self.minimumVersion)"))
        }
        lock.withLock { resolved = (found.path, version) }
        return .checking
    }

    private var currentHost: String { lock.withLock { host } }

    public func currentState() async -> ConnectionState {
        let host = currentHost
        guard Self.isValidHost(host) else {
            return .error(NormalizedError(code: "invalid-host", message: AppText("adapters.invalidHostUseOnlyTheName", "Host inválido: use somente o nome, como github.com.")))
        }
        do {
            // Sem --show-token: a sessão é verificada sem exibir credenciais.
            let result = try await gh(["auth", "status", "--json", "hosts", "--hostname", host], allowFailure: true)
            guard let data = result.stdout.data(using: .utf8), let json = try? JSONValue.parse(data) else {
                return result.exitCode == 0 ? .ready(details(account: nil)) : .loginRequired
            }
            let entries = json["hosts"]?[host]?.array ?? []
            guard let entry = entries.first(where: { $0["active"]?.bool == true }) ?? entries.first else { return .loginRequired }
            if entry["state"]?.string == "success" {
                let login = entry["login"]?.string
                lock.withLock { account = login }
                return .ready(details(account: login))
            }
            return .sessionExpired
        } catch let state as StateError {
            return state.state
        } catch {
            return .error(normalize(error, scope: nil))
        }
    }

    /// Login da sessão do `gh`, lido se ainda não for conhecido.
    func login() async throws -> String {
        if let account = lock.withLock({ account }) { return account }
        _ = await currentState()
        guard let account = lock.withLock({ account }) else { throw Self.classify("gh auth login", scope: nil) }
        return account
    }

    private func details(account: String?) -> ConnectionDetails {
        let info = lock.withLock { resolved }
        return ConnectionDetails(account: account, host: currentHost, toolPath: info?.path, toolVersion: info?.version.description)
    }

    public func connect() async -> ConnectionState {
        let host = currentHost
        guard Self.isValidHost(host) else {
            return .error(NormalizedError(code: "invalid-host", message: AppText("adapters.invalidHostUseOnlyTheName", "Host inválido: use somente o nome, como github.com.")))
        }
        let state = await currentState()
        guard state == .loginRequired || state == .sessionExpired else { return state }
        guard let path = lock.withLock({ resolved?.path }) else { return state }
        openTerminal([path, "auth", "login", "--web", "--hostname", host, "--git-protocol", "https"])
        return .loginRequired
    }

    public func testConnection() async -> ConnectionState {
        let pre = await checkPrerequisites()
        return pre == .checking ? await currentState() : pre
    }

    public func reconnect() async -> ConnectionState { await connect() }

    /// Para de usar o GitHub no app. A sessão do gh continua no computador.
    public func disconnect() async -> ConnectionState {
        lock.withLock { account = nil }
        return .disconnected
    }

    public func capabilities() async -> [Capability: CapabilityStatus] {
        [.repositories: .available, .pullRequests: .available, .workItems: .available, .automations: .available, .notifications: .available]
    }

    // MARK: Repositórios

    public func listRepositories() async throws -> [Repository] {
        let json = try await ghJSON(["repo", "list", "--limit", "100", "--json", "nameWithOwner,name,description,isPrivate,defaultBranchRef,url,updatedAt"])
        return (json.array ?? []).compactMap { r in
            guard let scope = r["nameWithOwner"]?.string else { return nil }
            return Repository(scope: scope, name: r["name"]?.string ?? scope, detail: r["description"]?.string?.nonEmpty,
                              isPrivate: r["isPrivate"]?.bool ?? false, defaultBranch: r["defaultBranchRef"]?["name"]?.string,
                              url: r["url"]?.string.flatMap(URL.init(string:)), updatedAt: Self.date(r["updatedAt"]))
        }
    }

    public func listBranches(repository: String) async throws -> [String] {
        try Self.checkScope(repository)
        let out = try await gh(["api", "repos/\(repository)/branches?per_page=100", "--jq", ".[].name"]).stdout
        return out.split(separator: "\n").map(String.init)
    }

    // MARK: Pull requests

    public func listPullRequests(repository: String?) async throws -> [PullRequest] {
        guard let repository else {
            let json = try await ghJSON(["search", "prs", "--involves", "@me", "--state", "open", "--limit", "50", "--json",
                                         "number,title,repository,author,isDraft,state,updatedAt,url"])
            return (json.array ?? []).compactMap { Self.pullRequest($0, repository: $0["repository"]?["nameWithOwner"]?.string) }
        }
        try Self.checkScope(repository)
        let json = try await ghJSON(["pr", "list", "-R", repository, "--state", "open", "--limit", "50", "--json", Self.prFields], scope: repository)
        return (json.array ?? []).compactMap { Self.pullRequest($0, repository: repository) }
    }

    static let prFields = "number,title,author,headRefName,baseRefName,isDraft,state,reviewDecision,statusCheckRollup,updatedAt,url"

    public func pullRequest(repository: String, number: Int) async throws -> PullRequest? {
        try Self.checkScope(repository)
        let json = try await ghJSON(["pr", "view", String(number), "-R", repository, "--json", Self.prFields], scope: repository)
        return Self.pullRequest(json, repository: repository)
    }

    public func createPullRequest(_ draft: PullRequestDraft) async throws -> PullRequest {
        try Self.checkScope(draft.repository)
        var args = ["pr", "create", "-R", draft.repository, "--base", draft.targetBranch, "--head", draft.sourceBranch,
                    "--title", draft.title, "--body", draft.body]
        if draft.isDraft { args.append("--draft") }
        let out = try await gh(args, scope: draft.repository).stdout
        let url = out.split(separator: "\n").last.map(String.init)?.trimmingCharacters(in: .whitespaces)
        let number = url.flatMap { Int($0.split(separator: "/").last ?? "") } ?? 0
        return PullRequest(number: number, title: draft.title, repository: draft.repository, sourceBranch: draft.sourceBranch,
                           targetBranch: draft.targetBranch, state: draft.isDraft ? .draft : .open, url: url.flatMap(URL.init(string:)))
    }

    public func review(_ pr: PullRequest, action: ReviewAction, body: String) async throws {
        try Self.checkScope(pr.repository)
        let flag = switch action {
        case .approve: "--approve"
        case .requestChanges: "--request-changes"
        case .comment: "--comment"
        }
        _ = try await gh(["pr", "review", String(pr.number), "-R", pr.repository, flag, "--body", body], scope: pr.repository)
    }

    public func merge(_ pr: PullRequest, method: MergeMethod) async throws {
        try Self.checkScope(pr.repository)
        _ = try await gh(["pr", "merge", String(pr.number), "-R", pr.repository, "--\(method.rawValue)"], scope: pr.repository)
    }

    // MARK: Issues

    static let issueSearchFields = "number,title,repository,state,labels,updatedAt,url"

    public func listAssigned() async throws -> [WorkItem] {
        let json = try await ghJSON(["search", "issues", "--assignee", "@me", "--state", "open", "--limit", "50", "--json", Self.issueSearchFields])
        return (json.array ?? []).compactMap { i in
            guard let number = i["number"]?.number.map(Int.init), let scope = i["repository"]?["nameWithOwner"]?.string else { return nil }
            let state = i["state"]?.string?.lowercased() ?? "open"
            return WorkItem(number: number, title: i["title"]?.string ?? "", scope: scope, state: state, isOpen: state == "open",
                            assignee: lock.withLock { account }, labels: (i["labels"]?.array ?? []).compactMap { $0["name"]?.string },
                            url: i["url"]?.string.flatMap(URL.init(string:)), updatedAt: Self.date(i["updatedAt"]))
        }
    }

    public func createWorkItem(_ draft: WorkItemDraft) async throws -> WorkItem {
        try Self.checkScope(draft.scope)
        let out = try await gh(["issue", "create", "-R", draft.scope, "--title", draft.title, "--body", draft.body], scope: draft.scope).stdout
        let url = out.split(separator: "\n").last.map(String.init)?.trimmingCharacters(in: .whitespaces)
        let number = url.flatMap { Int($0.split(separator: "/").last ?? "") } ?? 0
        return WorkItem(number: number, title: draft.title, scope: draft.scope, state: "open", isOpen: true, url: url.flatMap(URL.init(string:)))
    }

    public func change(_ item: WorkItem, _ change: WorkItemChange) async throws -> WorkItem {
        try Self.checkScope(item.scope)
        var updated = item
        let n = String(item.number)
        switch change {
        case .close, .setState("closed"):
            _ = try await gh(["issue", "close", n, "-R", item.scope], scope: item.scope)
            updated.state = "closed"
            updated.isOpen = false
        case .reopen, .setState("open"):
            _ = try await gh(["issue", "reopen", n, "-R", item.scope], scope: item.scope)
            updated.state = "open"
            updated.isOpen = true
        case .setState(let other):
            throw WorkError.notPermitted(AppText("adapters.theOtherStateDoesntExistIn", "Estado \(other) não existe em Issues do GitHub.", other))
        case .edit(let title, let body):
            var args = ["issue", "edit", n, "-R", item.scope, "--title", title]
            if let body { args += ["--body", body] }
            _ = try await gh(args, scope: item.scope)
            updated.title = title
        }
        return updated
    }

    public func states(scope: String, kind: String) async throws -> [String] { ["open", "closed"] }

    // MARK: Actions

    public func listPipelines(scope: String) async throws -> [Pipeline] {
        try Self.checkScope(scope)
        let json = try await ghJSON(["workflow", "list", "-R", scope, "--all", "--json", "id,name,path,state"], scope: scope)
        var pipelines: [Pipeline] = []
        for w in json.array ?? [] where w["state"]?.string == "active" {
            guard let id = w["id"]?.number.map({ String(Int($0)) }) else { continue }
            let yaml = try? await gh(["workflow", "view", id, "-R", scope, "--yaml"], scope: scope).stdout
            pipelines.append(Pipeline(id: id, name: w["name"]?.string ?? id, scope: scope,
                                      canDispatch: yaml.map { $0.contains("workflow_dispatch") }))
        }
        return pipelines
    }

    public func listRuns(scope: String) async throws -> [PipelineRun] {
        try Self.checkScope(scope)
        let json = try await ghJSON(["run", "list", "-R", scope, "--limit", "30", "--json",
                                     "databaseId,displayTitle,workflowName,status,conclusion,headBranch,event,createdAt,url"], scope: scope)
        return (json.array ?? []).compactMap { r in
            guard let id = r["databaseId"]?.number.map({ String(Int($0)) }) else { return nil }
            return PipelineRun(id: id, title: r["displayTitle"]?.string ?? "", pipeline: r["workflowName"]?.string ?? "", scope: scope,
                               status: Self.runStatus(r["status"]?.string, r["conclusion"]?.string), branch: r["headBranch"]?.string,
                               event: r["event"]?.string, url: r["url"]?.string.flatMap(URL.init(string:)), createdAt: Self.date(r["createdAt"]))
        }
    }

    public func dispatch(_ pipeline: Pipeline, ref: String) async throws {
        guard pipeline.canDispatch == true else {
            throw WorkError.notPermitted(AppText("adapters.theNameWorkflowDoesntAcceptManual", "O workflow \(pipeline.name) não aceita disparo manual (workflow_dispatch).", pipeline.name))
        }
        try Self.checkScope(pipeline.scope)
        _ = try await gh(["workflow", "run", pipeline.id, "-R", pipeline.scope, "--ref", ref], scope: pipeline.scope)
    }

    public func cancel(_ run: PipelineRun) async throws {
        try Self.checkScope(run.scope)
        _ = try await gh(["run", "cancel", run.id, "-R", run.scope], scope: run.scope)
    }

    public func rerun(_ run: PipelineRun) async throws {
        try Self.checkScope(run.scope)
        var args = ["run", "rerun", run.id, "-R", run.scope]
        if run.status == .failed { args.append("--failed") }
        _ = try await gh(args, scope: run.scope)
    }

    public func log(_ run: PipelineRun) async throws -> String {
        try Self.checkScope(run.scope)
        let flag = run.status == .failed ? "--log-failed" : "--log"
        return DiagnosticRedactor.redact(try await gh(["run", "view", run.id, "-R", run.scope, flag], scope: run.scope, timeout: 60).stdout)
    }

    // MARK: Entrada

    public func inboxItems() async throws -> [InboxItem] {
        async let issues = listAssigned()
        async let reviews = ghJSON(["search", "prs", "--review-requested", "@me", "--state", "open", "--limit", "50", "--json",
                                    "number,title,repository,updatedAt,url"])
        var items = try await issues.map { i in
            InboxItem(id: "github:issue:\(i.id)", source: descriptor.id, kind: .assignment, title: i.title,
                      detail: AppText("adapters.issueAssignedId", "Issue atribuída · \(i.id)", i.id), url: i.url, date: i.updatedAt)
        }
        for p in try await reviews.array ?? [] {
            guard let n = p["number"]?.number.map(Int.init), let repo = p["repository"]?["nameWithOwner"]?.string else { continue }
            items.append(InboxItem(id: "github:review:\(repo)#\(n)", source: descriptor.id, kind: .reviewRequest,
                                   title: p["title"]?.string ?? "", detail: AppText("adapters.reviewRequestedRepoN", "Revisão solicitada · \(repo)#\(n)", repo, "\(n)"),
                                   url: p["url"]?.string.flatMap(URL.init(string:)), date: Self.date(p["updatedAt"])))
        }
        return items
    }

    // MARK: Execução

    struct StateError: Error { let state: ConnectionState }

    private func executable() async throws -> String {
        if let path = lock.withLock({ resolved?.path }) { return path }
        let pre = await checkPrerequisites()
        guard pre == .checking, let path = lock.withLock({ resolved?.path }) else { throw StateError(state: pre) }
        return path
    }

    @discardableResult
    func gh(_ args: [String], scope: String? = nil, allowFailure: Bool = false, timeout: Double = 30) async throws -> CommandResult {
        let path = try await executable()
        let result = try await runnerFactory(currentHost).run(path, args, workingDirectory: nil, timeout: timeout)
        if result.exitCode != 0 && !allowFailure { throw Self.classify(result.stderr, scope: scope) }
        return result
    }

    func ghJSON(_ args: [String], scope: String? = nil) async throws -> JSONValue {
        let out = try await gh(args, scope: scope).stdout
        guard let data = out.data(using: .utf8), let json = try? JSONValue.parse(data) else {
            throw WorkError.failed(NormalizedError(code: "github-parse", message: AppText("adapters.unexpectedResponseFromGh", "Resposta inesperada do gh.")))
        }
        return json
    }

    static func classify(_ stderr: String, scope: String?) -> WorkError {
        let text = stderr.lowercased()
        if text.contains("disabled issues") {
            return .failed(NormalizedError(code: "github-issues-disabled", message: AppText("adapters.issuesAreDisabledInThisRepository", "As issues estão desativadas neste repositório.")))
        }
        if text.contains("http 406") {
            return .failed(NormalizedError(code: "github-diff-too-large", message: AppText("adapters.theDiffIsTooLargeFor", "O diff é grande demais para o GitHub enviar."),
                                           recovery: AppText("adapters.openThePullRequestInThe", "Abra o pull request no navegador.")))
        }
        if text.contains("resource not accessible") || text.contains("http 403") || text.contains("must have admin")
            || text.contains("permission") {
            return .notPermitted(scope.map { AppText("github.noPermissionIn", "Sem permissão para esta ação em \($0).", $0) } ?? AppText("github.noPermission", "Sem permissão para esta ação."))
        }
        if text.contains("gh auth login") || text.contains("authentication") || text.contains("http 401") {
            return .failed(NormalizedError(code: "github-session", message: AppText("adapters.theGitHubSessionExpired", "A sessão do GitHub expirou."),
                                           recovery: AppText("adapters.useReconnectInSettings", "Use Reconectar em Configurações.")))
        }
        if text.contains("error connecting to") || text.contains("no such host") || text.contains("could not resolve host")
            || text.contains("network is unreachable") {
            return .failed(NormalizedError(code: "github-offline", message: AppText("adapters.cantConnectToGitHub", "Sem conexão com o GitHub."), recovery: AppText("adapters.checkYourNetworkAndTryAgain", "Verifique a rede e tente de novo.")))
        }
        if text.contains("could not resolve") || text.contains("http 404") {
            return .failed(NormalizedError(code: "github-not-found", message: scope.map { AppText("github.notFoundScope", "Não encontrado: \($0).", $0) } ?? AppText("github.notFound", "Não encontrado.")))
        }
        let line = stderr.split(separator: "\n").first.map { AppText.verbatim(DiagnosticRedactor.redact(String($0))) }
        return .failed(NormalizedError(code: "github-error", message: line ?? AppText("github.ghFailed", "Falha no gh.")))
    }

    private func normalize(_ error: Error, scope: String?) -> NormalizedError {
        if case .failed(let e)? = error as? WorkError { return e }
        return NormalizedError(code: "github-error", message: DiagnosticRedactor.redact(String(describing: error)))
    }

    static func checkScope(_ scope: String) throws {
        guard scope.wholeMatch(of: /[A-Za-z0-9_.\-]+\/[A-Za-z0-9_.\-]+/) != nil else {
            throw WorkError.failed(NormalizedError(code: "invalid-repository", message: AppText("adapters.invalidRepositoryScope", "Repositório inválido: \(scope).", scope)))
        }
    }

    static func pullRequest(_ p: JSONValue, repository: String?) -> PullRequest? {
        guard let n = p["number"]?.number.map(Int.init), let repository else { return nil }
        let raw = p["state"]?.string?.lowercased() ?? "open"
        let state: PullRequest.State = p["isDraft"]?.bool == true && raw == "open" ? .draft
            : PullRequest.State(rawValue: raw) ?? .open
        let review: ReviewState = switch p["reviewDecision"]?.string {
        case "APPROVED": .approved
        case "CHANGES_REQUESTED": .changesRequested
        case "REVIEW_REQUIRED": .reviewRequired
        default: .none
        }
        return PullRequest(number: n, title: p["title"]?.string ?? "", repository: repository, author: p["author"]?["login"]?.string,
                           sourceBranch: p["headRefName"]?.string, targetBranch: p["baseRefName"]?.string, state: state,
                           review: review, checks: checks(p["statusCheckRollup"]), url: p["url"]?.string.flatMap(URL.init(string:)),
                           updatedAt: date(p["updatedAt"]))
    }

    static func checks(_ rollup: JSONValue?) -> ChecksState {
        guard let items = rollup?.array, !items.isEmpty else { return .none }
        var pending = false
        for c in items {
            let conclusion = (c["conclusion"]?.string ?? c["state"]?.string ?? "").uppercased()
            if ["FAILURE", "ERROR", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE"].contains(conclusion) { return .failing }
            if conclusion.isEmpty || conclusion == "PENDING" || conclusion == "EXPECTED" || c["status"]?.string == "IN_PROGRESS" { pending = true }
        }
        return pending ? .pending : .passing
    }

    static func runStatus(_ status: String?, _ conclusion: String?) -> PipelineRun.Status {
        switch status {
        case "queued", "waiting", "requested", "pending": return .queued
        case "in_progress": return .running
        case "completed":
            switch conclusion {
            case "success": return .succeeded
            case "failure", "timed_out", "startup_failure": return .failed
            case "cancelled": return .cancelled
            default: return .other
            }
        default: return .other
        }
    }

    static func date(_ value: JSONValue?) -> Date? {
        value?.string.flatMap { try? Date($0, strategy: .iso8601) }
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
