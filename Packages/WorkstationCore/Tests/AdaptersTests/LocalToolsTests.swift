import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// Skills e servidores MCP lidos e gravados só em uma pasta temporária com dados sintéticos.
@Suite("Adaptadores: skills e servidores MCP locais")
struct LocalToolsTests {
    let claude = ConnectorID("claude-code")
    let codex = ConnectorID("codex")

    func sandbox() throws -> (home: URL, project: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tools-\(UUID().uuidString)")
        let home = root.appendingPathComponent("home"), project = root.appendingPathComponent("projeto")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        return (home, project)
    }

    func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    @Test func claudeSkillsComeFromUserAndProjectFolders() async throws {
        let (home, project) = try sandbox()
        try write("---\nname: revisar\ndescription: Revisa o diff\n---\nLeia o diff.", to: home.appendingPathComponent(".claude/skills/revisar/SKILL.md"))
        try write("Sem cabeçalho.", to: project.appendingPathComponent(".claude/skills/deploy/SKILL.md"))
        try write("ignorado", to: home.appendingPathComponent(".claude/skills/solto.md"))
        let source = LocalToolsSource(home: home)
        let skills = await source.skills(provider: claude, workingDirectory: project.path)
        #expect(skills.map(\.name) == ["deploy", "revisar"])
        #expect(skills.first { $0.name == "revisar" }?.description == "Revisa o diff")
        #expect(skills.first { $0.name == "revisar" }?.source == "Claude · usuário")
        #expect(skills.first { $0.name == "deploy" }?.source == "Claude · projeto")
    }

    @Test func codexSkillsComeFromCodexAndAgentsFolders() async throws {
        let (home, project) = try sandbox()
        try write("---\nname: pr\ndescription: Abre PR\n---\nx", to: home.appendingPathComponent(".codex/skills/pr/SKILL.md"))
        try write("---\nname: teste\ndescription: Roda testes\n---\nx", to: project.appendingPathComponent(".agents/skills/teste/SKILL.md"))
        let skills = await LocalToolsSource(home: home).skills(provider: codex, workingDirectory: project.path)
        #expect(skills.map(\.name) == ["pr", "teste"])
        #expect(skills.map(\.source) == ["Codex · usuário", "Codex · projeto"])
    }

    @Test func skillContentHasNoFrontmatter() async throws {
        let (home, _) = try sandbox()
        let url = home.appendingPathComponent(".claude/skills/revisar/SKILL.md")
        try write("---\nname: revisar\ndescription: x\n---\n\nLeia o diff.\n", to: url)
        let skill = SkillInfo(name: "revisar", description: "x", path: url.path, source: "Claude · usuário")
        #expect(await LocalToolsSource(home: home).content(of: skill) == "Leia o diff.")
    }

    @Test func installingWritesSkillMdInTheUserFolder() async throws {
        let (home, _) = try sandbox()
        let source = LocalToolsSource(home: home)
        let skill = try await source.install(provider: claude, name: "revisar", description: "Revisa", body: "Leia o diff.")
        #expect(skill.path == home.appendingPathComponent(".claude/skills/revisar/SKILL.md").path)
        let text = try String(contentsOfFile: skill.path, encoding: .utf8)
        #expect(SkillDocument(text: text).body == "Leia o diff.")
        // Não sobrescreve um skill existente.
        await #expect(throws: NormalizedError.self) {
            _ = try await source.install(provider: claude, name: "revisar", description: "Outro", body: "y")
        }
    }

    @Test func installingRejectsUnsafeNames() async throws {
        let (home, _) = try sandbox()
        await #expect(throws: NormalizedError.self) {
            _ = try await LocalToolsSource(home: home).install(provider: claude, name: "../fora", description: "x", body: "y")
        }
    }

    @Test func removingDeletesOnlyTheSkillFolder() async throws {
        let (home, _) = try sandbox()
        let source = LocalToolsSource(home: home)
        let skill = try await source.install(provider: codex, name: "pr", description: "PR", body: "x")
        try write("outro", to: home.appendingPathComponent(".codex/skills/outro/SKILL.md"))
        try await source.remove(skill)
        #expect(!FileManager.default.fileExists(atPath: home.appendingPathComponent(".codex/skills/pr").path))
        #expect(FileManager.default.fileExists(atPath: home.appendingPathComponent(".codex/skills/outro/SKILL.md").path))
    }

    @Test func removingOutsideTheKnownFoldersIsRefused() async throws {
        let (home, project) = try sandbox()
        let url = project.appendingPathComponent("qualquer/SKILL.md")
        try write("x", to: url)
        await #expect(throws: NormalizedError.self) {
            try await LocalToolsSource(home: home).remove(SkillInfo(name: "qualquer", description: "", path: url.path, source: "?"))
        }
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func claudeMcpServersAreReadWithoutSecrets() async throws {
        let (home, project) = try sandbox()
        try write("""
        {"mcpServers": {"docs": {"type": "http", "url": "https://exemplo.invalid/mcp", "headers": {"Authorization": "Bearer segredo"}},
                        "local": {"command": "npx", "args": ["-y", "pacote"], "env": {"TOKEN": "segredo"}}},
         "projects": {"\(project.path)": {"mcpServers": {"proj": {"command": "./srv"}}}}}
        """, to: home.appendingPathComponent(".claude.json"))
        let servers = await LocalToolsSource(home: home).mcpServers(provider: claude, workingDirectory: project.path)
        #expect(servers.map(\.name) == ["docs", "local", "proj"])
        #expect(servers[0].transport == "http · https://exemplo.invalid/mcp")
        #expect(servers[1].transport == "stdio · npx -y pacote")
        #expect(servers[1].secretKeys == ["TOKEN"])
        #expect(servers[0].secretKeys == ["Authorization"])
        #expect(servers[2].scope == "projeto")
        #expect(!servers.description.contains("segredo"))
    }

    @Test func codexMcpServersAreReadFromConfigToml() async throws {
        let (home, _) = try sandbox()
        try write("""
        model = "gpt-5.5"

        [mcp_servers.docs]
        url = "https://exemplo.invalid/mcp"
        bearer_token_env_var = "DOCS_TOKEN"

        [mcp_servers.local]
        command = "npx"
        args = ["-y", "pacote"]

        [mcp_servers.local.env]
        TOKEN = "segredo"

        [profiles.x]
        model = "o3"
        """, to: home.appendingPathComponent(".codex/config.toml"))
        let servers = await LocalToolsSource(home: home).mcpServers(provider: codex, workingDirectory: nil)
        #expect(servers.map(\.name) == ["docs", "local"])
        #expect(servers[0].transport == "http · https://exemplo.invalid/mcp")
        #expect(servers[1].transport == "stdio · npx -y pacote")
        #expect(servers[1].secretKeys == ["TOKEN"])
        #expect(!servers.description.contains("segredo"))
    }

    @Test func missingConfigFilesYieldNothing() async throws {
        let (home, _) = try sandbox()
        let source = LocalToolsSource(home: home)
        #expect(await source.mcpServers(provider: claude, workingDirectory: nil).isEmpty)
        #expect(await source.skills(provider: codex, workingDirectory: nil).isEmpty)
    }
}
