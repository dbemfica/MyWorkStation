import Foundation
import Domain
import Application

/// Antigravity e OpenCode pelo servidor ACP da própria CLI (`agy acp`, `opencode acp`).
/// Instalação, login, cota e tokens da conta continuam nos comandos comuns da CLI.
public actor ACPAgentConnector: WorkstationConnector, AgentRuntimePort, AgentAccountsPort, ConnectorConfigurable {
    public typealias TransportFactory = @Sendable (String, [String], String) throws -> any LineTransport

    public nonisolated let descriptor: ConnectorDescriptor
    public nonisolated var providerID: ConnectorID { descriptor.id }
    public nonisolated var supportsResume: Bool { true }
    public nonisolated var runtimeCapabilities: AgentRuntimeCapabilities {
        var capabilities = cli.runtimeCapabilities
        capabilities.activity = true
        capabilities.accountTokensAreLocal = provider == .openCode
        capabilities.plan = true
        capabilities.tokenUsage = true
        capabilities.commands = true
        capabilities.compact = true
        capabilities.imageAttachments = true
        capabilities.goal = true
        capabilities.goalPause = provider == .openCode
        capabilities.fork = true
        capabilities.skillMention = .slash
        capabilities.textGeneration = provider == .openCode
        capabilities.permissionModes = provider.permissionModes
        capabilities.planMode = true
        // O Antigravity divide o login entre as pastas: veja docs/contas-de-agentes.md.
        capabilities.multipleAccounts = provider == .openCode
        return capabilities
    }
    public nonisolated var configurationFields: [ConnectorConfigurationField] { cli.configurationFields }

    private nonisolated let provider: AgentCLI
    private nonisolated let cli: HeadlessAgentConnector
    private nonisolated let runtime: ACPRuntime
    private nonisolated let makeConnector: @Sendable (String) -> ACPAgentConnector
    private var manualPath: String?
    /// Consulta de modelos em andamento ou pronta: pedidos simultâneos não abrem a CLI mais de uma vez.
    private var catalog: Task<[ModelDescriptor], Error>?

    public init(_ provider: AgentCLI, locator: ExecutableLocator = ExecutableLocator(),
                runner: any CommandRunning = ProcessRunner(), transportFactory: TransportFactory? = nil,
                openTerminal: @escaping @Sendable ([String]) -> Void) {
        self.init(provider, locator: locator, runner: runner, launch: { executable, arguments, directory, extra in
            if let transportFactory { return try transportFactory(executable, arguments, directory) }
            let environment = AgentProfile.apply(extra, to: ProcessInfo.processInfo.environment)
            return try ProcessLineTransport(executable: executable, arguments: arguments, workingDirectory: directory, environment: environment)
        }, openTerminal: openTerminal)
    }

    init(_ provider: AgentCLI, locator: ExecutableLocator, runner: any CommandRunning, folder: String? = nil,
         timing: ACPBackgroundTiming = ACPBackgroundTiming(), watchExit: @escaping ProcessExit.Watcher = ProcessExit.watch,
         launch: @escaping ACPRuntime.TransportFactory, openTerminal: @escaping @Sendable ([String]) -> Void) {
        let runnerBase = runner
        self.provider = provider
        descriptor = provider.descriptor
        let profile = AgentProfile.environment(provider.descriptor.id, folder: folder)
        let runner: any CommandRunning = profile.isEmpty ? runner : ProfileRunner(base: runner, profile: profile)
        cli = HeadlessAgentConnector(provider, locator: locator, runner: runner, profile: profile, openTerminal: openTerminal)
        let name = provider == .antigravity ? "Antigravity" : "OpenCode"
        runtime = ACPRuntime(
            ACPProvider(code: provider.descriptor.id.rawValue, name: name, cliName: "\(name) CLI", arguments: ["acp"],
                        modelPrefix: provider.descriptor.id.rawValue + "/", vendor: provider.descriptor.displayName,
                        permissions: provider.permissions, planning: provider.planning, goalEndsWithTurn: provider == .antigravity,
                        hiddenCommands: provider == .antigravity ? ["schedule"] : [], environment: provider.turnEnvironment(runner),
                        textOnly: provider == .openCode ? ACPTextOnly(environment: OpenCodePermissions.textOnly) : nil,
                        answersAfterTurn: provider == .openCode),
            timing: timing, watchExit: watchExit, transportFactory: { try launch($0, $1, $2, $3.merging(profile) { $1 }) })
        makeConnector = { [original = runnerBase] in
            ACPAgentConnector(provider, locator: locator, runner: original, folder: $0, timing: timing, watchExit: watchExit,
                              launch: launch, openTerminal: openTerminal)
        }
    }

    // MARK: Contas

    public nonisolated func makeAccount(folder: String) -> any AgentAccountConnector { makeConnector(folder) }

    public nonisolated var defaultAccountFolder: String? {
        provider == .openCode ? AgentProfile.defaultFolder("XDG_DATA_HOME", ".local/share") : nil
    }

    public nonisolated var accountNotice: AppText? {
        guard provider == .openCode else { return nil }
        return AppText("settings.openCodeAccountNotice", "No OpenCode, a conta é um perfil: ele pode reunir logins de vários provedores, e a CLI não informa de quem são. "
            + "Regras, skills e servidores MCP continuam os mesmos. Os comandos que o agente rodar também recebem as pastas de dados do perfil.")
    }

    public func apply(configuration: [String: String]) async {
        let path = configuration["executablePath"]
        await cli.apply(configuration: configuration)
        guard path != manualPath else { return }
        manualPath = path
        catalog = nil
        await runtime.stopAll()
    }

    public func checkPrerequisites() async -> ConnectionState { await cli.checkPrerequisites() }
    public func currentState() async -> ConnectionState { await cli.currentState() }

    public func connect() async -> ConnectionState {
        catalog = nil
        return await cli.connect()
    }

    public func testConnection() async -> ConnectionState {
        catalog = nil
        return await cli.testConnection()
    }

    public func disconnect() async -> ConnectionState {
        catalog = nil
        await runtime.stopAll()
        return await cli.disconnect()
    }

    public func capabilities() async -> [Capability: CapabilityStatus] { await cli.capabilities() }
    public func usageLimits() async -> [UsageLimitWindow]? { await cli.usageLimits() }
    public func accountTokens() async -> [AccountTokenTotal]? { await cli.accountTokens() }

    public func availableModels() async throws -> [ModelDescriptor] {
        let task = catalog ?? Task { [cli, runtime] in
            guard let path = await cli.locate() else { throw runtime.missingTool }
            return try await runtime.probe(path).models
        }
        catalog = task
        do {
            return try await task.value
        } catch {
            if catalog == task { catalog = nil }
            throw error
        }
    }

    public nonisolated func startTurn(_ request: AgentTurnRequest) -> AsyncThrowingStream<AgentEvent, Error> {
        runtime.startTurn(request) { [cli] in await cli.locate() }
    }

    public func generateText(_ request: TextGenerationRequest) async throws -> String {
        try await runtime.generateText(request, path: await cli.locate())
    }

    public nonisolated func sessionSignals() -> AsyncStream<AgentSessionSignal> { runtime.signals.stream }
    public func stopBackgroundTasks(sessionID: SessionID) async { await runtime.stopBackgroundTasks(sessionID: sessionID) }
    public func closeSession(sessionID: SessionID) async { await runtime.closeSession(sessionID) }
    /// Só há o que reiniciar quando o processo ficou aberto por causa de uma tarefa.
    public func restartSession(sessionID: SessionID, providerSessionRef: String?) async { await runtime.stopBackgroundTasks(sessionID: sessionID) }

    public func cancelTurn(runID: RunID) async { await runtime.cancelTurn(runID: runID) }

    public func respond(to approval: ApprovalRequest, decision: ApprovalDecision) async {
        await runtime.respond(to: approval, decision: decision)
    }

    public func respond(to question: QuestionRequest, response: QuestionResponse) async {
        await runtime.respond(to: question, response: response)
    }
}

