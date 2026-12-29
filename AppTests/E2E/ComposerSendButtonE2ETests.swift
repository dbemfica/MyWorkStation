import Domain
import Foundation
import Testing

extension AppFlowTests {
    /// A troca do botão e a ligação dele com o cancelamento só existem na tela montada.
    @Test("o botão de enviar vira Interromper durante o turno, encerra o turno e volta a Enviar")
    func sendButtonInterruptsTheTurn() async throws {
        try await HeadlessApp.run { app in
            try await app.connect("Agente simulado")
            try await app.press("Agentes")
            let sessions = app.model.sessions
            let id = try #require(sessions.selectedSessionID)
            #expect(app.button("Interromper") == nil)
            // “devagar” estende a resposta simulada: o turno ainda corre quando o botão é usado.
            try await app.type("Responda devagar")
            try await app.press("Enviar")
            try await app.waitUntil("botão único") {
                app.button("Interromper")?.isEnabled == true && ["Enviar", "Na fila", "Orientar"].allSatisfy { app.button($0) == nil }
            }
            // Um rascunho não traz o envio de volta nem é enviado pelo botão.
            try await app.type("depois")
            #expect(app.button("Interromper")?.isEnabled == true)
            try await app.press("Interromper")
            // A interrupção pausa a sessão: o botão volta, e o envio espera a retomada.
            try await app.waitUntil("Enviar de volta") { app.button("Enviar") != nil && app.button("Interromper") == nil }
            #expect(app.composer?.string == "depois")
            #expect(sessions.session(id)?.messages.filter { $0.role == .user }.map(\.text) == ["Responda devagar"])
        }
    }
}

/// Gera imagens do botão do compositor para revisão visual. Só roda quando a pasta de saída é informada em
/// `TEST_RUNNER_MW_PRINTS`; na suíte normal fica desligado.
@MainActor
@Suite("Prints do botão do compositor", .serialized, .enabled(if: ProcessInfo.processInfo.environment["MW_PRINTS"] != nil))
struct ComposerSendButtonPrintTests {
    @Test(arguments: [SessionStatus.completed, .running])
    func button(status: SessionStatus) async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MW_PRINTS"]))
        try await HeadlessApp.run(size: CGSize(width: 1100, height: 600)) { app in
            try await app.connect("Agente simulado")
            let selection = AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sim-rapido")
            let session = AgentSession(title: "Relatório de vendas", project: "Exemplo", selection: selection)
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            try await app.press("Agentes")
            if status == .running {
                try await app.type("Resuma devagar os números do trimestre.")
                try await app.press("Enviar")
                try await app.waitUntil("turno em andamento") { app.button("Interromper") != nil }
            }
            try await app.type("Compare com o ano anterior")
            for _ in 0..<15 { try await Task.sleep(for: .milliseconds(30)); app.window.contentView?.layoutSubtreeIfNeeded() }
            try app.snapshot().write(to: folder.appendingPathComponent("compositor-\(status == .running ? "trabalhando" : "parado").png"))
        }
    }
}
