import Foundation
import Domain
import Application

public enum AgentCLI: Sendable {
    case antigravity
    case openCode

    var executable: String {
        switch self {
        case .antigravity: "agy"
        case .openCode: "opencode"
        }
    }

    var descriptor: ConnectorDescriptor {
        switch self {
        case .antigravity: ConnectorDescriptors.antigravity
        case .openCode: ConnectorDescriptors.openCode
        }
    }

    static func failure(_ detail: String?) -> NormalizedError {
        let message = detail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return NormalizedError(code: "agent-cli-failed",
                               message: message.isEmpty ? AppText("adapters.theCliRunFailed", "A execução da CLI falhou.") : .verbatim(DiagnosticRedactor.redact(String(message.prefix(1_000)))))
    }
}

/// Instalação, login, cota e tokens da conta pelos comandos comuns da CLI.
/// Os turnos ficam no `ACPAgentConnector`.
public actor HeadlessAgentConnector: WorkstationConnector, ConnectorConfigurable {
    public nonisolated let descriptor: ConnectorDescriptor
    public nonisolated var providerID: ConnectorID { descriptor.id }

    private nonisolated let provider: AgentCLI
    public nonisolated var runtimeCapabilities: AgentRuntimeCapabilities {
        AgentRuntimeCapabilities(usageLimits: provider == .antigravity, accountTokens: provider == .openCode)
    }
    private let locator: ExecutableLocator
    private let runner: any CommandRunning
    private let openTerminal: @Sendable ([String]) -> Void
    /// Variáveis da conta, vazias no perfil padrão. O `runner` já as acrescenta.
    private let profile: [String: String]
    private var manualPath: String?

    public init(_ provider: AgentCLI, locator: ExecutableLocator = ExecutableLocator(),
                runner: any CommandRunning = ProcessRunner(), openTerminal: @escaping @Sendable ([String]) -> Void) {
        self.init(provider, locator: locator, runner: runner, profile: [:], openTerminal: openTerminal)
    }

    init(_ provider: AgentCLI, locator: ExecutableLocator, runner: any CommandRunning, profile: [String: String],
         openTerminal: @escaping @Sendable ([String]) -> Void) {
        self.profile = profile
        self.provider = provider
        descriptor = provider.descriptor
        self.locator = locator
        self.runner = runner
        self.openTerminal = openTerminal
    }

    public nonisolated var configurationFields: [ConnectorConfigurationField] {
        [ConnectorConfigurationField(key: "executablePath", label: AppText("adapters.pathToTheExecutableExecutable", "Caminho do executável \(provider.executable)", provider.executable),
                                     help: AppText("adapters.optionalEnterThePathIfThe", "Opcional. Indique o caminho se a CLI não for encontrada automaticamente."),
                                     placeholder: .verbatim("/opt/homebrew/bin/\(provider.executable)"), kind: .executablePath)]
    }

    public func apply(configuration: [String: String]) async {
        manualPath = configuration["executablePath"]
    }

    public func checkPrerequisites() async -> ConnectionState {
        await locate() == nil ? .toolMissing(tool: provider.executable) : .checking
    }

    public func currentState() async -> ConnectionState {
        guard let path = await locate() else { return .toolMissing(tool: provider.executable) }
        do {
            if provider == .antigravity {
                let auth = try await runner.run(path, ["login", "--status"], workingDirectory: nil, timeout: 10)
                if auth.exitCode == 1 { return .loginRequired }
                guard auth.exitCode == 0 else { return .error(AgentCLI.failure(auth.stderr)) }
            }
            // O perfil padrão do OpenCode funciona sem login; numa conta adicional, não ter login é ainda não ter conta.
            if provider == .openCode, !profile.isEmpty {
                let list = try await runner.run(path, ["auth", "list", "--format", "json", "--standalone"], workingDirectory: nil, timeout: 20)
                guard list.exitCode == 0, let logins = try? JSONValue.parse(Data(list.stdout.utf8)).array else { return .error(AgentCLI.failure(nil)) }
                if logins.isEmpty { return .loginRequired }
            }
            let result = try await runner.run(path, ["--version"], workingDirectory: nil, timeout: 10)
            guard result.exitCode == 0 else { return .error(AgentCLI.failure(result.stderr)) }
            return .ready(ConnectionDetails(toolPath: path, toolVersion: SemanticVersion(result.stdout)?.description))
        } catch {
            return .error(AgentCLI.failure(nil))
        }
    }

    public func connect() async -> ConnectionState {
        let state = await currentState()
        if state == .loginRequired, let path = await locate() {
            let login = provider == .openCode ? ["auth", "login", "--standalone"] : ["login"]
            openTerminal(AgentProfile.command([path] + login, profile))
        }
        return state
    }

    public func testConnection() async -> ConnectionState { await currentState() }

    public func disconnect() async -> ConnectionState { .disconnected }

    public func capabilities() async -> [Capability: CapabilityStatus] { [.agentRuntime: .available] }

    public func usageLimits() async -> [UsageLimitWindow]? {
        guard provider == .antigravity, let path = await locate(),
              let result = try? await runner.run(path, ["usage", "--output-format", "json"], workingDirectory: nil, timeout: 30),
              result.exitCode == 0 else { return nil }
        return AntigravityCLI.limits(result.stdout)
    }

    public func accountTokens() async -> [AccountTokenTotal]? {
        guard provider == .openCode, let path = await locate() else { return nil }
        var totals: [AccountTokenTotal] = []
        for (label, range) in [(AppText("adapters.last30Days", "Últimos 30 dias"), ["--days", "30"]), (AppText("adapters.total", "Total"), ["--all"])] {
            guard let result = try? await runner.run(path, ["stats", "--json"] + range + (profile.isEmpty ? [] : ["--standalone"]), workingDirectory: nil, timeout: 30),
                  result.exitCode == 0, let tokens = OpenCodeCLI.totalTokens(result.stdout) else { return nil }
            totals.append(AccountTokenTotal(label: label, tokens: tokens))
        }
        return totals
    }

    func locate() async -> String? {
        if provider == .openCode, manualPath?.isEmpty != false,
           let installed = await locator.locate(provider.executable, manualPath: "~/.opencode/bin/opencode") {
            return installed.path
        }
        return await locator.locate(provider.executable, manualPath: manualPath)?.path
    }
}
