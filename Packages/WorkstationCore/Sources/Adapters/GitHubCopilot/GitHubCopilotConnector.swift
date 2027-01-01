import Foundation
import Domain
import Application

/// Executa o Copilot CLI instalado via ACP sobre stdin/stdout.
public actor GitHubCopilotConnector: WorkstationConnector, AgentRuntimePort, AgentAccountsPort, ConnectorConfigurable {
    public typealias TransportFactory = @Sendable (String, [String], String) throws -> any LineTransport
    public typealias QuotaReader = @Sendable (String) async throws -> JSONValue
    public nonisolated var runtimeCapabilities: AgentRuntimeCapabilities {
        AgentRuntimeCapabilities(activity: true, tokenUsage: true, plan: true, commands: true, compact: true, imageAttachments: true, usageLimits: true,
                                 permissionModes: Self.permissions.modes, skillMention: .slash, textGeneration: true, planMode: true, multipleAccounts: true)
    }

    public nonisolated let descriptor = ConnectorDescriptors.gitHubCopilot
    public nonisolated var providerID: ConnectorID { descriptor.id }
    public nonisolated var supportsResume: Bool { true }

    private let locator: ExecutableLocator
    private let runtime: ACPRuntime
    private let launch: ACPRuntime.TransportFactory
    /// Leitura da cota ou do login pelo servidor da CLI, com o ambiente da conta.
    typealias AccountCall = @Sendable (_ executable: String, _ environment: [String: String]) async throws -> JSONValue
    private let readQuota: AccountCall
    private let readAccount: AccountCall?
    /// Variáveis da conta, vazias no perfil padrão.
    private let profile: [String: String]
    private let openTerminal: @Sendable ([String]) -> Void
    private var manualPath: String?
    private var cachedModels: [ModelDescriptor]?
    private var toolVersion: String?

    private static let permissions = ACPPermissions(
        category: "permissions", values: [.supervised: "off", .auto: "auto", .fullAccess: "on"])
    private static let provider = ACPProvider(
        code: "copilot", name: "Copilot", cliName: "GitHub Copilot CLI", arguments: ["--acp", "--stdio", "--no-auto-update"],
        clientCapabilities: ["_meta": ["github.com/copilot": ["interactive": true]]], modelPrefix: "github-copilot/",
        vendor: "GitHub Copilot", defaultModelName: "Padrão do Copilot", permissions: permissions,
        planning: ACPPlanning(value: "https://agentclientprotocol.com/protocol/session-modes#plan",
                              normal: "https://agentclientprotocol.com/protocol/session-modes#agent", document: "plan.md"),
        hiddenCommands: ["allow-all", "permissions", "reset-allowed-tools", "sandbox", "model", "cwd", "every", "after", "remote"],
        // O valor vazio deixa o modelo sem nenhuma ferramenta.
        textOnly: ACPTextOnly(arguments: ["--available-tools=", "--no-custom-instructions", "--disable-builtin-mcps"]))

    public init(locator: ExecutableLocator = ExecutableLocator(),
                transportFactory: TransportFactory? = nil,
                quotaReader: QuotaReader? = nil,
                openTerminal: @escaping @Sendable ([String]) -> Void) {
        let launch: ACPRuntime.TransportFactory = { executable, arguments, directory, profile in
            if let transportFactory { return try transportFactory(executable, arguments, directory) }
            return try ProcessLineTransport(executable: executable, arguments: arguments, workingDirectory: directory,
                                            environment: AgentProfile.apply(profile, to: Self.environment()))
        }
        let quota: AccountCall = { executable, environment in
            if let quotaReader { return try await quotaReader(executable) }
            return try await CopilotQuota.read(executable: executable, environment: environment)
        }
        // Com processos simulados, a leitura do login não pode abrir a CLI de verdade.
        var account: AccountCall?
        if transportFactory == nil { account = { try await CopilotQuota.account(executable: $0, environment: $1) } }
        self.init(locator: locator, launch: launch, quotaReader: quota, accountReader: account, openTerminal: openTerminal)
    }

    init(locator: ExecutableLocator, folder: String? = nil, launch: @escaping ACPRuntime.TransportFactory,
         quotaReader: @escaping AccountCall, accountReader: AccountCall?, openTerminal: @escaping @Sendable ([String]) -> Void) {
        let profile = AgentProfile.environment(ConnectorDescriptors.gitHubCopilot.id, folder: folder)
        self.profile = profile
        self.locator = locator
        self.launch = launch
        runtime = ACPRuntime(Self.provider) { try launch($0, $1, $2, $3.merging(profile) { $1 }) }
        self.openTerminal = openTerminal
        readQuota = quotaReader
        readAccount = accountReader
    }

    // MARK: Contas

    public nonisolated func makeAccount(folder: String) -> any AgentAccountConnector {
        GitHubCopilotConnector(locator: locator, folder: folder, launch: launch, quotaReader: readQuota,
                               accountReader: readAccount, openTerminal: openTerminal)
    }

    public nonisolated var defaultAccountFolder: String? { AgentProfile.defaultFolder("COPILOT_HOME", ".copilot") }

    private struct LoginRequired: Error {}

    /// Login da CLI nesta pasta. Numa pasta sem login, o Copilot entra com a conta do `gh`: para uma conta adicional,
    /// isso é o mesmo que não ter login, senão o turno sairia por outra pessoa.
    private func login(_ path: String) async throws -> String? {
        let status = try? await readAccount?(path, AgentProfile.apply(profile, to: Self.environment()))
        if !profile.isEmpty, status?["authType"]?.string != "user" { throw LoginRequired() }
        return status?["isAuthenticated"]?.bool == false ? nil : status?["login"]?.string
    }

    /// Executável, depois de confirmar o login da conta. O perfil padrão segue direto.
    private func accountPath() async throws -> String? {
        guard let path = await locate() else { return nil }
        guard !profile.isEmpty else { return path }
        do { _ = try await login(path) } catch {
            throw NormalizedError(code: "copilot-login", message: AppText("adapters.thisGitHubCopilotAccountsSignIn", "O login desta conta do GitHub Copilot não foi confirmado. Nada foi enviado."),
                                  recovery: AppText("adapters.reconnectTheAccountInSettings", "Reconecte a conta em Configurações."))
        }
        return path
    }

    public nonisolated var configurationFields: [ConnectorConfigurationField] {
        [ConnectorConfigurationField(key: "executablePath", label: AppText("adapters.pathToTheCopilotExecutable", "Caminho do executável copilot"),
                                     help: AppText("adapters.optionalEnterThePathIfGitHub", "Opcional. Indique o caminho se o GitHub Copilot CLI não for encontrado automaticamente."),
                                     placeholder: .verbatim("/opt/homebrew/bin/copilot"), kind: .executablePath)]
    }

    public func apply(configuration: [String: String]) async {
        let path = configuration["executablePath"]
        guard manualPath != path else { return }
        manualPath = path
        _ = await disconnect()
    }

    public func checkPrerequisites() async -> ConnectionState {
        guard await locate() != nil else { return .toolMissing(tool: "copilot") }
        return .checking
    }

    public func currentState() async -> ConnectionState {
        guard let path = await locate() else { return .toolMissing(tool: "copilot") }
        do {
            let login = try await login(path)
            let version = try await probe(path)
            toolVersion = version
            return .ready(ConnectionDetails(account: login, identity: login, toolPath: path, toolVersion: version))
        } catch is LoginRequired {
            return .loginRequired
        } catch let error as JSONRPCError where ACPRuntime.requiresLogin(error) {
            return .loginRequired
        } catch {
            return .error(runtime.normalize(error))
        }
    }

    /// Sem abrir a sessão que lista os modelos, porque é lido antes de cada turno.
    public func loginState() async -> ConnectionState {
        guard let path = await locate() else { return .toolMissing(tool: "copilot") }
        do {
            // Uma leitura que falhou sai sem identidade, e quem confere não a toma por confirmação.
            let login = try await login(path)
            return .ready(ConnectionDetails(account: login, identity: login, toolPath: path, toolVersion: toolVersion))
        } catch {
            return .loginRequired
        }
    }

    public func testConnection() async -> ConnectionState {
        cachedModels = nil
        return await currentState()
    }

    public func connect() async -> ConnectionState {
        let state = await currentState()
        if state == .loginRequired, let path = await locate() {
            openTerminal(["/usr/bin/env", "-u", "COPILOT_GITHUB_TOKEN", "-u", "GH_TOKEN", "-u", "GITHUB_TOKEN"]
                         + profile.map { "\($0.key)=\($0.value)" } + [path, "login"])
        }
        return state
    }

    public func disconnect() async -> ConnectionState {
        cachedModels = nil
        await runtime.stopAll()
        return .disconnected
    }

    public func capabilities() async -> [Capability: CapabilityStatus] { [.agentRuntime: .available] }

    public func availableModels() async throws -> [ModelDescriptor] {
        if let cachedModels { return cachedModels }
        guard let path = try await accountPath() else { throw runtime.missingTool }
        _ = try await probe(path)
        return cachedModels ?? []
    }

    public nonisolated func startTurn(_ request: AgentTurnRequest) -> AsyncThrowingStream<AgentEvent, Error> {
        runtime.startTurn(request) { [weak self] in try await self?.accountPath() }
    }

    public func generateText(_ request: TextGenerationRequest) async throws -> String {
        try await runtime.generateText(request, path: await accountPath())
    }

    public func cancelTurn(runID: RunID) async { await runtime.cancelTurn(runID: runID) }
    public func closeSession(sessionID: SessionID) async { await runtime.closeSession(sessionID) }

    public func respond(to approval: ApprovalRequest, decision: ApprovalDecision) async {
        await runtime.respond(to: approval, decision: decision)
    }

    public func respond(to question: QuestionRequest, response: QuestionResponse) async {
        await runtime.respond(to: question, response: response)
    }

    public func usageLimits() async -> [UsageLimitWindow]? {
        guard let path = try? await accountPath(),
              let response = try? await readQuota(path, AgentProfile.apply(profile, to: Self.environment())) else { return nil }
        return CopilotQuota.limits(response)
    }

    private func locate() async -> String? {
        await locator.locate("copilot", manualPath: manualPath)?.path
    }

    private func probe(_ path: String) async throws -> String? {
        let (version, models) = try await runtime.probe(path)
        cachedModels = models
        return version
    }

    static func environment(_ base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var env = EnvironmentSanitizer.sanitize(base).filter { !$0.key.hasPrefix("COPILOT_PROVIDER") }
        for key in ["COPILOT_GITHUB_TOKEN", "GH_COPILOT_TOKEN", "COPILOT_MODEL", "COPILOT_ALLOW_ALL", "COPILOT_PLAN_THEN_AUTOPILOT"] {
            env[key] = nil
        }
        // Um registro vazio mantém o login nativo e evita carregar provedores BYOK.
        env["COPILOT_PROVIDERS_CONFIG"] = "/dev/null"
        return env
    }
}
