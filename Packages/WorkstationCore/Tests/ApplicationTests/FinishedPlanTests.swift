import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// O agente pode encerrar o turno sem marcar o último passo do plano. A tela mostra o plano fechado, e a sessão guarda o que ele enviou.
@MainActor
@Suite("Plano ao fim do turno")
struct FinishedPlanTests {
    private typealias Status = AgentPlan.Step.Status
    private let agent = ConnectorID("fake")

    /// Roda um turno com o plano informado e devolve os passos vistos na tela antes e depois do fim.
    private func shown(_ steps: [Status], endingWith end: AgentEvent) async throws -> (during: [Status]?, after: [Status]?, stored: [Status]?) {
        let runtime = FakeAgentRuntime(providerID: agent)
        let controller = SessionsController(runtimeResolver: { _ in runtime })
        let id = controller.createSession(project: "P")
        controller.setSelection(id, AgentSelection(providerID: agent, modelID: "m"))
        controller.updateDraft(id, "Corrija")
        #expect(controller.send(id))
        await runtime.waitForRequests(1)
        let projection = try #require(controller.projection(id))
        runtime.emit(.accepted(runID: RunID("r1"), providerSessionRef: "t1"))
        runtime.emit(.planUpdated(AgentPlan(steps: steps.map { .init(text: "Passo", status: $0) })))
        while projection.thread.plan == nil { await Task.yield() }
        let during = projection.thread.plan?.steps.map(\.status)
        runtime.emit(end)
        await controller.waitUntilIdle(id)
        return (during, projection.thread.plan?.steps.map(\.status), controller.session(id)?.plan?.steps.map(\.status))
    }

    @Test("turno concluído fecha o último passo em andamento")
    func completedTurnClosesTheLastStep() async throws {
        let plan = try await shown([.completed, .inProgress], endingWith: .completed)
        #expect(plan.during == [.completed, .inProgress])
        #expect(plan.after == [.completed, .completed])
        #expect(plan.stored == [.completed, .inProgress])
    }

    @Test("passos pendentes mantêm o plano como o agente deixou")
    func pendingStepsKeepThePlan() async throws {
        let plan = try await shown([.completed, .inProgress, .pending], endingWith: .completed)
        #expect(plan.after == [.completed, .inProgress, .pending])
    }

    @Test("falha e interrupção não concluem o passo")
    func unfinishedTurnsKeepTheStep() async throws {
        let failed = try await shown([.completed, .inProgress], endingWith: .failed(NormalizedError(code: "x", message: "caiu")))
        #expect(failed.after == [.completed, .inProgress])
        let cancelled = try await shown([.completed, .inProgress], endingWith: .cancelled)
        #expect(cancelled.after == [.completed, .inProgress])
    }

    @Test("pergunta aberta ao fim do turno mantém o passo em andamento")
    func openQuestionKeepsTheStep() {
        var session = AgentSession(title: "A", project: "P", selection: AgentSelection(providerID: agent, modelID: "m"), status: .completed)
        session.plan = AgentPlan(steps: [.init(text: "Passo", status: .inProgress)])
        session.pendingQuestions = [QuestionRequest(id: "q", runID: RunID("r1"), questions: [UserQuestion(id: "a", text: "Qual?", textFormat: .text)])]
        #expect(SessionProjection.ThreadContext(session).plan?.isComplete == false)
        session.pendingQuestions = []
        #expect(SessionProjection.ThreadContext(session).plan?.isComplete == true)
    }
}
