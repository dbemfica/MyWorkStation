import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// O agente pode voltar a trabalhar sem uma mensagem do usuário, quando algo que deixou em segundo plano termina.
@MainActor
@Suite("Turnos iniciados pelo agente")
struct AgentStartedTurnTests {
    private let runtime = FakeAgentRuntime(providerID: ConnectorID("codex"))
    private let task = BackgroundTask(id: "t1", title: "Baixar", startedAt: Date(timeIntervalSince1970: 1_800_000_000))

    @MainActor final class Notices { var kinds: [SessionNotice.Kind] = [] }

    private func make(grace: Duration = .milliseconds(20)) -> (SessionsController, SessionID, Notices) {
        let runtime = runtime
        let c = SessionsController(runtimeResolver: { $0 == runtime.providerID ? runtime : nil })
        c.catalog = [ModelDescriptor(id: "m", providerID: runtime.providerID, displayName: "M", vendor: "T", efforts: [], defaultEffort: nil,
                                     speeds: [], isDefault: true)]
        c.backgroundGrace = grace
        let notices = Notices()
        c.onNotice = { notices.kinds.append($0.kind) }
        c.observe(runtime)
        return (c, c.createSession(project: "Portal"), notices)
    }

    /// Turno do usuário que termina deixando, ou não, uma tarefa em segundo plano.
    private func userTurn(_ c: SessionsController, _ id: SessionID, leaving tasks: [BackgroundTask] = []) async {
        c.updateDraft(id, "baixe e me avise")
        #expect(c.send(id))
        await runtime.waitForRequests(1)
        runtime.emit(.accepted(runID: RunID("r1"), providerSessionRef: "ref"))
        if !tasks.isEmpty {
            runtime.changeBackgroundTasks(id, tasks)
            await until { c.session(id)?.backgroundWork != nil }
        }
        runtime.emit(.messageCompleted("Aviso quando acabar."))
        runtime.emit(.completed)
        await c.waitUntilIdle(id)
    }

    private func until(_ condition: () -> Bool) async {
        for _ in 0..<1000 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(condition())
    }

    @Test func theAnswerIsAddedAndTheSessionGoesBackToWork() async {
        let (c, id, notices) = make()
        await userTurn(c, id)
        c.updateDraft(id, "rascunho")
        runtime.startOwnTurn(id, runID: RunID("r2"))
        await until { c.session(id)?.status == .running }
        #expect(c.isRunning(id))
        #expect(c.session(id)?.runStartedAt != nil)
        runtime.emit(.messageCompleted("O download acabou."))
        runtime.emit(.completed)
        await until { !c.isRunning(id) }
        let s = c.session(id)
        #expect(s?.status == .completed)
        #expect(s?.messages.map(\.text) == ["baixe e me avise", "Aviso quando acabar.", "O download acabou."])
        #expect(s?.messages.last?.runID == RunID("r2"))
        #expect(s?.draft == "rascunho")
        #expect(s?.promptHistory == ["baixe e me avise"])
        #expect(notices.kinds == [.completed, .completed])
    }

    @Test func approvalAndCancelReachTheAgent() async {
        let (c, id, _) = make()
        await userTurn(c, id)
        runtime.startOwnTurn(id, runID: RunID("r2"))
        let approval = ApprovalRequest(id: "a1", runID: RunID("r2"), summary: "Executar", detail: nil)
        runtime.emit(.approvalRequested(approval))
        await until { c.session(id)?.status == .awaitingAction }
        await c.respond(id, approval: approval, decision: .approve)
        #expect(runtime.approvalDecisions["a1"] == .approve)
        await c.cancel(id)
        #expect(runtime.cancelled == [RunID("r2")])
        runtime.emit(.cancelled)
        await until { !c.isRunning(id) }
        #expect(c.session(id)?.status == .paused)
    }

    @Test func messageSentDuringTheTurnWaitsInTheQueue() async {
        let (c, id, _) = make()
        await userTurn(c, id)
        runtime.startOwnTurn(id, runID: RunID("r2"))
        await until { c.isRunning(id) }
        c.updateDraft(id, "e agora?")
        #expect(c.submit(id))
        #expect(c.session(id)?.queuedMessages.count == 1)
        runtime.emit(.completed)
        await runtime.waitForRequests(2)
        #expect(runtime.requests.last?.text == "e agora?")
        runtime.emit(.completed)
        await until { !c.isRunning(id) }
    }

