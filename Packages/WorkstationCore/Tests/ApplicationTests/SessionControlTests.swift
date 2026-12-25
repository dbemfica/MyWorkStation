import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Fase 2: permissões, fila e steer")
struct SessionControlTests {
    let codex = ConnectorID("codex")

    func make(_ caps: AgentRuntimeCapabilities = AgentRuntimeCapabilities(steer: true, queue: true, permissionModes: [.auto, .fullAccess]))
        -> (SessionsController, FakeAgentRuntime, SessionID) {
        let runtime = FakeAgentRuntime(providerID: codex)
        runtime.capabilities = caps
        let controller = SessionsController(runtimeResolver: { $0 == runtime.providerID ? runtime : nil })
        let id = controller.createSession(project: "P")
        controller.setSelection(id, AgentSelection(providerID: codex, modelID: "gpt"))
        return (controller, runtime, id)
    }

    /// Envia e deixa o turno aceito e em andamento.
    func startRunning(_ c: SessionsController, _ r: FakeAgentRuntime, _ id: SessionID, text: String = "Primeira") async {
        c.updateDraft(id, text)
        #expect(c.submit(id))
        await r.waitForRequests(r.requests.count + 1)
        r.emit(.accepted(runID: RunID("r\(r.requests.count)"), providerSessionRef: "t1"))
        await c.waitForStatus(id, .running)
        try? await Task.sleep(for: .milliseconds(20))
    }

    // MARK: Permissões

    @Test func newSessionsUseTheDefaultPermissionMode() {
        let (c, _, _) = make()
        c.defaultPermissionMode = .auto
        let id = c.createSession(project: "Q")
        #expect(c.session(id)?.permissionMode == .auto)
    }

    @Test func requestCarriesThePermissionModeOfTheSession() async {
        let (c, r, id) = make()
        c.setPermissionMode(id, .fullAccess)
        c.updateDraft(id, "x")
        #expect(c.submit(id))
        await r.waitForRequests(1)
        #expect(r.requests[0].permissionMode == .fullAccess)
    }

    @Test func unsupportedModeFallsBackToSupervisedWithNotice() async {
        let (c, r, id) = make()
        c.setPermissionMode(id, .acceptEdits)
        c.updateDraft(id, "x")
        #expect(c.submit(id))
        await r.waitForRequests(1)
        #expect(r.requests[0].permissionMode == .supervised)
        #expect(c.session(id)?.messages.contains { $0.role == .system && $0.text.contains("Aceitar edições") } == true)
    }

    @Test func runningTurnKeepsTheModeItStartedWith() async {
        let (c, r, id) = make()
        await startRunning(c, r, id)
        c.setPermissionMode(id, .fullAccess)
        #expect(c.session(id)?.permissionMode == .fullAccess)
        #expect(r.requests[0].permissionMode == .supervised)
    }

    @Test func cyclingVisitsOnlySupportedModes() {
        let (c, _, id) = make()
        #expect(c.cyclePermissionMode(id) == .auto)
        #expect(c.cyclePermissionMode(id) == .fullAccess)
        #expect(c.cyclePermissionMode(id) == .supervised)
    }

    @Test func preferencesDefaultToSupervisedAndQueue() throws {
        let prefs = try JSONDecoder().decode(Preferences.self, from: Data("{}".utf8))
        #expect(prefs.defaultPermissionMode == .supervised)
        #expect(prefs.sendWhileRunning == .queue)
    }

    // MARK: Fila

    @Test func sendingWhileRunningQueuesAndPreservesOrder() async {
        let (c, r, id) = make()
        await startRunning(c, r, id)
        c.updateDraft(id, "Segunda")
        #expect(c.submit(id))
        c.updateDraft(id, "Terceira")
        #expect(c.submit(id))
        #expect(c.session(id)?.queuedMessages.map(\.text) == ["Segunda", "Terceira"])
        #expect(c.session(id)?.draft == "")
        #expect(r.requests.count == 1)

        r.emit(.completed)
        await r.waitForRequests(2)
        #expect(r.requests[1].text == "Segunda")
        #expect(c.session(id)?.queuedMessages.map(\.text) == ["Terceira"])
    }

    @Test func failedTurnKeepsTheQueue() async {
        let (c, r, id) = make()
        await startRunning(c, r, id)
        c.updateDraft(id, "Segunda")
        #expect(c.submit(id))
        r.emit(.failed(NormalizedError(code: "x", message: "caiu")))
        await c.waitUntilIdle(id)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(r.requests.count == 1)
        #expect(c.session(id)?.queuedMessages.count == 1)
    }

