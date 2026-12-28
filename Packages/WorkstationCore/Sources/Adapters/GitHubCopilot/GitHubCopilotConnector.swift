import Foundation
import Domain
import Application

/// Executa o Copilot CLI instalado via ACP sobre stdin/stdout.
public actor GitHubCopilotConnector: WorkstationConnector, AgentRuntimePort, ConnectorConfigurable {
    public typealias TransportFactory = @Sendable (String, [String], String) throws -> any LineTransport
    public typealias QuotaReader = @Sendable (String) async throws -> JSONValue
    public nonisolated var runtimeCapabilities: AgentRuntimeCapabilities {
        AgentRuntimeCapabilities(activity: true, tokenUsage: true, plan: true, commands: true, compact: true, imageAttachments: true, usageLimits: true,
                                 permissionModes: Self.permissions.modes, skillMention: .slash, textGeneration: true, planMode: true)
    }

    public nonisolated let descriptor = ConnectorDescriptors.gitHubCopilot
    public nonisolated var providerID: ConnectorID { descriptor.id }
    public nonisolated var supportsResume: Bool { true }

    private let locator: ExecutableLocator
    private let runtime: ACPRuntime
    private let openTerminal: @Sendable ([String]) -> Void
    private let quotaReader: QuotaReader
    private var manualPath: String?
    private var cachedModels: [ModelDescriptor]?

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
        self.locator = locator
        runtime = ACPRuntime(Self.provider) { executable, arguments, directory, _ in
            try transportFactory?(executable, arguments, directory)
                ?? ProcessLineTransport(executable: executable, arguments: arguments, workingDirectory: directory, environment: Self.environment())
        }
        self.openTerminal = openTerminal
        self.quotaReader = quotaReader ?? { try await CopilotQuota.read(executable: $0, environment: Self.environment()) }
    }

    public nonisolated var configurationFields: [ConnectorConfigurationField] {
        [ConnectorConfigurationField(key: "executablePath", label: "Caminho do executável copilot",
                                     help: "Opcional. Indique o caminho se o GitHub Copilot CLI não for encontrado automaticamente.",
                                     placeholder: "/opt/homebrew/bin/copilot", kind: .executablePath)]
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
            let version = try await probe(path)
            return .ready(ConnectionDetails(toolPath: path, toolVersion: version))
        } catch let error as JSONRPCError where ACPRuntime.requiresLogin(error) {
            return .loginRequired
        } catch {
            return .error(runtime.normalize(error))
        }
    }

    public func testConnection() async -> ConnectionState {
        cachedModels = nil
        return await currentState()
    }

    public func connect() async -> ConnectionState {
        let state = await currentState()
        if state == .loginRequired, let path = await locate() {
            openTerminal(["/usr/bin/env", "-u", "COPILOT_GITHUB_TOKEN", "-u", "GH_TOKEN", "-u", "GITHUB_TOKEN", path, "login"])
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
        guard let path = await locate() else { throw runtime.missingTool }
        _ = try await probe(path)
        return cachedModels ?? []
    }

    public nonisolated func startTurn(_ request: AgentTurnRequest) -> AsyncThrowingStream<AgentEvent, Error> {
        runtime.startTurn(request) { [weak self] in await self?.locate() }
    }

    public func generateText(_ request: TextGenerationRequest) async throws -> String {
        try await runtime.generateText(request, path: await locate())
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
        guard let path = await locate(), let response = try? await quotaReader(path) else { return nil }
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
