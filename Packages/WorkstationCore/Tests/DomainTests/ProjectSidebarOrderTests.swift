import Foundation
import Testing
@testable import Domain

@Suite("Posição das sessões de projeto na barra lateral")
struct ProjectSidebarOrderTests {
    @Test(arguments: [SessionStatus.awaitingAction, .completed])
    func projectSessionMovesUpAfterRunning(_ nextStatus: SessionStatus) {
        let project = ProjectID()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let selection = AgentSelection(providerID: ConnectorID("fake"), modelID: "fake")
        var task = AgentSession(title: "Tarefa", project: "Projeto", selection: selection,
                                status: .running, projectID: project)
        let loose = AgentSession(title: "Sessão solta", project: "", selection: selection, status: .running)

        let running = SessionOrganizer.sidebar([task, loose], now: now)
        #expect(Set(running.working.map(\.id)) == [task.id, loose.id])
        #expect(running.idle.isEmpty)

        task.status = nextStatus
        let stopped = SessionOrganizer.sidebar([task, loose], now: now)
        #expect(stopped.working.map(\.id) == [loose.id])
        #expect(stopped.idle.map(\.id) == [task.id])
    }
}
