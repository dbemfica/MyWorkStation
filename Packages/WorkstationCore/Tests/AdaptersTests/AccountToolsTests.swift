import Foundation
import Testing
import Domain
import Application
@testable import Adapters

@Suite("Ferramentas por conta")
struct AccountToolsTests {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("mw-tools-\(UUID().uuidString)")
    var account: URL { home.appendingPathComponent("Contas/b") }

    private func write(_ path: String, _ text: String) throws {
        let url = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
    private func skill(_ name: String) -> String { "---\nname: \(name)\ndescription: d\n---\ncorpo" }

    @Test("cada conta lê a própria pasta, e a principal continua na pasta do usuário")
    func readsTheAccountFolder() async throws {
        for (id, folder, config, content) in [
            ("claude-code", ".claude", ".claude.json", #"{"mcpServers":{"NOME":{"command":"x"}}}"#),
            ("codex", ".codex", ".codex/config.toml", "[mcp_servers.NOME]\ncommand = \"x\"\n"),
            ("github-copilot", ".copilot", ".copilot/mcp-config.json", #"{"mcpServers":{"NOME":{"command":"x"}}}"#),
        ] {
            let provider = ConnectorID(id)
            defer { try? FileManager.default.removeItem(at: home) }
            try write("\(folder)/skills/um/SKILL.md", skill("um"))
            try write(config, content.replacingOccurrences(of: "NOME", with: "principal"))
            try write("Contas/b/skills/dois/SKILL.md", skill("dois"))
            try write("Contas/b/\((config as NSString).lastPathComponent)", content.replacingOccurrences(of: "NOME", with: "conta"))
            let main = LocalToolsSource(home: home)
            let scoped = main.scoped(to: account.path, provider: provider)
            #expect(await main.skills(provider: provider, workingDirectory: nil).map(\.name) == ["um"])
            #expect(await main.mcpServers(provider: provider, workingDirectory: nil).map(\.name) == ["principal"])
            #expect(await scoped.skills(provider: provider, workingDirectory: nil).map(\.name) == ["dois"])
            #expect(await scoped.mcpServers(provider: provider, workingDirectory: nil).map(\.name) == ["conta"])
            let new = try await scoped.install(provider: provider, name: "tres", description: "d", body: "b")
            #expect(new.path.hasPrefix(account.path))
            try await scoped.remove(new)
            #expect(scoped.support(provider: provider)?.mcpCommand.contains(account.path) == true)
        }
    }

    @Test("o OpenCode mantém a pasta de configuração do usuário em todos os perfis")
    func openCodeKeepsItsConfiguration() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        try write(".config/opencode/skills/um/SKILL.md", skill("um"))
        let provider = ConnectorID("opencode")
        let scoped = LocalToolsSource(home: home).scoped(to: account.path, provider: provider)
        #expect(await scoped.skills(provider: provider, workingDirectory: nil).map(\.name) == ["um"])
        #expect(scoped.support(provider: provider)?.mcpCommand == "opencode mcp")
    }
}
