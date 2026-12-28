import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Sessões, compositor e envio")
struct SessionsControllerTests {
    let codex = ConnectorID("codex")

    func makeController(runtime: FakeAgentRuntime) -> SessionsController {
        let controller = SessionsController(runtimeResolver: { id in id == runtime.providerID ? runtime : nil })
        controller.catalog = [
            ModelDescriptor(id: "gpt-5.5", providerID: codex, displayName: "GPT-5.5", vendor: "OpenAI",
                            efforts: ["low", "medium", "high"], defaultEffort: "medium", speeds: []),
            ModelDescriptor(id: "gpt-mini", providerID: codex, displayName: "GPT Mini", vendor: "OpenAI",
                            efforts: [], defaultEffort: nil, speeds: []),
        ]
        return controller
    }

    @Test func draftsAreIsolatedPerSession() {
        let controller = makeController(runtime: FakeAgentRuntime(providerID: codex))
        let a = controller.createSession(project: "Portal")
        let b = controller.createSession(project: "Cliente")
        controller.updateDraft(a, "rascunho A")
        controller.updateDraft(b, "rascunho B")
        #expect(controller.session(a)?.draft == "rascunho A")
        #expect(controller.session(b)?.draft == "rascunho B")
        #expect(a != b)
    }

    @Test func switchingProviderDropsProviderSessionRef() async {
        let simulated = FakeAgentRuntime(providerID: ConnectorID("simulated"))
        let controller = SessionsController(runtimeResolver: { id in id == simulated.providerID ? simulated : nil })
        let a = controller.createSession(project: "Portal")
        controller.setSelection(a, AgentSelection(providerID: simulated.providerID, modelID: "rapido"))
        controller.updateDraft(a, "Oi")
        #expect(controller.send(a))
        await simulated.waitForRequests(1)
        simulated.emit(.accepted(runID: RunID("r1"), providerSessionRef: "sim-\(a)"))
        simulated.emit(.completed)
        await controller.waitUntilIdle(a)
        #expect(controller.session(a)?.providerSessionRef == "sim-\(a)")

        controller.setSelection(a, AgentSelection(providerID: codex, modelID: "gpt-5.5"))
        #expect(controller.session(a)?.providerSessionRef == nil)
    }

    @Test func blankDraftCannotBeSent() async {
        let controller = makeController(runtime: FakeAgentRuntime(providerID: codex))
        let a = controller.createSession(project: "Portal")
        controller.updateDraft(a, "   \n ")
        #expect(controller.canSend(a) == false)
    }

    @Test func sendBlocksDuplicateWhilePendingAndClearsDraftOnAcceptance() async {
        let runtime = FakeAgentRuntime(providerID: codex)
        let controller = makeController(runtime: runtime)
        let a = controller.createSession(project: "Portal")
        controller.setSelection(a, AgentSelection(providerID: codex, modelID: "gpt-5.5", effort: "high"))
        controller.updateDraft(a, "Revise o item")
        let first = controller.send(a)
        #expect(first)
        #expect(controller.send(a) == false)
        await runtime.waitForRequests(1)
        runtime.emit(.accepted(runID: RunID("r1"), providerSessionRef: "t1"))
        runtime.emit(.textDelta("Encontrei "))
        runtime.emit(.textDelta("o PR."))
        runtime.emit(.completed)
        await controller.waitUntilIdle(a)
        let session = controller.session(a)!
        #expect(session.draft == "")
        #expect(session.messages.map(\.role) == [.user, .agent])
        #expect(session.messages.last?.text == "Encontrei o PR.")
        #expect(session.messages.last?.selection?.modelID == "gpt-5.5")
        #expect(session.status == .completed)
        #expect(session.providerSessionRef == "t1")
        #expect(runtime.requests.count == 1)
    }

