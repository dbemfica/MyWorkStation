import AppKit
import Foundation
import Testing
import Domain
import Application
import TestSupport

@MainActor
@Suite("Skills ao remover e vincular de novo uma conta")
struct RemovedAccountTests {
    @Test("remover esquece os skills da conta, e vincular de novo os traz de volta")
    func removeAndRelink() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let agent = FakeAccountAgent(id: "claude-code", displayName: "Claude Code")
        agent.signIn("pessoal@exemplo.test")
        let store = FileManager.default.temporaryDirectory.appendingPathComponent("mw-skills-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: store) }
        let model = AppModel(options: LaunchOptions(uiTesting: true, storeDirectory: store, agents: [agent]))
        await model.start()
        await model.connectors.run(.connect, on: agent.providerID)
        let ref = try await model.accounts.add(to: agent.providerID, name: "Empresa")
        (model.accounts.connector(ref) as? FakeAccountAgent)?.signIn("empresa@exemplo.test")
        let folder = try #require(model.accounts.book.account(ref)?.folder)
        let skill = URL(fileURLWithPath: folder).appendingPathComponent("skills/exemplo")
        try FileManager.default.createDirectory(at: skill, withIntermediateDirectories: true)
        try Data("---\nname: exemplo\ndescription: Sintético\n---\nTexto".utf8).write(to: skill.appendingPathComponent("SKILL.md"))
        await model.runAccount(.connect, on: ref)
        #expect(model.tools.skills(of: ref).map(\.name) == ["exemplo"])
        await model.removeAccount(ref)
        #expect(model.tools.skills(of: ref).isEmpty)
        await model.relinkAccount(ref)
        #expect(model.accounts.block(ref) == nil)
        #expect(model.tools.skills(of: ref).map(\.name) == ["exemplo"])
    }
}
