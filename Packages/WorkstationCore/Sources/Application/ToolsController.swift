import Foundation
import Observation
import Domain

/// Skills e servidores MCP por agente, para os menus do compositor e Configurações → Ferramentas.
/// Instalar e remover só acontecem por ação do usuário, depois da confirmação na interface.
@MainActor
@Observable
public final class ToolsController {
    private var accountSkills: [AgentAccountRef: [SkillInfo]] = [:]
    private var accountServers: [AgentAccountRef: [MCPServerInfo]] = [:]
    /// Pastas das contas adicionais, da última leitura.
    @ObservationIgnored private var folders: [AgentAccountRef: String] = [:]
    /// Número da leitura mais nova: uma anterior, ainda em andamento, não traz de volta uma conta removida.
    @ObservationIgnored private var readings = 0
    public var hiddenSkills: Set<String> = []
    public private(set) var lastError: NormalizedError?
    @ObservationIgnored public var onChange: (() -> Void)?

    private let tools: any LocalToolsPort
    @ObservationIgnored private var workingDirectory: String?

    public init(tools: any LocalToolsPort) {
        self.tools = tools
    }

    /// Skills e servidores do perfil padrão de cada agente.
    public var skills: [ConnectorID: [SkillInfo]] { Self.main(accountSkills) }
    public var servers: [ConnectorID: [MCPServerInfo]] { Self.main(accountServers) }
    public func skills(of account: AgentAccountRef) -> [SkillInfo] { accountSkills[account] ?? [] }
    public func servers(of account: AgentAccountRef) -> [MCPServerInfo] { accountServers[account] ?? [] }

    private static func main<T>(_ values: [AgentAccountRef: T]) -> [ConnectorID: T] {
        Dictionary(values.filter { $0.key.isMain }.map { ($0.key.providerID, $0.value) }, uniquingKeysWith: { first, _ in first })
    }

    public func support(_ provider: ConnectorID) -> LocalToolsSupport? { tools.support(provider: provider) }
    public func support(_ account: AgentAccountRef) -> LocalToolsSupport? { port(account).support(provider: account.providerID) }

    private func port(_ account: AgentAccountRef) -> any LocalToolsPort {
        folders[account].map { tools.scoped(to: $0, provider: account.providerID) } ?? tools
    }

    /// Mais de um agente lê este mesmo arquivo.
    public func isShared(_ skill: SkillInfo) -> Bool {
        !skill.path.isEmpty && accountSkills.values.filter { $0.contains { $0.path == skill.path } }.count > 1
    }

    public func refresh(providers: [ConnectorID], workingDirectory: String?) async {
        await refresh(accounts: providers.map { (AgentAccountRef($0, .main), nil) }, workingDirectory: workingDirectory)
    }

    /// Lê as contas da lista e esquece as demais. `folder` é a pasta da conta; `nil` no perfil padrão.
    public func refresh(accounts: [(ref: AgentAccountRef, folder: String?)], workingDirectory: String?) async {
        self.workingDirectory = workingDirectory
        readings += 1
        let reading = readings
        let known = Set(accounts.map(\.ref))
        folders = folders.filter { known.contains($0.key) }
        accountSkills = accountSkills.filter { known.contains($0.key) }
        accountServers = accountServers.filter { known.contains($0.key) }
        for (ref, folder) in accounts {
            folders[ref] = folder
            let port = port(ref)
            let skills = await port.skills(provider: ref.providerID, workingDirectory: workingDirectory)
            let servers = await port.mcpServers(provider: ref.providerID, workingDirectory: workingDirectory)
            guard reading == readings else { return }
            accountSkills[ref] = skills
            accountServers[ref] = servers
        }
    }

    public func toggleHidden(_ name: String) {
        if hiddenSkills.contains(name) { hiddenSkills.remove(name) } else { hiddenSkills.insert(name) }
        onChange?()
    }

    /// Itens dos menus `$` e `:`: skills em disco e os que o agente anunciou, sem os ocultos.
    public func suggestions(provider: ConnectorID, query: String, providerSkills: [String]) -> [SkillInfo] {
        suggestions(account: AgentAccountRef(provider, .main), query: query, providerSkills: providerSkills)
    }

    public func suggestions(account: AgentAccountRef, query: String, providerSkills: [String]) -> [SkillInfo] {
        CommandCatalog.skills(query: query, skills: skills(of: account), hidden: hiddenSkills, providerSkills: providerSkills)
    }

    /// Texto que `:nome` insere no rascunho: o corpo do `SKILL.md` sem o cabeçalho YAML.
    public func insertText(for skill: SkillInfo) async -> String {
        if let body = await tools.content(of: skill), !body.isEmpty { return body }
        return "Use o skill \(skill.name)."
    }

    @discardableResult
    public func install(provider: ConnectorID, name: String, description: String, body: String) async -> Bool {
        await install(account: AgentAccountRef(provider, .main), name: name, description: description, body: body)
    }

    @discardableResult
    public func install(account: AgentAccountRef, name: String, description: String, body: String) async -> Bool {
        do {
            let skill = try await port(account).install(provider: account.providerID, name: name, description: description, body: body)
            accountSkills[account, default: []].append(skill)
            accountSkills[account]?.sort { $0.name < $1.name }
            lastError = nil
            return true
        } catch {
            lastError = error as? NormalizedError ?? NormalizedError(code: "skill-write", message: .diagnostic(String(describing: error)))
            return false
        }
    }

    public func remove(_ skill: SkillInfo, provider: ConnectorID) async {
        await remove(skill, account: AgentAccountRef(provider, .main))
    }

    public func remove(_ skill: SkillInfo, account: AgentAccountRef) async {
        do {
            try await port(account).remove(skill)
            for id in accountSkills.keys { accountSkills[id]?.removeAll { $0.path == skill.path } }
            lastError = nil
        } catch {
            lastError = error as? NormalizedError ?? NormalizedError(code: "skill-remove", message: .diagnostic(String(describing: error)))
        }
    }

    public func clearError() { lastError = nil }
}
