import Foundation
import Testing
import Domain
@testable import Application

@MainActor
struct SidebarEventOrderTests {
    @Test func sidebarFollowsEventsRatherThanCreationOrEdits() throws {
        let controller = SessionsController(runtimeResolver: { _ in nil })
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        controller.now = { start }
        let first = controller.createSession(project: "Projeto")
        let second = controller.createSession(project: "Projeto")
        let approval = controller.createSession(project: "Projeto")
        for id in [first, second, approval] { controller.mutate(id) { $0.status = .running } }
        controller.mutate(approval) { $0.status = .awaitingAction }
        controller.now = { start.addingTimeInterval(1) }
        controller.mutate(second) { $0.status = .completed }
        controller.mutate(first) {
            $0.status = .completed
            $0.backgroundWork = BackgroundWork(tasks: [], since: start)
        }
        #expect(controller.sidebarOrder().working.map(\.id) == [first])
        #expect(controller.sidebarOrder().idle.map(\.id) == [second, approval])

        controller.now = { start.addingTimeInterval(2) }
        controller.mutate(first) { $0.backgroundWork = nil }
        controller.updateDraft(approval, "Texto sintético")
        controller.mutate(approval) { $0.title = "Aprovação" }

        let expected = [first, second, approval]
        let filter = SessionFilter(text: "projeto", project: "Projeto")
        #expect(controller.sidebarOrder().idle.map(\.id) == expected)
        #expect(controller.visibleSections(filter: filter).flatMap(\.sessions).map(\.id) == expected)

        let data = try JSONEncoder().encode(controller.sessions)
        let restored = SessionsController(runtimeResolver: { _ in nil })
        restored.restore(sessions: try JSONDecoder().decode([AgentSession].self, from: data),
                         selected: nil, favorites: [])
        #expect(restored.sidebarOrder().idle.map(\.id) == expected)
    }
}