    @Test func editingTheLastQueuedMovesItBackToTheDraft() async {
        let (c, r, id) = make()
        await startRunning(c, r, id)
        c.updateDraft(id, "Segunda")
        #expect(c.submit(id))
        #expect(c.editLastQueued(id))
        #expect(c.session(id)?.draft == "Segunda")
        #expect(c.session(id)?.queuedMessages.isEmpty == true)
        #expect(c.editLastQueued(id) == false)
    }

    @Test func queuedMessagesSurviveEncoding() throws {
        var s = AgentSession(title: "A", project: "P", selection: AgentSelection(providerID: codex, modelID: "m"))
        s.queuedMessages = [QueuedMessage(text: "depois")]
        s.permissionMode = .auto
        let back = try JSONDecoder().decode(AgentSession.self, from: JSONEncoder().encode(s))
        #expect(back.queuedMessages.map(\.text) == ["depois"])
        #expect(back.permissionMode == .auto)
    }

    // MARK: Steer

    @Test func steerPreferenceInjectsIntoTheRunningTurn() async {
        let (c, r, id) = make()
        c.sendWhileRunning = .steer
        await startRunning(c, r, id)
        r.emit(.textDelta("Trabalhando"))
        try? await Task.sleep(for: .milliseconds(20))
        c.updateDraft(id, "Inclua testes")
        #expect(c.submit(id))
        await r.waitForSteers(1)
        #expect(r.steers.first?.text == "Inclua testes")
        #expect(r.steers.first?.runID == RunID("r1"))
        r.emit(.textDelta("Ok, com testes"))
        r.emit(.completed)
        await c.waitUntilIdle(id)
        let texts = c.session(id)!.messages.map { "\($0.role.rawValue):\($0.text)" }
        #expect(texts == ["user:Primeira", "agent:Trabalhando", "user:Inclua testes", "agent:Ok, com testes"])
    }

    @Test func alternateActionDoesTheOppositeOfThePreference() async {
        let (c, r, id) = make()
        await startRunning(c, r, id)
        c.updateDraft(id, "Agora")
        #expect(c.submit(id, alternate: true))
        await r.waitForSteers(1)
        #expect(r.steers.count == 1)
        #expect(c.session(id)?.queuedMessages.isEmpty == true)
    }

    @Test func withoutSteerSupportTheMessageIsQueued() async {
        let (c, r, id) = make(AgentRuntimeCapabilities(queue: true))
        c.sendWhileRunning = .steer
        await startRunning(c, r, id)
        c.updateDraft(id, "Agora")
        #expect(c.submit(id))
        #expect(c.session(id)?.queuedMessages.map(\.text) == ["Agora"])
        #expect(r.steers.isEmpty)
    }

    @Test func sendFirstQueuedNowSteersIt() async {
        let (c, r, id) = make()
        await startRunning(c, r, id)
        c.updateDraft(id, "Na fila")
        #expect(c.submit(id))
        #expect(c.sendFirstQueuedNow(id))
        await r.waitForSteers(1)
        #expect(r.steers.first?.text == "Na fila")
        #expect(c.session(id)?.queuedMessages.isEmpty == true)
    }

    @Test func failedSteerGoesBackToTheQueue() async {
        let (c, r, id) = make()
        r.steerError = NormalizedError(code: "steer", message: "O turno já terminou.")
        await startRunning(c, r, id)
        c.updateDraft(id, "Agora")
        #expect(c.submit(id, alternate: true))
        for _ in 0..<100 where c.session(id)?.queuedMessages.isEmpty == true { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(c.session(id)?.queuedMessages.map(\.text) == ["Agora"])
        #expect(c.session(id)?.messages.contains { $0.role == .user && $0.text == "Agora" } == false)
    }

    // MARK: Responder recusando

    @Test func typingWithPendingApprovalDeclinesAndSendsGuidance() async {
        let (c, r, id) = make()
        await startRunning(c, r, id)
        let approval = ApprovalRequest(id: "a1", runID: RunID("r1"), summary: "Executar `rm -rf build`", detail: nil)
        r.emit(.approvalRequested(approval))
        await c.waitForStatus(id, .awaitingAction)
        c.updateDraft(id, "Não apague, rode só o clean")
        #expect(c.canSubmit(id))
        #expect(c.submit(id))
        await r.waitForSteers(1)
        #expect(r.approvalDecisions["a1"] == .decline)
        #expect(r.steers.first?.text == "Não apague, rode só o clean")
        #expect(c.session(id)?.pendingApprovals.isEmpty == true)
    }
}
