import Foundation
import Testing
import Domain
@testable import Application

/// Fonte de ferramentas em memória: nada toca o disco nem as CLIs.
final class FakeLocalTools: LocalToolsPort, @unchecked Sendable {
    private let lock = NSLock()
    private var _skills: [ConnectorID: [SkillInfo]] = [:]
    private var _servers: [ConnectorID: [MCPServerInfo]] = [:]
    private var _removed: [SkillInfo] = []
    var bodies: [String: String] = [:]
    var installError: NormalizedError?

    init(skills: [ConnectorID: [SkillInfo]] = [:], servers: [ConnectorID: [MCPServerInfo]] = [:]) {
        _skills = skills
        _servers = servers
    }

    var removed: [SkillInfo] { lock.withLock { _removed } }

    func skills(provider: ConnectorID, workingDirectory: String?) async -> [SkillInfo] { lock.withLock { _skills[provider] ?? [] } }
    func content(of skill: SkillInfo) async -> String? { bodies[skill.name] }
    func install(provider: ConnectorID, name: String, description: String, body: String) async throws -> SkillInfo {
        if let installError { throw installError }
        let skill = SkillInfo(name: name, description: description, path: "/fake/\(name)/SKILL.md", source: "Fake · usuário")
        lock.withLock { _skills[provider, default: []].append(skill) }
        return skill
    }
    func remove(_ skill: SkillInfo) async throws {
        lock.withLock {
            _removed.append(skill)
            for key in _skills.keys { _skills[key]?.removeAll { $0 == skill } }
        }
    }
    func mcpServers(provider: ConnectorID, workingDirectory: String?) async -> [MCPServerInfo] { lock.withLock { _servers[provider] ?? [] } }
}

@MainActor
@Suite("Fase 3: ferramentas (skills e MCP)")
struct ToolsControllerTests {
    let claude = ConnectorID("claude-code")
    let revisar = SkillInfo(name: "revisar", description: "Revisa", path: "/fake/revisar/SKILL.md", source: "Claude · usuário")

    @Test func refreshLoadsSkillsAndServersPerAgent() async {
        let tools = FakeLocalTools(skills: [claude: [revisar]],
                                   servers: [claude: [MCPServerInfo(name: "docs", transport: "http · x", scope: "usuário", secretKeys: [])]])
        let c = ToolsController(tools: tools)
        await c.refresh(providers: [claude], workingDirectory: nil)
        #expect(c.skills[claude] == [revisar])
        #expect(c.servers[claude]?.map(\.name) == ["docs"])
    }

    @Test func hiddenSkillsAreToggledAndLeaveTheMenu() async {
        let c = ToolsController(tools: FakeLocalTools(skills: [claude: [revisar]]))
        await c.refresh(providers: [claude], workingDirectory: nil)
        c.toggleHidden("revisar")
        #expect(c.hiddenSkills == ["revisar"])
        #expect(c.suggestions(provider: claude, query: "", providerSkills: []).isEmpty)
        c.toggleHidden("revisar")
        #expect(c.suggestions(provider: claude, query: "", providerSkills: []).map(\.name) == ["revisar"])
    }

    @Test func installAddsTheSkillAndReportsFailures() async {
        let tools = FakeLocalTools()
        let c = ToolsController(tools: tools)
        #expect(await c.install(provider: claude, name: "novo", description: "d", body: "b"))
        #expect(c.skills[claude]?.map(\.name) == ["novo"])
        tools.installError = NormalizedError(code: "skill-exists", message: "Já existe um skill chamado novo.")
        #expect(!(await c.install(provider: claude, name: "novo", description: "d", body: "b")))
        #expect(c.lastError?.code == "skill-exists")
    }

    @Test func removeDeletesThroughThePort() async {
        let tools = FakeLocalTools(skills: [claude: [revisar]])
        let c = ToolsController(tools: tools)
        await c.refresh(providers: [claude], workingDirectory: nil)
        await c.remove(revisar, provider: claude)
        #expect(tools.removed == [revisar])
        #expect(c.skills[claude]?.isEmpty == true)
    }

    /// Agentes diferentes leem a mesma pasta: apagar o skill tira de todos.
    @Test func removingASharedSkillUpdatesEveryAgentThatReadsIt() async {
        let codex = ConnectorID("codex")
        var shared = revisar
        shared.source = "Codex · usuário"
        let c = ToolsController(tools: FakeLocalTools(skills: [claude: [revisar], codex: [shared]]))
        await c.refresh(providers: [claude, codex], workingDirectory: nil)
        #expect(c.isShared(revisar))
        await c.remove(revisar, provider: claude)
        #expect(c.skills[codex]?.isEmpty == true)
        #expect(!c.isShared(revisar))
    }

    @Test func insertTextUsesTheBodyWithoutFrontmatter() async {
        let tools = FakeLocalTools()
        tools.bodies["revisar"] = "Leia o diff."
        let c = ToolsController(tools: tools)
        #expect(await c.insertText(for: revisar) == "Leia o diff.")
        // Skill só anunciado pelo agente: sem arquivo, vira uma citação pelo nome.
        let agentOnly = SkillInfo(name: "figma:use", description: "", path: "", source: "Agente")
        #expect(await c.insertText(for: agentOnly) == "Use o skill figma:use.")
    }

    @Test func hiddenSkillsArePersistedInPreferences() throws {
        var p = Preferences()
        p.hiddenSkills = ["revisar"]
        let data = try JSONEncoder().encode(p)
        #expect(try JSONDecoder().decode(Preferences.self, from: data).hiddenSkills == ["revisar"])
        #expect(try JSONDecoder().decode(Preferences.self, from: Data("{}".utf8)).hiddenSkills.isEmpty)
    }
}
