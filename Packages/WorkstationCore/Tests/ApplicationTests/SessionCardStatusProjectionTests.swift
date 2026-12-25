import Foundation
import Observation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Duração do último turno na projeção")
struct SessionCardStatusProjectionTests {
    enum End: CaseIterable, Sendable { case completed, failed, cancelled }

    @MainActor final class Counter { var count = 0 }

    @Test("só o turno concluído tem duração, e o texto em andamento não a publica", arguments: End.allCases)
    func durationFollowsTheTurn(_ end: End) async throws {
        let runtime = FakeAgentRuntime(providerID: ConnectorID("codex"))
        let controller = SessionsController(runtimeResolver: { _ in runtime })
        controller.streamInterval = .milliseconds(1)
        let id = controller.createSession()
        let projection = try #require(controller.projection(id))
        #expect(projection.lastTurnDuration == nil)

        controller.updateDraft(id, "Tarefa de exemplo")
        #expect(controller.send(id))
        await runtime.waitForRequests(1)
        runtime.emit(.accepted(runID: RunID("r"), providerSessionRef: nil))
        runtime.emit(.textDelta("Começo"))
        for _ in 0..<400 where controller.session(id)?.messages.last?.text != "Começo" { try await Task.sleep(for: .milliseconds(3)) }

        let counter = Counter()
        withObservationTracking { _ = projection.lastTurnDuration } onChange: { MainActor.assumeIsolated { counter.count += 1 } }
        controller.updateDraft(id, "próxima")
        runtime.emit(.textDelta(" e mais"))
        for _ in 0..<400 where controller.session(id)?.messages.last?.text != "Começo e mais" { try await Task.sleep(for: .milliseconds(3)) }
        #expect(controller.session(id)?.messages.last?.text == "Começo e mais")
        #expect(counter.count == 0)

        switch end {
        case .completed: runtime.emit(.completed)
        case .failed: runtime.emit(.failed(NormalizedError(code: "x", message: "Falha simulada")))
        case .cancelled: runtime.emit(.cancelled)
        }
        await controller.waitUntilIdle(id)
        #expect((projection.lastTurnDuration != nil) == (end == .completed))
        #expect(projection.lastTurnDuration == controller.session(id)?.lastTurnDuration)
        #expect(projection.cardStatus(now: .now) == controller.session(id)?.cardStatus(now: .now))
    }

    @Test("projeto usa o nome escolhido ou, sem ele, o da pasta")
    func projectNameIsOptional() {
        let controller = SessionsController(runtimeResolver: { _ in nil })
        let folder = URL(fileURLWithPath: "/synthetic/Portal")
        #expect(controller.createProject(directory: folder, name: "  Portal do Cliente ").name == "Portal do Cliente")
        #expect(controller.createProject(directory: folder, name: "  ").name == "Portal")
        #expect(controller.createProject(directory: folder).name == "Portal")
    }
}
