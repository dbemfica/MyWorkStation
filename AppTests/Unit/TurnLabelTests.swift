import AppKit
import Foundation
import Testing
import Domain
import Application
import TestSupport

/// Texto entre o ícone do agente e o status, no cabeçalho do turno.
@MainActor
@Suite("Modelo, esforço e conta no turno")
struct TurnLabelTests {
    private let claude = ConnectorID("claude-code")

    private func make() async -> (AppModel, FakeAccountAgent) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let agent = FakeAccountAgent(id: claude.rawValue, displayName: "Claude Code")
        agent.runtime.models = [ModelDescriptor(id: "opus", providerID: claude, displayName: "Opus 5.6", vendor: "Anthropic",
                                                efforts: ["low", "high"], defaultEffort: "high", speeds: [], isDefault: true)]
        agent.signIn("pessoa@exemplo.test")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mw-turno-\(UUID().uuidString)")
        let model = AppModel(options: LaunchOptions(uiTesting: true, storeDirectory: folder, agents: [agent]))
        await model.start()
        await model.connectors.run(.connect, on: claude)
        await model.reloadCatalog()
        return (model, agent)
    }

    @Test("com uma conta, mostra só o modelo com a versão e o esforço")
    func singleAccount() async {
        let (model, _) = await make()
        #expect(model.turnLabel(AgentSelection(providerID: claude, modelID: "opus", effort: "low")) == "Opus 5.6 · Baixo")
        #expect(model.turnLabel(AgentSelection(providerID: claude, modelID: "opus")) == "Opus 5.6")
    }

    @Test("com mais de uma conta, mostra também a conta, inclusive a principal")
    func severalAccounts() async throws {
        let (model, agent) = await make()
        let work = try await model.accounts.add(to: agent.providerID, name: "Empresa")
        #expect(model.turnLabel(AgentSelection(providerID: claude, modelID: "opus", effort: "low")) == "Opus 5.6 · Baixo · Principal")
        #expect(model.turnLabel(AgentSelection(providerID: claude, accountID: work.accountID, modelID: "opus", effort: "high"))
            == "Opus 5.6 · Alto · Empresa")
    }

    @Test("fora do catálogo, mostra o ID do modelo; sem nada a dizer, não mostra texto")
    func unknownModel() async {
        let (model, _) = await make()
        #expect(model.turnLabel(AgentSelection(providerID: claude, modelID: "modelo-antigo", effort: "low")) == "modelo-antigo · Baixo")
        #expect(model.turnLabel(AgentSelection(providerID: claude, modelID: "")) == nil)
    }
}
