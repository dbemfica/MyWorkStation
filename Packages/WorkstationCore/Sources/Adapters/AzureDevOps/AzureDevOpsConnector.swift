import Foundation
import Domain
import Application

/// Conector Azure DevOps via API REST 7.1, autenticado com um PAT informado pela pessoa.
/// O PAT fica no `SecretStore`, vinculado à organização: trocar de organização nunca o envia a outra.
public final class AzureDevOpsConnector: WorkstationConnector, ConnectorConfigurable, ConnectorSecretsConfigurable, RepositoriesPort,
    PullRequestsPort, WorkItemsPort, BoardPort, AutomationsPort, InboxSourcePort, ProjectsPort, @unchecked Sendable {
    public let descriptor = ConnectorDescriptors.azureDevOps
    static let patKey = "pat"

    private let http: any HTTPClient
    private let secrets: any SecretStore
    private let lock = NSLock()
    private var organization = ""
    private var project = ""
    private var pat: String?
    /// Projetos lidos na conexão atual, usados nas consultas que o serviço só aceita por projeto.
    private var knownProjects: [String]?
    private var identity: (id: String, account: String?)?
    private var stateCache: [WorkItemType: [WorkItemState]] = [:]

    struct WorkItemState: Sendable { let name: String; let category: String }

    public init(http: any HTTPClient = URLSessionHTTPClient.isolated(), secrets: any SecretStore) {
        self.http = http
        self.secrets = secrets
    }

    // MARK: Configuração

    public var configurationFields: [ConnectorConfigurationField] {
        [ConnectorConfigurationField(key: "organization", label: AppText("adapters.organization", "Organização"),
                                     help: AppText("adapters.organizationUrlSuchAsHttpsDev", "URL da organização, como https://dev.azure.com/minha-org."),
                                     placeholder: .verbatim("https://dev.azure.com/minha-org"), kind: .text),
         ConnectorConfigurationField(key: "project", label: AppText("adapters.projectOptional", "Projeto (opcional)"),
                                     help: AppText("adapters.leaveBlankToUseEveryProject", "Deixe em branco para usar todos os projetos que o PAT alcança."),
                                     placeholder: AppText("adapters.allProjects", "Todos os projetos"), kind: .text),
         ConnectorConfigurationField(key: Self.patKey, label: AppText("adapters.personalAccessTokenPat", "Token de acesso pessoal (PAT)"),
                                     help: AppText("adapters.createThePatForThisOrganization", "Crie o PAT para esta organização, com leitura em Project and Team, Work Items, Code e Build. Para editar, inclua escrita em Work Items e Code e execução em Build. Fica só no Keychain deste Mac."),
                                     placeholder: AppText("adapters.pasteThePat", "Cole o PAT"), kind: .secret)]
    }

    public func apply(configuration: [String: String]) async {
        lock.withLock {
            organization = (configuration["organization"] ?? "").trimmingCharacters(in: .whitespaces)
            while organization.hasSuffix("/") { organization.removeLast() }
            project = (configuration["project"] ?? "").trimmingCharacters(in: .whitespaces)
            forget()
        }
    }

    /// Descarta o que foi lido com a configuração anterior. Chamar com `lock` tomado.
    private func forget() {
        pat = nil
        identity = nil
        knownProjects = nil
        stateCache = [:]
    }

    public func hasSecret(_ key: String) async -> Bool {
        let org = target.org
        return key == Self.patKey && !org.isEmpty && secrets.contains(account: org)
    }

    public func setSecret(_ value: String?, for key: String) async throws {
        guard key == Self.patKey else { return }
        let org = target.org
        guard Self.isValidOrganization(org) else {
            throw WorkError.failed(NormalizedError(code: "azure-configuration", message: AppText("adapters.enterTheOrganizationBeforeThePat", "Informe a organização antes do PAT.")))
        }
        let secret = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if secret.isEmpty { try secrets.delete(account: org) } else { try secrets.save(secret, account: org) }
        lock.withLock { forget() }
    }

    static func isValidOrganization(_ url: String) -> Bool {
        url.wholeMatch(of: /https:\/\/dev\.azure\.com\/[A-Za-z0-9][A-Za-z0-9\-_.]{0,63}/) != nil
            || url.wholeMatch(of: /https:\/\/[A-Za-z0-9][A-Za-z0-9\-]{0,63}\.visualstudio\.com/) != nil
    }

    static func isValidName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 64 && !name.hasPrefix("-") && name != "." && name != ".."
            && name.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
            && !name.contains(where: { "\\/:*?\"<>|;#$%&+,".contains($0) })
    }

    var target: (org: String, project: String) { lock.withLock { (organization, project) } }

    // MARK: Ciclo de vida

    private func configurationError() -> NormalizedError? {
        let (org, project) = target
        if org.isEmpty {
            return NormalizedError(code: "azure-configuration", message: AppText("adapters.enterTheOrganization", "Informe a organização."),
                                   recovery: AppText("adapters.openTheAzureDevOpsDetailsIn", "Abra os detalhes do Azure DevOps em Configurações."))
        }
        if !Self.isValidOrganization(org) {
            return NormalizedError(code: "azure-configuration", message: AppText("adapters.invalidOrganizationUseHttpsDevAzure", "Organização inválida: use https://dev.azure.com/sua-org."))
        }
        if !project.isEmpty && !Self.isValidName(project) {
            return NormalizedError(code: "azure-configuration", message: AppText("adapters.invalidProjectName", "Nome de projeto inválido."))
        }
        return nil
    }

    /// Cliente com o PAT da organização atual. O segredo é lido do armazenamento uma vez por configuração.
    private func client() throws -> AzureDevOpsClient {
        if let e = configurationError() { throw WorkError.failed(e) }
        let org = target.org
        if let known = lock.withLock({ organization == org ? pat : nil }) {
            return AzureDevOpsClient(http: http, organization: org, pat: known)
        }
        guard let stored = try secrets.read(account: org), !stored.isEmpty else {
            throw WorkError.failed(NormalizedError(code: "azure-pat", message: AppText("adapters.enterThisOrganizationsPersonalAccessToken", "Informe o token de acesso pessoal (PAT) desta organização."),
                                                   recovery: AppText("adapters.openTheAzureDevOpsDetailsIn", "Abra os detalhes do Azure DevOps em Configurações.")))
        }
        lock.withLock { if organization == org { pat = stored } }
        return AzureDevOpsClient(http: http, organization: org, pat: stored)
    }

    public func checkPrerequisites() async -> ConnectionState {
        configurationError().map(ConnectionState.error) ?? .checking
    }

    static let invalidPAT = NormalizedError(code: "azure-pat-invalid", message: AppText("adapters.azureDevOpsDidntAcceptThePat", "O Azure DevOps não aceitou o PAT: ele pode ter expirado, sido revogado ou ser de outra organização."),
                                            recovery: AppText("adapters.createAnotherPatAndEnterIt", "Crie outro PAT e informe-o nos detalhes do Azure DevOps em Configurações."))

    public func currentState() async -> ConnectionState {
        do {
            let client = try client()
            let me = try await loadIdentity(client)
            let (org, project) = target
            do {
                if project.isEmpty {
                    let first = try await client.json("GET", "_apis/projects", query: [("$top", "1")])
                    if first["value"]?.array?.isEmpty != false {
                        return .insufficientPermission(AppText("adapters.thePatCantAccessAnyProject", "O PAT não alcança nenhum projeto desta organização. Confira o escopo \(AzureScope.project.rawValue).", AzureScope.project.rawValue))
                    }
                } else {
                    _ = try await client.json("GET", "_apis/projects/\(AzureDevOpsClient.encode(project))")
                }
            } catch let e as AzureFailure where e != .offline {
                // O PAT já foi aceito: aqui a falha é de escopo, permissão ou nome do projeto.
                switch Self.workError(e, scope: .project) {
                case .notPermitted(let m): return .insufficientPermission(m)
                case .failed(let n): return .error(n)
                case .conflict: return .error(NormalizedError(code: "azure-error", message: AppText("adapters.couldntConfirmTheProject", "Falha ao confirmar o projeto.")))
                }
            }
            return .ready(ConnectionDetails(account: me.account, host: URL(string: org)?.host, organization: org, project: project.isEmpty ? nil : project))
        } catch AzureFailure.signIn {
            return .error(Self.invalidPAT)
        } catch AzureFailure.offline {
            return .offline(lastSync: nil)
        } catch let e as AzureFailure {
            if case .failed(let n) = Self.workError(e, scope: .project) { return .error(n) }
            return .error(Self.invalidPAT)
        } catch WorkError.failed(let n) {
            return .error(n)
        } catch {
            return .error(NormalizedError(code: "azure-error", message: DiagnosticRedactor.redact(String(describing: error))))
        }
    }

    /// `connectionData` só existe como prévia. Numa organização com projetos públicos, um PAT inválido
    /// recebe 200 como usuário anônimo, que aqui conta como PAT recusado.
    private func loadIdentity(_ client: AzureDevOpsClient) async throws -> (id: String, account: String?) {
        let user = try await client.json("GET", "_apis/connectionData", version: "7.1-preview.1")["authenticatedUser"]
        guard let id = user?["id"]?.string, id != "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa" else { throw AzureFailure.signIn }
        let me = (id, user?["properties"]?["Account"]?["$value"]?.string ?? user?["providerDisplayName"]?.string)
        lock.withLock { if organization == client.organization { identity = me } }
        return me
    }

    /// Identificador da conta do PAT, usado em votos e filtros de revisão.
    func myID() async throws -> String {
        if let id = lock.withLock({ identity?.id }) { return id }
        let client = try client()
        do { return try await loadIdentity(client).id } catch let e as AzureFailure { throw Self.workError(e, scope: .project) }
    }

    /// Conta do PAT, em geral um e-mail; `nil` quando o serviço não a informa.
    func myAccount() async throws -> String? {
        _ = try await myID()
        return lock.withLock { identity?.account }
    }

    public func connect() async -> ConnectionState { await testConnection() }

    public func testConnection() async -> ConnectionState {
        let pre = await checkPrerequisites()
        return pre == .checking ? await currentState() : pre
    }

    /// Relê o PAT do armazenamento antes de testar.
    public func reconnect() async -> ConnectionState {
        lock.withLock { forget() }
        return await testConnection()
    }

    /// Apaga o PAT desta organização, que é uma credencial só do app. O token continua válido no Azure DevOps.
    public func disconnect() async -> ConnectionState {
        let org = target.org
        lock.withLock { forget() }
        guard !org.isEmpty else { return .disconnected }
        do { try secrets.delete(account: org) } catch WorkError.failed(let n) { return .error(n) } catch {
            return .error(NormalizedError(code: "keychain", message: AppText("adapters.couldntDeleteThePatFromThe", "Não foi possível apagar o PAT do Keychain.")))
        }
        return .disconnected
    }

    /// Uma leitura mínima por área mostra o que o PAT alcança de fato.
    public func capabilities() async -> [Capability: CapabilityStatus] {
        async let work = probe(.work) { try await $0.wiql(Self.assignedWIQL, top: 1) }
        async let code = probe(.code) { try await $0.get("git/repositories", scope: .code) }
        async let build = probe(.build) { try await $0.probeBuild() }
        let (w, c, b) = await (work, code, build)
        return [.workItems: w, .repositories: c, .pullRequests: c, .automations: b, .notifications: w == .available ? w : c]
    }

    private func probe<T: Sendable>(_ scope: AzureScope, _ read: @Sendable (AzureDevOpsConnector) async throws -> T) async -> CapabilityStatus {
        do { _ = try await read(self); return .available }
        catch WorkError.notPermitted { return .absent(reason: AppText("adapters.thePatDoesntHaveTheRawValue", "O PAT não tem o escopo \(scope.rawValue).", scope.rawValue)) }
        catch WorkError.failed(let e) { return .failed(e) }
        catch { return .failed(NormalizedError(code: "azure-error", message: AppText("adapters.couldntVerifyRawValue", "Falha ao verificar \(scope.rawValue).", scope.rawValue))) }
    }

    /// Sem projeto configurado, basta um projeto acessível para mostrar Pipelines.
    private func probeBuild() async throws {
        let projects = try await scopedProjects()
        for (index, project) in projects.prefix(Self.probedProjects).enumerated() {
            do {
                _ = try await get("build/definitions", in: project, query: [("$top", "1")], scope: .build)
                return
            } catch WorkError.notPermitted(let m) {
                if index == min(projects.count, Self.probedProjects) - 1 { throw WorkError.notPermitted(m) }
            }
        }
    }

    private static let probedProjects = 5

    // MARK: Projetos

    private static let projectPage = 100

    public func listProjects() async throws -> [String] {
        let (org, project) = target
        if !project.isEmpty { return [project] }
        var names: [String] = []
        while true {
            let page = try await get("projects", query: [("$top", String(Self.projectPage)), ("$skip", String(names.count))], scope: .project)["value"]?.array ?? []
            names += page.compactMap { $0["name"]?.string }
            if page.count < Self.projectPage { break }
        }
        names.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        lock.withLock { if organization == org, self.project.isEmpty { knownProjects = names } }
        return names
    }

    func scopedProjects() async throws -> [String] {
        if let known = lock.withLock({ knownProjects }) { return known }
        return try await listProjects()
    }

    // MARK: Entrada

    /// Cada fonte depende de um escopo: sem permissão numa delas, a outra ainda aparece.
    public func inboxItems() async throws -> [InboxItem] {
        var inbox: [InboxItem] = []
        var denied: [WorkError] = []
        do {
            inbox += try await listAssigned().map { i in
                InboxItem(id: "azure:item:\(i.id)", source: descriptor.id, kind: .assignment, title: i.title,
                          detail: AppText("adapters.kindAssignedNumberState", "\(i.kind) atribuído · #\(i.number) · \(i.state)", i.kind, "\(i.number)", i.state), url: i.url, date: i.updatedAt)
            }
        } catch let e as WorkError { if case .notPermitted = e { denied.append(e) } else { throw e } }
        do {
            inbox += try await listReviewRequests().map { pr in
                InboxItem(id: "azure:review:\(pr.id)", source: descriptor.id, kind: .reviewRequest, title: pr.title,
                          detail: AppText("adapters.reviewRequestedRepositoryNumber", "Revisão solicitada · \(pr.repository) !\(pr.number)", pr.repository, "\(pr.number)"), url: pr.url, date: pr.updatedAt)
            }
        } catch let e as WorkError { if case .notPermitted = e { denied.append(e) } else { throw e } }
        if denied.count == 2 { throw denied[0] }
        return inbox
    }

    // MARK: Pedidos

    /// `project` escolhe o projeto do pedido; sem ele, vale o configurado ou, na falta, a organização inteira.
    private func apiPath(_ path: String, in project: String?) -> String {
        let name = project ?? target.project
        return name.isEmpty ? "_apis/\(path)" : "\(AzureDevOpsClient.encode(name))/_apis/\(path)"
    }

    func get(_ path: String, in project: String? = nil, query: [(String, String)] = [], scope: AzureScope) async throws -> JSONValue {
        try await request("GET", path, in: project, query: query, scope: scope)
    }

    func request(_ method: String, _ path: String, in project: String? = nil, query: [(String, String)] = [], body: JSONValue? = nil,
                 contentType: String = "application/json", scope: AzureScope, version: String = AzureDevOpsClient.version, isWrite: Bool = false) async throws -> JSONValue {
        let client = try client()
        do {
            return try await client.json(method, apiPath(path, in: project), query: query, body: body, contentType: contentType,
                                         version: version, isWrite: isWrite)
        } catch let e as AzureFailure { throw Self.workError(e, scope: scope) }
    }

    func text(_ path: String, in project: String? = nil, query: [(String, String)] = [], scope: AzureScope) async throws -> String {
        let client = try client()
        do {
            return String(decoding: try await client.data("GET", apiPath(path, in: project), query: query, accept: "text/plain"), as: UTF8.self)
        } catch let e as AzureFailure { throw Self.workError(e, scope: scope) }
    }

    func cachedStates(_ type: WorkItemType) -> [WorkItemState]? { lock.withLock { stateCache[type] } }
    func cacheStates(_ states: [WorkItemState], type: WorkItemType) { lock.withLock { stateCache[type] = states } }

    /// Projeto de um item ou repositório, já conferido para entrar no caminho do pedido.
    func checkedProject(_ name: String) throws -> String {
        let project = name.isEmpty ? target.project : name
        guard Self.isSafeSegment(project) else {
            throw WorkError.failed(NormalizedError(code: "azure-project", message: AppText("adapters.chooseTheProject", "Escolha o projeto.")))
        }
        return project
    }

    /// Nomes vindos do serviço podem ter caracteres que a configuração recusa; todos são codificados na URL.
    static func isSafeSegment(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/")
            && name.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
    }

    func webURL(_ path: String, project: String) -> URL? {
        let org = target.org
        guard let p = project.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: "\(org)/\(p)/\(path)")
    }

    static let unexpected = WorkError.failed(NormalizedError(code: "azure-parse", message: AppText("adapters.unexpectedResponseFromAzureDevOps", "Resposta inesperada do Azure DevOps.")))

    static func workError(_ failure: AzureFailure, scope: AzureScope) -> WorkError {
        let denied = WorkError.notPermitted(AppText("adapters.youDontHavePermissionForThis", "Sem permissão para esta ação. Confira se o PAT é válido e tem o escopo \(scope.rawValue).", scope.rawValue))
        switch failure {
        case .signIn: return denied
        case .unreadable: return unexpected
        case .offline:
            return .failed(NormalizedError(code: "azure-offline", message: AppText("adapters.cantConnectToAzureDevOps", "Sem conexão com o Azure DevOps."), recovery: AppText("adapters.checkYourNetworkAndTryAgain", "Verifique a rede e tente de novo.")))
        case .http(let status, let message, let retryAfter):
            let text = message.lowercased()
            if status == 412 || text.contains("tf26071") || text.contains("vs403351") { return .conflict }
            switch status {
            case 403: return denied
            case 404: return .failed(NormalizedError(code: "azure-not-found", message: AppText("adapters.notFoundInAzureDevOpsOr", "Não encontrado no Azure DevOps, ou sem acesso com este PAT.")))
            case 429, 503:
                return .failed(NormalizedError(code: "azure-throttled", message: .joined([AppText("azure.throttled", "O Azure DevOps limitou as requisições."), .retryIn(retryAfter)])))
            default:
                let detail = message.isEmpty ? "HTTP \(status)" : DiagnosticRedactor.redact(message)
                return .failed(NormalizedError(code: "azure-error", message: AppText("adapters.azureDevOpsErrorDetail", "Falha no Azure DevOps: \(detail)", detail)))
            }
        }
    }

    /// A API devolve frações de segundo com até sete casas, que o leitor ISO 8601 padrão recusa.
    static func date(_ value: JSONValue?) -> Date? {
        value?.string.flatMap { try? Date($0.replacing(/\.\d+/, with: ""), strategy: .iso8601) }
    }

    static func shortRef(_ ref: String) -> String {
        ref.hasPrefix("refs/heads/") ? String(ref.dropFirst("refs/heads/".count)) : ref
    }

    static func fullRef(_ ref: String) -> String { ref.hasPrefix("refs/") ? ref : "refs/heads/\(ref)" }
}
