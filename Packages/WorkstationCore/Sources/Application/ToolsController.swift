import Foundation
import Observation
import Domain

/// Skills e servidores MCP por agente, para os menus do compositor e Configurações → Ferramentas.
/// Instalar e remover só acontecem por ação do usuário, depois da confirmação na interface.
@MainActor
@Observable
public final class ToolsController {
    public private(set) var skills: [ConnectorID: [SkillInfo]] = [:]
    public private(set) var servers: [ConnectorID: [MCPServerInfo]] = [:]
    public var hiddenSkills: Set<String> = []
    public private(set) var lastError: NormalizedError?
    @ObservationIgnored public var onChange: (() -> Void)?

    private let tools: any LocalToolsPort
    @ObservationIgnored private var workingDirectory: String?

    public init(tools: any LocalToolsPort) {
        self.tools = tools
    }

    public func support(_ provider: ConnectorID) -> LocalToolsSupport? { tools.support(provider: provider) }

    /// Mais de um agente lê este mesmo arquivo.
    public func isShared(_ skill: SkillInfo) -> Bool {
        !skill.path.isEmpty && skills.values.filter { $0.contains { $0.path == skill.path } }.count > 1
    }

    public func refresh(providers: [ConnectorID], workingDirectory: String?) async {
        self.workingDirectory = workingDirectory
        for provider in providers {
            skills[provider] = await tools.skills(provider: provider, workingDirectory: workingDirectory)
            servers[provider] = await tools.mcpServers(provider: provider, workingDirectory: workingDirectory)
        }
    }

    public func toggleHidden(_ name: String) {
        if hiddenSkills.contains(name) { hiddenSkills.remove(name) } else { hiddenSkills.insert(name) }
        onChange?()
    }

    /// Itens dos menus `$` e `:`: skills em disco e os que o agente anunciou, sem os ocultos.
    public func suggestions(provider: ConnectorID, query: String, providerSkills: [String]) -> [SkillInfo] {
        CommandCatalog.skills(query: query, skills: skills[provider] ?? [], hidden: hiddenSkills, providerSkills: providerSkills)
    }

    /// Texto que `:nome` insere no rascunho: o corpo do `SKILL.md` sem o cabeçalho YAML.
    public func insertText(for skill: SkillInfo) async -> String {
        if let body = await tools.content(of: skill), !body.isEmpty { return body }
        return "Use o skill \(skill.name)."
    }

    @discardableResult
    public func install(provider: ConnectorID, name: String, description: String, body: String) async -> Bool {
        do {
            let skill = try await tools.install(provider: provider, name: name, description: description, body: body)
            skills[provider, default: []].append(skill)
            skills[provider]?.sort { $0.name < $1.name }
            lastError = nil
            return true
        } catch {
            lastError = error as? NormalizedError ?? NormalizedError(code: "skill-write", message: String(describing: error))
            return false
        }
    }

    public func remove(_ skill: SkillInfo, provider: ConnectorID) async {
        do {
            try await tools.remove(skill)
            for id in skills.keys { skills[id]?.removeAll { $0.path == skill.path } }
            lastError = nil
        } catch {
            lastError = error as? NormalizedError ?? NormalizedError(code: "skill-remove", message: String(describing: error))
        }
    }

    public func clearError() { lastError = nil }
}