    @Test func sendEmptiesFieldAtOnceAndKeepsTextInTheTurnUntilAccepted() async {
        // O campo esvazia no mesmo instante em que a mensagem entra na conversa, sem esperar o runtime.
        let runtime = FakeAgentRuntime(providerID: codex)
        let controller = makeController(runtime: runtime)
        let a = controller.createSession(project: "Portal")
        controller.setSelection(a, AgentSelection(providerID: codex, modelID: "gpt-5.5", effort: "high"))
        controller.updateDraft(a, "Revise o item")
        #expect(controller.send(a))
        #expect(controller.session(a)?.draft == "")
        #expect(controller.session(a)?.messages.last?.text == "Revise o item")
        await runtime.waitForRequests(1)
        #expect(runtime.requests.first?.text == "Revise o item")
        runtime.emit(.accepted(runID: RunID("r1"), providerSessionRef: "t1"))
        runtime.emit(.completed)
        await controller.waitUntilIdle(a)
        #expect(controller.session(a)?.draft == "")
    }

    @Test func failureBeforeAcceptancePreservesDraftAndShowsError() async {
        let runtime = FakeAgentRuntime(providerID: codex)
        let controller = makeController(runtime: runtime)
        let a = controller.createSession(project: "Portal")
        controller.updateDraft(a, "Tarefa importante")
        _ = controller.send(a)
        await runtime.waitForRequests(1)
        runtime.emit(.failed(NormalizedError(code: "offline", message: "Sem conexão", recovery: "Tente novamente")))
        await controller.waitUntilIdle(a)
        let session = controller.session(a)!
        #expect(session.draft == "Tarefa importante")
        #expect(session.status == .failed)
        #expect(session.lastError?.code == "offline")
        #expect(controller.canSend(a))
    }

    @Test func runStaysBoundToOriginalSessionAndSelection() async {
        let runtime = FakeAgentRuntime(providerID: codex)
        let controller = makeController(runtime: runtime)
        let a = controller.createSession(project: "Portal")
        let b = controller.createSession(project: "Cliente")
        controller.selectedSessionID = a
        controller.updateDraft(a, "Em A")
        _ = controller.send(a)
        await runtime.waitForRequests(1)
        controller.selectedSessionID = b
        controller.setSelection(a, AgentSelection(providerID: codex, modelID: "gpt-mini"))
        runtime.emit(.accepted(runID: RunID("r1"), providerSessionRef: nil))
        runtime.emit(.messageCompleted("Resposta para A"))
        runtime.emit(.completed)
        await controller.waitUntilIdle(a)
        #expect(controller.session(b)!.messages.isEmpty)
        #expect(controller.session(a)!.messages.last?.text == "Resposta para A")
        #expect(controller.session(a)!.messages.last?.selection?.modelID == "gpt-5.5")
        #expect(controller.session(a)!.selection.modelID == "gpt-mini")
        #expect(runtime.requests.first?.selection.modelID == "gpt-5.5")
    }

    @Test func changingModelNormalizesOptions() {
        let controller = makeController(runtime: FakeAgentRuntime(providerID: codex))
        let a = controller.createSession(project: "Portal")
        controller.setSelection(a, AgentSelection(providerID: codex, modelID: "gpt-5.5", effort: "high"))
        let adjustments = controller.setSelection(a, AgentSelection(providerID: codex, modelID: "gpt-mini", effort: "high"))
        #expect(controller.session(a)!.selection.effort == nil)
        #expect(adjustments == [.effortRemoved("high")])
    }

    @Test func sendingWithoutAvailableAgentKeepsDraftAndExplains() {
        let controller = SessionsController(runtimeResolver: { _ in nil })
        let a = controller.createSession(project: "Portal")
        controller.updateDraft(a, "Algo")
        #expect(controller.send(a) == false)
        #expect(controller.session(a)!.draft == "Algo")
        #expect(controller.session(a)!.lastError?.code == "agent-unavailable")
    }

    @Test func cancelMarksRunCancelledAndKeepsSessionUsable() async {
        let runtime = FakeAgentRuntime(providerID: codex)
        let controller = makeController(runtime: runtime)
        let a = controller.createSession(project: "Portal")
        controller.updateDraft(a, "Longa")
        _ = controller.send(a)
        await runtime.waitForRequests(1)
        runtime.emit(.accepted(runID: RunID("r9"), providerSessionRef: nil))
        await controller.waitForStatus(a, .running)
        await controller.cancel(a)
        runtime.emit(.cancelled)
        await controller.waitUntilIdle(a)
        #expect(runtime.cancelled == [RunID("r9")])
        #expect(controller.session(a)!.status == .paused)
    }

