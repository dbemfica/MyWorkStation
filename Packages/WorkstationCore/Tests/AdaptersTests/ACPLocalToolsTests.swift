import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// Skills e servidores MCP dos agentes ACP, só em pasta temporária com dados sintéticos.
@Suite("Skills e MCP dos agentes ACP")
struct ACPLocalToolsTests {
    private let copilot = ConnectorID("github-copilot"), antigravity = ConnectorID("antigravity"), openCode = ConnectorID("opencode")
    private let home: URL, project: URL

    init() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tools-\(UUID().uuidString)")
        home = root.appendingPathComponent("home")
        project = root.appendingPathComponent("projeto")
    }

    private func write(_ text: String, _ base: URL, _ path: String) throws {
        let url = base.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func names(_ provider: ConnectorID) async -> [String] {
        await LocalToolsSource(home: home).skills(provider: provider, workingDirectory: project.path).map { "\($0.name) · \($0.source)" }
    }

    @Test func skillsComeFromTheFoldersEachCLIReads() async throws {
        for path in [".copilot/skills/a", ".gemini/config/skills/b", ".config/opencode/skills/c", ".agents/skills/d", ".claude/skills/e"] {
            try write("x", home, path + "/SKILL.md")
        }
        for path in [".github/skills/f", ".agents/skills/g", ".claude/skills/h", ".opencode/skills/i"] { try write("x", project, path + "/SKILL.md") }
        #expect(await names(copilot) == ["a · Copilot · usuário", "d · Copilot · usuário", "f · Copilot · projeto", "g · Copilot · projeto", "h · Copilot · projeto"])
        #expect(await names(antigravity) == ["b · Antigravity · usuário", "d · Antigravity · usuário", "g · Antigravity · projeto"])
        #expect(await names(openCode) == ["c · OpenCode · usuário", "d · OpenCode · usuário", "e · OpenCode · usuário",
                                          "g · OpenCode · projeto", "h · OpenCode · projeto", "i · OpenCode · projeto"])
    }

    @Test func newSkillsGoToTheFolderOfTheAgent() async throws {
        let source = LocalToolsSource(home: home)
        for (provider, folder) in [(copilot, ".copilot/skills"), (antigravity, ".gemini/config/skills"), (openCode, ".config/opencode/skills")] {
            #expect(source.support(provider: provider)?.skillsFolder == folder)
            let skill = try await source.install(provider: provider, name: "novo", description: "x", body: "y")
            #expect(skill.path == home.appendingPathComponent(folder + "/novo/SKILL.md").path)
            try await source.remove(skill)
            #expect(!FileManager.default.fileExists(atPath: skill.path))
        }
    }

    @Test func projectSkillsOfTheseAgentsCanBeRemoved() async throws {
        for folder in [".github/skills", ".opencode/skills"] {
            try write("x", project, folder + "/velho/SKILL.md")
            let path = project.appendingPathComponent(folder + "/velho/SKILL.md").path
            try await LocalToolsSource(home: home).remove(SkillInfo(name: "velho", description: "", path: path, source: ""))
            #expect(!FileManager.default.fileExists(atPath: path))
        }
    }

    @Test func unknownAgentsHaveNoSupport() {
        #expect(LocalToolsSource(home: home).support(provider: ConnectorID("outro")) == nil)
    }

    private func servers(_ provider: ConnectorID) async -> [MCPServerInfo] {
        await LocalToolsSource(home: home).mcpServers(provider: provider, workingDirectory: project.path)
    }

    /// A definição do projeto vence a do usuário, e `.github/mcp.json` só vale sem `.mcp.json`.
    @Test func copilotServersComeFromUserAndProject() async throws {
        try write(#"{"mcpServers":{"docs":{"type":"http","url":"https://exemplo.invalid/mcp","headers":{"Authorization":"segredo"}},"local":{"command":"antigo"}}}"#, home, ".copilot/mcp-config.json")
        try write(#"{"mcpServers":{"gh":{"type":"local","command":"srv"}}}"#, project, ".github/mcp.json")
        #expect(await servers(copilot).map(\.name) == ["docs", "local", "gh"])
        try write(#"{"mcpServers":{"local":{"type":"local","command":"npx","args":["-y","pacote"]},},} // fim"#, project, ".mcp.json")
        let found = await servers(copilot)
        #expect(found.map { "\($0.name) · \($0.scope) · \($0.transport)" } == [
            "docs · usuário · http · https://exemplo.invalid/mcp", "local · projeto · stdio · npx -y pacote"])
        #expect(found[0].secretKeys == ["Authorization"])
        #expect(!found.description.contains("segredo"))
    }

    @Test func antigravityServersAcceptTheLegacyURLKey() async throws {
        try write(#"{"mcpServers":{"a":{"serverUrl":"https://exemplo.invalid/a"},"b":{"command":"srv","env":{"TOKEN":"segredo"}}}}"#, home, ".gemini/config/mcp_config.json")
        let found = await servers(antigravity)
        #expect(found.map(\.transport) == ["http · https://exemplo.invalid/a", "stdio · srv"])
        #expect(found[1].secretKeys == ["TOKEN"])
    }

    /// O arquivo aceita comentários e tem o formato novo (`mcp.servers`) e o antigo (`mcp.<nome>`).
    @Test func openCodeServersReadBothFormatsWithComments() async throws {
        try write(#"""
        { // comentário
          "mcp": { "antigo": { "type": "local", "command": ["npx", "-y", "pacote"], "environment": { "TOKEN": "segredo" }, }, },
        }
        """#, home, ".config/opencode/opencode.json")
        try write(#"{"mcp":{"servers":{"novo":{"type":"remote","url":"https://exemplo.invalid/mcp","headers":{"X-Key":"segredo"}}}}}"#, project, "opencode.jsonc")
        let found = await servers(openCode)
        #expect(found.map { "\($0.name) · \($0.scope) · \($0.transport)" } == [
            "antigo · usuário · stdio · npx -y pacote", "novo · projeto · http · https://exemplo.invalid/mcp"])
        #expect(found.map(\.secretKeys) == [["TOKEN"], ["X-Key"]])
        #expect(!found.description.contains("segredo"))
    }

    @Test func disabledOpenCodeServersAreMarked() async throws {
        try write(#"{"mcp":{"a":{"type":"local","command":["x"],"enabled":false},"b":{"type":"local","command":["y"],"enabled":true}}}"#, home, ".config/opencode/opencode.json")
        #expect(await servers(openCode).map(\.transport) == ["stdio · x · desativado", "stdio · y"])
    }

    @Test func emptyOrMissingFilesYieldNothing() async throws {
        try write("", home, ".gemini/config/mcp_config.json")
        for provider in [copilot, antigravity, openCode] { #expect(await servers(provider).isEmpty) }
    }
}
