import AppKit
import SwiftUI
import Testing
import Domain
import Application
import TestSupport

/// Gera imagens do cabeçalho do turno para revisão visual, com agente e dados sintéticos. Precisa da tela montada
/// porque confere a posição e o corte do texto. Só roda quando a pasta de saída é informada em `TEST_RUNNER_MW_PRINTS`.
@MainActor
@Suite("Prints do cabeçalho do turno", .serialized, .enabled(if: ProcessInfo.processInfo.environment["MW_PRINTS"] != nil))
struct TurnHeaderPrintTests {
    @Test(arguments: [false, true])
    func working(several: Bool) async throws {
        let output = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MW_PRINTS"]))
        let agent = FakeAccountAgent(id: "claude-code", displayName: "Claude Code")
        agent.runtime.models = [ModelDescriptor(id: "opus", providerID: agent.providerID, displayName: "Opus 5.6", vendor: "Anthropic",
                                                efforts: ["low", "high"], defaultEffort: "high", speeds: [], isDefault: true)]
        agent.signIn("pessoal@exemplo.test")
        try await HeadlessApp.run(size: CGSize(width: 1280, height: 860), agents: [agent]) { app in
            let model = app.model
            await model.connectors.run(.connect, on: agent.providerID)
            if several { _ = try await model.accounts.add(to: agent.providerID, name: "Empresa") }
            await model.reloadCatalog()
            let id = try #require(model.sessions.selectedSessionID)
            model.connectors.navigate(to: .agents)
            model.sessions.setSelection(id, AgentSelection(providerID: agent.providerID, modelID: "opus", effort: "low"))
            model.sessions.updateDraft(id, "Resuma o projeto de exemplo")
            #expect(model.sessions.send(id))
            try await app.waitUntil("turno enviado") { !agent.runtime.requests.isEmpty }
            agent.runtime.emit(.accepted(runID: RunID("turno-1"), providerSessionRef: "sessao-1"))
            agent.runtime.emit(.textDelta("O projeto de exemplo tem três módulos.\n\n"))
            let label = several ? "Opus 5.6 · Baixo · Principal" : "Opus 5.6 · Baixo"
            try await app.waitUntil("cabeçalho do turno") { app.text(containing: label) != nil }
            for _ in 0..<20 { try await Task.sleep(for: .milliseconds(50)); app.window.contentView?.layoutSubtreeIfNeeded() }
            try app.snapshot(scale: 2).write(to: output.appendingPathComponent("turno-\(several ? "duas-contas" : "uma-conta").png"))
            agent.runtime.emit(.completed)
            await model.sessions.waitUntilIdle(id)
        }
    }
}
