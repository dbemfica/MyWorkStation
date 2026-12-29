import Foundation
import Testing
import Domain
@testable import Application

@MainActor
@Suite("Ferramentas de uma conta removida")
struct RemovedAccountToolsTests {
    /// Todas as contas leem o mesmo skill de projeto.
    private struct Tools: LocalToolsPort {
        func scoped(to folder: String, provider: ConnectorID) -> any LocalToolsPort { self }
        func skills(provider: ConnectorID, workingDirectory: String?) async -> [SkillInfo] {
            [SkillInfo(name: "projeto", description: "", path: "/projeto/SKILL.md", source: "")]
        }
        func content(of skill: SkillInfo) async -> String? { nil }
        func install(provider: ConnectorID, name: String, description: String, body: String) async throws -> SkillInfo {
            SkillInfo(name: name, description: "", path: "/\(name)/SKILL.md", source: "")
        }
        func remove(_ skill: SkillInfo) async throws {}
        func mcpServers(provider: ConnectorID, workingDirectory: String?) async -> [MCPServerInfo] {
            [MCPServerInfo(name: "servidor", transport: "stdio", scope: "projeto", secretKeys: [])]
        }
    }

    @Test("a leitura seguinte esquece a conta, e o skill deixa de contar como compartilhado")
    func forgetsTheAccount() async {
        let main = AgentAccountRef(ConnectorID("agente"), .main), b = AgentAccountRef(ConnectorID("agente"), AccountID("b"))
        let tools = ToolsController(tools: Tools())
        await tools.refresh(accounts: [(main, nil), (b, "empresa")], workingDirectory: nil)
        #expect(tools.isShared(tools.skills(of: main)[0]))
        await tools.refresh(accounts: [(main, nil)], workingDirectory: nil)
        #expect(tools.skills(of: b).isEmpty)
        #expect(tools.servers(of: b).isEmpty)
        #expect(tools.skills(of: main).count == 1)
        #expect(!tools.isShared(tools.skills(of: main)[0]))
    }
}