    @Test func waitingKeepsTheSessionWorkingAndTheComposerFree() async {
        let (c, id, notices) = make()
        await userTurn(c, id, leaving: [task])
        #expect(c.session(id)?.isAwaitingBackground == true)
        #expect(c.session(id)?.status == .completed)
        #expect(notices.kinds.isEmpty)
        c.updateDraft(id, "outra coisa")
        #expect(c.canSend(id))
        #expect(c.pendingSubmitAction(id) == nil)
        #expect(c.submit(id))
        await runtime.waitForRequests(2)
        runtime.emit(.completed)
        await c.waitUntilIdle(id)
        #expect(c.session(id)?.isAwaitingBackground == true)
    }

    /// O usuário recebe um aviso só, depois da resposta final, e a sessão não pisca entre as seções.
    @Test func theNoticeComesOnceAfterTheAgentResumes() async {
        let (c, id, notices) = make(grace: .seconds(30))
        await userTurn(c, id, leaving: [task])
        runtime.changeBackgroundTasks(id, [])
        await until { c.session(id)?.backgroundWork?.tasks.isEmpty == true }
        #expect(c.session(id)?.isAwaitingBackground == true)
        runtime.startOwnTurn(id, runID: RunID("r2"))
        await until { c.session(id)?.status == .running }
        #expect(c.session(id)?.backgroundWork == nil)
        #expect(notices.kinds.isEmpty)
        runtime.emit(.messageCompleted("Acabou."))
        runtime.emit(.completed)
        await until { !c.isRunning(id) }
        #expect(notices.kinds == [.completed])
    }

    @Test func workThatEndsWithoutAnAnswerStillConcludes() async {
        let (c, id, notices) = make()
        await userTurn(c, id, leaving: [task])
        runtime.changeBackgroundTasks(id, [])
        await until { c.session(id)?.backgroundWork == nil }
        #expect(notices.kinds == [.completed])
        #expect(c.session(id)?.isAwaitingBackground == false)
    }

    @Test func stoppingEndsTheBackgroundWork() async {
        let (c, id, notices) = make()
        await userTurn(c, id, leaving: [task, BackgroundTask(id: "t2", title: "Servidor", startedAt: task.startedAt)])
        await c.cancel(id)
        #expect(runtime.stoppedBackground == [id])
        #expect(c.session(id)?.backgroundWork == nil)
        // As tarefas param uma a uma: a lista parcial não traz a espera de volta.
        runtime.changeBackgroundTasks(id, [task])
        runtime.changeBackgroundTasks(id, [])
        try? await Task.sleep(for: .milliseconds(80))
        #expect(c.session(id)?.backgroundWork == nil)
        #expect(notices.kinds.isEmpty)
    }

    @Test func theGoalFollowsTheAgentBetweenTurns() async {
        let (c, id, _) = make()
        await userTurn(c, id)
        let goal = SessionGoal(objective: "testes passam", status: .paused)
        runtime.changeGoal(id, goal)
        await until { c.session(id)?.goal == goal }
    }

    /// A mensagem que esperou um turno do agente é aceita duas vezes: na espera e no turno dela.
    @Test func aSecondAcceptanceOnlyChangesTheRun() async {
        let (c, id, _) = make()
        c.updateDraft(id, "olá")
        #expect(c.send(id))
        await runtime.waitForRequests(1)
        runtime.emit(.accepted(runID: RunID("r1"), providerSessionRef: "ref"))
        runtime.emit(.accepted(runID: RunID("r2"), providerSessionRef: "ref"))
        await until { c.session(id)?.activeRunID == RunID("r2") }
        #expect(c.session(id)?.promptHistory == ["olá"])
        runtime.emit(.completed)
        await c.waitUntilIdle(id)
    }

    @Test func signalsOfAnotherSessionOrAgentAreIgnored() async {
        let (c, id, _) = make()
        await userTurn(c, id)
        runtime.changeBackgroundTasks(SessionID(), [task])
        runtime.startOwnTurn(SessionID(), runID: RunID("x"))
        _ = c.setSelection(id, AgentSelection(providerID: ConnectorID("outro"), modelID: "z"))
        runtime.changeBackgroundTasks(id, [task])
        runtime.startOwnTurn(id, runID: RunID("y"))
        try? await Task.sleep(for: .milliseconds(60))
        #expect(!c.isRunning(id))
        #expect(c.session(id)?.backgroundWork == nil)
    }

    /// O conector entregou os eventos à execução do usuário e fechou este turno vazio.
    @Test func turnMergedIntoTheUserRunLeavesNoTrace() async {
        let (c, id, notices) = make()
        await userTurn(c, id)
        runtime.startOwnTurn(id, runID: nil)
        runtime.finishOwnTurn()
        try? await Task.sleep(for: .milliseconds(60))
        #expect(c.session(id)?.status == .completed)
        #expect(notices.kinds == [.completed])
    }
}