extension AgentCLI {
    /// Modos além do Supervisionado.
    var permissionModes: [PermissionMode] {
        switch self {
        case .antigravity: permissions?.modes ?? []
        case .openCode: [.acceptEdits, .fullAccess]
        }
    }

    /// O OpenCode recebe as permissões como regras de configuração do processo.
    func turnEnvironment(_ runner: any CommandRunning) -> (@Sendable (String, String, PermissionMode, Bool) async -> [String: String])? {
        guard self == .openCode else { return nil }
        return { executable, directory, mode, planning in
            guard mode != .fullAccess else { return [:] }
            // Sem a leitura das regras do usuário, valem só as do app, que pedem aprovação.
            let result = try? await runner.run(executable, OpenCodePermissions.sourcesCommand, workingDirectory: directory, timeout: 10)
            let content = OpenCodePermissions.content(mode: mode, planning: planning, sources: result?.exitCode == 0 ? result?.stdout : nil, home: NSHomeDirectory())
            return content.map { [OpenCodePermissions.variable: $0] } ?? [:]
        }
    }

    var planning: ACPPlanning {
        switch self {
        // Aqui o modo de permissão usa a mesma opção e já tira a sessão do planejamento.
        case .antigravity: ACPPlanning(document: "implementation_plan.md")
        case .openCode: ACPPlanning(normal: "build")
        }
    }

    /// Modos que a CLI oferece como opção da sessão; o OpenCode não oferece.
    var permissions: ACPPermissions? {
        switch self {
        case .antigravity:
            ACPPermissions(category: "mode",
                           values: [.supervised: "default", .acceptEdits: "accept-edits", .auto: "auto", .fullAccess: "default"],
                           arguments: [.fullAccess: ["--dangerously-skip-permissions"]])
        case .openCode: nil
        }
    }
}