    @Test func approvalRequestMovesToAwaitingActionAndRespondForwards() async {
        let runtime = FakeAgentRuntime(providerID: codex)
        let controller = makeController(runtime: runtime)
        let a = controller.createSession(project: "Portal")
        controller.updateDraft(a, "Rodar testes")
        _ = controller.send(a)
        await runtime.waitForRequests(1)
        runtime.emit(.accepted(runID: RunID("r2"), providerSessionRef: nil))
        let approval = ApprovalRequest(id: "ap1", runID: RunID("r2"), summary: "Executar `swift test`", detail: nil)
        runtime.emit(.approvalRequested(approval))
        await controller.waitForStatus(a, .awaitingAction)
        #expect(controller.session(a)!.pendingApprovals == [approval])
        await controller.respond(a, approval: approval, decision: .approve)
        #expect(runtime.approvalDecisions == ["ap1": .approve])
        #expect(controller.session(a)!.pendingApprovals.isEmpty)
        runtime.emit(.completed)
        await controller.waitUntilIdle(a)
    }

    @Test func subagentsAreTrackedUnderMainSession() async {
        let runtime = FakeAgentRuntime(providerID: codex)
        let controller = makeController(runtime: runtime)
        let a = controller.createSession(project: "Portal")
        controller.updateDraft(a, "Paralelo")
        _ = controller.send(a)
        await runtime.waitForRequests(1)
        runtime.emit(.accepted(runID: RunID("r3"), providerSessionRef: nil))
        runtime.emit(.subagent(SubagentInfo(id: "s1", title: "Ler testes", status: .running)))
        runtime.emit(.subagent(SubagentInfo(id: "s1", title: "Ler testes", status: .completed)))
        runtime.emit(.completed)
        await controller.waitUntilIdle(a)
        #expect(controller.session(a)!.subagents == [SubagentInfo(id: "s1", title: "Ler testes", status: .completed)])
    }

    @Test func historyRecordsSentPrompts() async {
        let runtime = FakeAgentRuntime(providerID: codex)
        let controller = makeController(runtime: runtime)
        let a = controller.createSession(project: "Portal")
        controller.updateDraft(a, "Primeira")
        _ = controller.send(a)
        await runtime.waitForRequests(1)
        runtime.emit(.accepted(runID: RunID("r"), providerSessionRef: nil))
        runtime.emit(.completed)
        await controller.waitUntilIdle(a)
        #expect(controller.session(a)!.promptHistory == ["Primeira"])
    }

    @Test func favoritesDoNotChangeSelection() {
        let controller = makeController(runtime: FakeAgentRuntime(providerID: codex))
        let a = controller.createSession(project: "Portal")
        controller.setSelection(a, AgentSelection(providerID: codex, modelID: "gpt-5.5"))
        controller.toggleFavorite("gpt-mini")
        #expect(controller.favorites == ["gpt-mini"])
        #expect(controller.session(a)!.selection.modelID == "gpt-5.5")
        controller.toggleFavorite("gpt-mini")
        #expect(controller.favorites.isEmpty)
    }

    @Test func removingContextUpdatesNextSend() async {
        let runtime = FakeAgentRuntime(providerID: codex)
        let controller = makeController(runtime: runtime)
        let a = controller.createSession(project: "Portal")
        let item = ContextItem(kind: .repository, source: ConnectorID("github"), title: "GitHub · app", externalID: "o/app", scope: nil)
        controller.addContext(a, item)
        controller.removeContext(a, item.id)
        controller.updateDraft(a, "Sem contexto")
        _ = controller.send(a)
        await runtime.waitForRequests(1)
        #expect(runtime.requests.first?.context.isEmpty == true)
        runtime.emit(.failed(NormalizedError(code: "x", message: "x")))
        await controller.waitUntilIdle(a)
    }
}
