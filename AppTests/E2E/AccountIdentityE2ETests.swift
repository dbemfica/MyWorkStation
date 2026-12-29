import Testing
import Domain
import Application
import TestSupport

/// Precisa da tela montada: o defeito era o botão não existir em Configurações, com a regra certa no modelo.
@MainActor
@Suite("Login trocado em Configurações", .serialized)
struct AccountIdentityE2ETests {
    private func run(_ body: (HeadlessApp, FakeAccountAgent) async throws -> Void) async throws {
        let agent = FakeAccountAgent(id: "claude-code", displayName: "Claude Code")
        agent.signIn("antiga@exemplo.test")
        try await HeadlessApp.run(agents: [agent]) { app in
            await app.model.connectors.run(.connect, on: agent.providerID)
            app.model.connectors.navigate(to: .settings)
            app.model.settingsSection = .connectors
            try await body(app, agent)
        }
    }

    @Test("com uma conta só, a confirmação está na linha do agente")
    func confirmsWithOneAccount() async throws {
        try await run { app, agent in
            let ref = AgentAccountRef(agent.providerID, .main)
            try await app.waitUntil("linha do agente") { app.button("Detalhes de Claude Code") != nil }
            #expect(app.button("Usar o login novo") == nil)
            agent.signIn("nova@exemplo.test")
            await app.model.accounts.recheck()
            // Sem expandir os detalhes.
            try await app.press("Usar o login novo")
            #expect(app.model.accounts.block(ref) == nil)
            #expect(app.model.accounts.book.account(ref)?.identity == "nova@exemplo.test")
            try await app.waitUntil("aviso some") { app.button("Usar o login novo") == nil }
        }
    }

    @Test("com várias contas, o aviso aparece uma vez, na conta que mudou")
    func confirmsOnceWithSeveral() async throws {
        try await run { app, agent in
            let ref = try await app.model.accounts.add(to: agent.providerID, name: "Empresa")
            agent.signIn("nova@exemplo.test")
            await app.model.accounts.recheck()
            #expect(app.model.accounts.block(ref) != .removed)
            try await app.press("Detalhes de Claude Code")
            try await app.waitUntil("aviso na conta") { app.button("Usar o login novo") != nil }
            #expect(app.elements.filter { $0.isButton && $0.label == "Usar o login novo" }.count == 1)
        }
    }
}
