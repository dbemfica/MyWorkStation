import AppKit
import Domain
import Application
import Adapters
import TestSupport

/// Ponto de composição: registra conectores reais e simulados. Incluir um conector
/// exige apenas adicioná-lo aqui; Configurações e o trilho usam o contrato.
@MainActor
final class AppComposition {
    let uiTesting: Bool
    let git: GitController
    let registry: ConnectorRegistry
    /// `gh` em memória dos testes; `nil` no app real.
    let simulatedGitHub: SimulatedGitHubCLI?
    /// Nos testes é um `FakeAppUpdater`: o Sparkle nunca é iniciado.
    let updater: any AppUpdatePort
    /// Versão e build instalados, como "0.1.1 (2)".
    let appVersion: String

    init(preferences: Preferences, uiTesting: Bool = false, git simulatedGit: (any LocalGitPort)? = nil, simulatedAzure: Bool = false,
         agents: [any WorkstationConnector] = [],
         loginNotice: @escaping @MainActor () -> String = { AppText.terminalLoginFinished.source }) {
        self.uiTesting = uiTesting
        let simulatedGitHub = uiTesting ? SimulatedGitHubCLI() : nil
        self.simulatedGitHub = simulatedGitHub
        git = GitController(git: simulatedGit ?? (uiTesting ? LocalGit(runner: GitUITestRunner()) : LocalGit()))
        let info = Bundle.main.infoDictionary ?? [:]
        updater = uiTesting ? FakeAppUpdater() : SparkleUpdater()
        appVersion = uiTesting ? "1.0.0 (1)"
            : "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))"
        let teams: TeamsConnector = uiTesting
            // Teste de interface: Graph e login simulados, com um ID de registro fictício.
            ? TeamsConnector(http: SimulatedGraphHTTP(), tokens: SimulatedTokenProvider(),
                             defaults: ["clientID": "00000000-0000-0000-0000-0000000051a0", "tenant": "organizations"])
            : TeamsConnector(tokens: MSALTokenProvider(),
                             defaults: ["clientID": info["MSALClientID"] as? String ?? "", "tenant": info["MSALTenant"] as? String ?? "organizations"])
        // Testes usam só conectores simulados: nenhuma CLI real é procurada nem executada.
        var connectors: [any WorkstationConnector] = uiTesting ? [teams] : [
            CodexConnector(openURL: { url in Task { @MainActor in NSWorkspace.shared.open(url) } }),
            // Mesma integração do T3 Code: a CLI `claude` instalada, em modo stream-json, com o login que ela já tem.
            ClaudeCodeConnector(openTerminal: { command in Task { @MainActor in TerminalLauncher.open(command, finished: loginNotice()) } }),
            GitHubCopilotConnector(openTerminal: { command in Task { @MainActor in TerminalLauncher.open(command, finished: loginNotice()) } }),
            ACPAgentConnector(.antigravity, openTerminal: { command in Task { @MainActor in TerminalLauncher.open(command, finished: loginNotice()) } }),
            ACPAgentConnector(.openCode, openTerminal: { command in Task { @MainActor in TerminalLauncher.open(command, finished: loginNotice()) } }),
            AzureDevOpsConnector(secrets: KeychainSecretStore(service: "local.myworkstation.app.azure-devops")),
            GitHubConnector(openTerminal: { command in Task { @MainActor in TerminalLauncher.open(command, finished: loginNotice()) } }),
            teams,
        ]
        if uiTesting && simulatedAzure {
            connectors.append(AzureDevOpsConnector(http: SimulatedAzureHTTP(), secrets: InMemorySecretStore()))
        }
        if let simulatedGitHub {
            connectors.append(GitHubConnector(
                locator: ExecutableLocator(isExecutable: { $0 == SimulatedGitHubCLI.path }, loginShellPath: { nil }, processPath: "/simulado/bin"),
                runnerFactory: { _ in simulatedGitHub }, openTerminal: { _ in }))
        }
        connectors += agents
        connectors += [SimulatedAgentConnector(), SimulatedServiceConnector()]
        do {
            registry = try ConnectorRegistry(connectors)
        } catch {
            fatalError("Registro de conectores inválido: \(error)")
        }
    }

    func runtime(for id: ConnectorID) -> (any AgentRuntimePort)? {
        registry.connector(id)?.port((any AgentRuntimePort).self)
    }

    func port<P>(_ id: ConnectorID, _ type: P.Type) -> P? {
        registry.connector(id)?.port(type)
    }

    func configurable(_ id: ConnectorID) -> (any ConnectorConfigurable)? {
        registry.connector(id)?.port((any ConnectorConfigurable).self)
    }

    func applyConfiguration(_ preferences: Preferences, only: ConnectorID? = nil) async {
        for connector in registry.connectors where only == nil || connector.descriptor.id == only {
            guard let configurable = connector.port((any ConnectorConfigurable).self) else { continue }
            await configurable.apply(configuration: preferences.connectorSettings[connector.descriptor.id.rawValue] ?? [:])
        }
    }
}

extension SimulatedServiceConnector: SimulatedServiceConnectorControls {}

private struct GitUITestRunner: CommandRunning {
    func run(_ executable: String, _ arguments: [String], workingDirectory: String?,
             timeout: Double) async throws -> CommandResult {
        CommandResult(exitCode: 128, stdout: "", stderr: "not a git repository")
    }
}
