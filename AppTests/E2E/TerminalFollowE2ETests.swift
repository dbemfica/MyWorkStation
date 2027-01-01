import AppKit
import Application
import Domain
import Testing

extension AppFlowTests {
    /// O unitário não basta: só a tela montada mostra que o SwiftUI dá layout ao terminal ainda vazio e não repete o
    /// layout quando o texto chega.
    @Test("terminal aberto vazio acompanha o fim da saída contínua")
    func terminalOpenedEmptyFollowsTheEnd() async throws {
        try await HeadlessApp.run { app in
            let session = AgentSession(title: "Terminal sintético", project: "Exemplo",
                                       selection: AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico"))
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            try await app.press("Agentes")
            app.model.panels.open(.terminal, in: session.id)
            @MainActor func output() -> OutputScrollView? {
                app.window.contentView.flatMap { HeadlessApp.view(OutputScrollView.self, in: $0) }
            }
            let view = try await app.wait("terminal montado") { output() }
            try await app.waitUntil("terminal iniciado") { view.output.string.contains("Terminal simulado") }
            for block in 0..<8 {
                let lines = (0..<60).map { "bloco \(block) linha sintética \($0)" }.joined(separator: "\n")
                await app.model.terminals.send(session.id, lines + "\nfim \(block)\n")
                try await app.waitUntil("bloco \(block)") { view.output.string.contains("fim \(block)") }
                app.window.contentView?.layoutSubtreeIfNeeded()
                #expect(view.contentView.bounds.minY > 0)
                #expect(abs(view.output.frame.maxY - view.contentView.bounds.maxY) <= 1)
            }
            #expect(output() === view)
        }
    }
}
