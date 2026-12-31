import Domain
import Application

/// Descritores dos conectores oficiais. IDs estáveis, independentes de nome e conta.
public enum ConnectorDescriptors {
    public static let codex = ConnectorDescriptor(
        id: ConnectorID("codex"), displayName: "Codex (OpenAI)", kind: .agent,
        summary: AppText("adapters.localAgentThroughTheOfficialCodex", "Agente local via CLI oficial `codex app-server`, com login ChatGPT."),
        navigation: .none, declaredCapabilities: [.agentRuntime])

    public static let claudeCode = ConnectorDescriptor(
        id: ConnectorID("claude-code"), displayName: "Claude Code (Anthropic)", kind: .agent,
        summary: AppText("adapters.localAgentThroughTheOfficialClaude", "Agente local via CLI oficial `claude` (stream-json), com o login claude.ai da própria CLI."),
        navigation: .none, declaredCapabilities: [.agentRuntime])

    public static let gitHubCopilot = ConnectorDescriptor(
        id: ConnectorID("github-copilot"), displayName: "GitHub Copilot", kind: .agent,
        summary: AppText("adapters.localAgentThroughGitHubCopilotCli", "Agente local via GitHub Copilot CLI, com o login da própria CLI."),
        navigation: .none, declaredCapabilities: [.agentRuntime])

    public static let antigravity = ConnectorDescriptor(
        id: ConnectorID("antigravity"), displayName: "Google Antigravity", kind: .agent,
        summary: AppText("adapters.localAgentThroughTheOfficialAgy", "Agente local via CLI oficial `agy`, com o login do Google na própria CLI."),
        navigation: .none, declaredCapabilities: [.agentRuntime])

    public static let openCode = ConnectorDescriptor(
        id: ConnectorID("opencode"), displayName: "OpenCode", kind: .agent,
        summary: AppText("adapters.localAgentThroughTheOfficialOpencode", "Agente local via CLI oficial `opencode`, com o provedor configurado na própria CLI."),
        navigation: .none, declaredCapabilities: [.agentRuntime])

    public static let azureDevOps = ConnectorDescriptor(
        id: ConnectorID("azure-devops"), displayName: "Azure DevOps",
        summary: AppText("adapters.boardsReposAndPipelinesThroughThe", "Boards, Repos e Pipelines via API REST, com um PAT guardado no Keychain deste Mac."),
        navigation: .contributions([
            RailContribution(id: "azure-devops.main", title: .verbatim("Azure DevOps"), symbol: "rectangle.split.3x1", brandMark: "AzureDevOpsMark"),
        ]),
        declaredCapabilities: [.workItems, .repositories, .pullRequests, .automations, .notifications])

    public static let gitHub = ConnectorDescriptor(
        id: ConnectorID("github"), displayName: "GitHub",
        summary: AppText("adapters.repositoriesIssuesPullRequestsAndActions", "Repositórios, Issues, pull requests e Actions via GitHub CLI."),
        navigation: .contributions([
            RailContribution(id: "github.main", title: .verbatim("GitHub"), symbol: "chevron.left.forwardslash.chevron.right",
                             requiredCapability: .repositories, brandMark: "GitHubMark"),
        ]),
        declaredCapabilities: [.repositories, .pullRequests, .workItems, .automations, .notifications])

    public static let teams = ConnectorDescriptor(
        id: ConnectorID("teams"), displayName: "Microsoft Teams",
        summary: AppText("adapters.mentionsChatsAndChannelsThroughMicrosoft", "Menções, chats e canais via Microsoft Graph com login Microsoft delegado."),
        navigation: .contributions([
            RailContribution(id: "teams.main", title: .verbatim("Teams"), symbol: "person.2", requiredCapability: .messaging),
        ]),
        declaredCapabilities: [.messaging, .notifications])
}

/// Conector cujo adaptador real ainda não foi entregue. Mantém nome, descritor e
/// explicação visíveis em Configurações sem oferecer ações.
public final class PlannedConnector: WorkstationConnector {
    public let descriptor: ConnectorDescriptor
    let reason: AppText
    public init(descriptor: ConnectorDescriptor, reason: AppText) {
        self.descriptor = descriptor
        self.reason = reason
    }
    public func checkPrerequisites() async -> ConnectionState { .unavailable(reason: reason) }
    public func currentState() async -> ConnectionState { .unavailable(reason: reason) }
    public func connect() async -> ConnectionState { .unavailable(reason: reason) }
    public func testConnection() async -> ConnectionState { .unavailable(reason: reason) }
    public func disconnect() async -> ConnectionState { .disconnected }
    public func capabilities() async -> [Capability: CapabilityStatus] {
        Dictionary(uniqueKeysWithValues: descriptor.declaredCapabilities.map { ($0, .absent(reason: reason)) })
    }
}
