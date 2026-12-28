import Foundation
import Testing
import Domain
@testable import Application

@MainActor
@Suite("Ferramentas de cada conta no app")
struct AccountToolsControllerTests {
    private struct Tools: LocalToolsPort {
        var name = "principal"
        func scoped(to folder: String, provider: ConnectorID) -> any LocalToolsPort { Tools(name: folder) }
        func skills(provider: ConnectorID, workingDirectory: String?) async -> [SkillInfo] {
            [SkillInfo(name: name, description: "", path: "/\(name)/SKILL.md", source: "")]
        }
        func content(of skill: SkillInfo) async -> String? { nil }
        func install(provider: ConnectorID, name: String, description: String, body: String) async throws -> SkillInfo {
            SkillInfo(name: name, description: "", path: "/\(self.name)/\(name)/SKILL.md", source: "")
        }
        func remove(_ skill: SkillInfo) async throws {}
        func mcpServers(provider: ConnectorID, workingDirectory: String?) async -> [MCPServerInfo] { [] }
    }

    @Test("os menus e a tela mostram os skills da conta certa")
    func eachAccountHasItsSkills() async {
        let agent = ConnectorID("agente")
        let main = AgentAccountRef(agent, .main), b = AgentAccountRef(agent, AccountID("b"))
        let tools = ToolsController(tools: Tools())
        await tools.refresh(accounts: [(main, nil), (b, "empresa")], workingDirectory: nil)
        #expect(tools.skills(of: main).map(\.name) == ["principal"])
        #expect(tools.skills(of: b).map(\.name) == ["empresa"])
        #expect(tools.suggestions(account: b, query: "", providerSkills: []).map(\.name) == ["empresa"])
        #expect(tools.skills[agent]?.map(\.name) == ["principal"])
        #expect(await tools.install(account: b, name: "novo", description: "", body: "x"))
        #expect(tools.skills(of: b).map(\.name) == ["empresa", "novo"])
        #expect(tools.skills(of: main).count == 1)
        await tools.remove(tools.skills(of: b)[0], account: b)
        #expect(tools.skills(of: b).map(\.name) == ["novo"])
        #expect(tools.skills(of: main).count == 1)
    }
}
