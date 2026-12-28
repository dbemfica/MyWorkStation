@testable import Application
import Domain
import Foundation
import Testing

extension AppFlowTests {
    /// É e2e porque o que se confere é o que a sidebar monta abaixo do card.
    @Test("card de sessão não mostra linha de subagente")
    func sessionCardHasNoSubagentRow() async throws {
        try await HeadlessApp.run { app in
            let selection = AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico")
            var session = AgentSession(title: "Sessão sintética", project: "Exemplo", selection: selection, status: .running)
            session.trackSubagent(SubagentInfo(id: "a", title: "Mapear", status: .completed), at: Date(timeIntervalSince1970: 0))
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            try await app.press("Agentes")
            try await app.wait("card da sessão") { app.model.sessions.selectedSession?.id == session.id ? true : nil }
            app.window.contentView?.layoutSubtreeIfNeeded()

            #expect(app.button("Subagente: Mapear, \(SessionStatus.completed.label)") == nil)
        }
    }
}
