import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Status do card: controlador")
struct SessionBadgeControllerTests {
    let codex = ConnectorID("codex")

    private func makeController(_ runtime: FakeAgentRuntime) -> SessionsController {
        let controller = SessionsController(runtimeResolver: { id in id == runtime.providerID ? runtime : nil })
        controller.catalog = [ModelDescriptor(id: "gpt-5.5", providerID: codex, displayName: "GPT-5.5", vendor: "OpenAI",
                                              efforts: [], defaultEffort: nil, speeds: [])]
        return controller
    }

    @Test func sendStartsTheRunClockAndCompletionStopsIt() async {
        let runtime = FakeAgentRuntime(providerID: codex)
        let controller = makeController(runtime)
        let a = controller.createSession(project: "Portal")
        controller.updateDraft(a, "Faça")
        let before = Date()
        #expect(controller.send(a))
        let started = controller.session(a)?.runStartedAt
        #expect(started != nil && started! >= before)
        await runtime.waitForRequests(1)
        runtime.emit(.accepted(runID: RunID("r1"), providerSessionRef: nil))
        runtime.emit(.completed)
        await controller.waitUntilIdle(a)
        #expect(controller.session(a)?.runStartedAt == nil)
    }

    @Test func failureAndCancelStopTheRunClock() async {
        for event in [AgentEvent.failed(NormalizedError(code: "x", message: "x")), .cancelled] {
            let runtime = FakeAgentRuntime(providerID: codex)
            let controller = makeController(runtime)
            let a = controller.createSession(project: "Portal")
            controller.updateDraft(a, "Faça")
            _ = controller.send(a)
            await runtime.waitForRequests(1)
            runtime.emit(.accepted(runID: RunID("r1"), providerSessionRef: nil))
            runtime.emit(event)
            await controller.waitUntilIdle(a)
            #expect(controller.session(a)?.runStartedAt == nil)
        }
    }

    @Test func selectingAndLeavingASessionMarksItVisitedWithoutTouchingUpdatedAt() {
        let controller = makeController(FakeAgentRuntime(providerID: codex))
        let a = controller.createSession(project: "Portal")
        let b = controller.createSession(project: "Cliente")
        let updated = controller.session(a)!.updatedAt
        controller.selectedSessionID = a
        #expect(controller.session(a)?.lastVisitedAt != nil)
        #expect(controller.session(a)?.updatedAt == updated)
        let firstVisit = controller.session(a)!.lastVisitedAt!
        controller.selectedSessionID = b
        #expect(controller.session(a)!.lastVisitedAt! >= firstVisit)
        #expect(controller.session(b)?.lastVisitedAt != nil)
    }
}
