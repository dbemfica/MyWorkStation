import Domain
import Foundation
import Testing

/// Reiniciar o app mata o que o agente deixou em segundo plano, mesmo sem turno em andamento.
@MainActor
@Suite("Tarefa em segundo plano no app")
struct BackgroundWorkTests {
    @Test func restartWarningCountsWaitingSessions() async {
        let model = await TestModel.make()
        var session = AgentSession(title: "Baixar", project: "Portal",
                                   selection: AgentSelection(providerID: ConnectorID("codex"), modelID: "m"), status: .completed)
        model.sessions.restore(sessions: [session], selected: nil, favorites: [])
        #expect(model.restartWarning == nil)
        let now = Date()
        session.backgroundWork = BackgroundWork(tasks: [BackgroundTask(id: "t1", title: "Baixar", startedAt: now)], since: now)
        model.sessions.restore(sessions: [session], selected: nil, favorites: [])
        #expect(model.restartWarning == "1 sessão em execução será interrompida.")
    }
}
