import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Fase 3: comandos da sessão")
struct SessionCommandsTests {
    let claude = ConnectorID("claude-code")

    func make(_ caps: AgentRuntimeCapabilities = AgentRuntimeCapabilities(steer: true, queue: true, commands: true, compact: true,
                                                                         goal: true, fork: true))
        -> (SessionsController, FakeAgentRuntime, SessionID) {
        let runtime = FakeAgentRuntime(providerID: claude)
        runtime.capabilities = caps
        let controller = SessionsController(runtimeResolver: { $0 == runtime.providerID ? runtime : nil })
        let id = controller.createSession(project: "P", workingDirectory: "/tmp/p")
        controller.setSelection(id, AgentSelection(providerID: claude, modelID: "sonnet"))
        return (controller, runtime, id)
    }

    /// Faz um turno completo com resposta do agente.
    func completeTurn(_ c: SessionsController, _ r: FakeAgentRuntime, _ id: SessionID, text: String, reply: String) async {
        let before = r.requests.count
        c.updateDraft(id, text)
        #expect(c.submit(id))
        await r.waitForRequests(before + 1)
        r.emit(.accepted(runID: RunID("r\(r.requests.count)"), providerSessionRef: "ref-1"))
        r.emit(.messageCompleted(reply))
        r.emit(.completed)
        await c.waitUntilIdle(id)
    }

    func run(_ c: SessionsController, _ id: SessionID, _ text: String) {
        c.updateDraft(id, text)
        #expect(c.submit(id))
    }

    // MARK: /clear

    @Test func clearStartsANewProviderSessionWithADivider() async {
        let (c, r, id) = make()
        await completeTurn(c, r, id, text: "oi", reply: "olá")
        #expect(c.session(id)?.providerSessionRef == "ref-1")
        run(c, id, "/clear")
        let s = try! #require(c.session(id))
        #expect(s.providerSessionRef == nil)
        #expect(s.contextUsage == nil)
        #expect(s.messages.last?.marker == .newProviderSession)
        #expect(s.messages.last?.text == "Nova sessão")
        #expect(s.draft.isEmpty)
        // Nenhum turno foi enviado ao agente.
        #expect(r.requests.count == 1)

        await completeTurn(c, r, id, text: "de novo", reply: "ok")
        #expect(r.requests.last?.providerSessionRef == nil)
    }

    // MARK: /fork

    @Test func forkCopiesTheHistoryUpToTheLastCompletedReply() async {
        let (c, r, id) = make()
        await completeTurn(c, r, id, text: "primeira", reply: "resposta 1")
        // Um segundo turno que falha não entra na cópia.
        c.updateDraft(id, "segunda")
        #expect(c.submit(id))
        await r.waitForRequests(2)
        r.emit(.failed(NormalizedError(code: "x", message: "falhou")))
        await c.waitUntilIdle(id)

        run(c, id, "/fork")
        let forkID = try! #require(c.selectedSessionID)
        #expect(forkID != id)
        let fork = try! #require(c.session(forkID))
        #expect(fork.messages.map(\.text) == ["primeira", "resposta 1"])
        #expect(fork.title.hasSuffix("(cópia)"))
        #expect(fork.project == "P")
        #expect(fork.workingDirectory == "/tmp/p")
        #expect(fork.providerSessionRef == nil)
        #expect(fork.forkSourceRef == "ref-1")

        // O primeiro turno da cópia pede ao agente para bifurcar a sessão de origem.
        await completeTurn(c, r, forkID, text: "seguindo", reply: "ok")
        #expect(r.requests.last?.forkFromRef == "ref-1")
        #expect(r.requests.last?.providerSessionRef == nil)
        #expect(c.session(forkID)?.forkSourceRef == nil)
        // A original continua intacta.
        #expect(c.session(id)?.messages.contains { $0.text == "segunda" } == true)
    }

    @Test func forkWithoutProviderSupportWarnsThatTheAgentStartsFresh() async {
        let (c, r, id) = make(AgentRuntimeCapabilities(commands: true))
        await completeTurn(c, r, id, text: "primeira", reply: "resposta 1")
        run(c, id, "/fork")
        let fork = try! #require(c.selectedSession)
        #expect(fork.forkSourceRef == nil)
        #expect(fork.messages.last?.role == .system)
        #expect(fork.messages.last?.text.contains("sem o histórico") == true)
    }

    @Test func forkWithoutAnyReplyExplainsWhy() {
        let (c, _, id) = make()
        run(c, id, "/fork")
        #expect(c.selectedSessionID == id)
        #expect(c.session(id)?.messages.last?.text.contains("Ainda não há resposta") == true)
    }

    // MARK: /context e /model

    @Test func contextShowsTheLastReportedUsage() async {
        let (c, r, id) = make()
        c.updateDraft(id, "oi")
        #expect(c.submit(id))
        await r.waitForRequests(1)
        r.emit(.accepted(runID: RunID("r1"), providerSessionRef: "ref-1"))
        r.emit(.usageUpdated(TokenUsage(inputTokens: 100, outputTokens: 10, contextTokens: 50_000, contextWindow: 200_000)))
        r.emit(.completed)
        await c.waitUntilIdle(id)
        run(c, id, "/context")
        #expect(c.session(id)?.messages.last?.text.contains("50 mil de 200 mil tokens (25%)") == true)
    }

    @Test func contextWithoutUsageSaysSo() {
        let (c, _, id) = make()
        run(c, id, "/context")
        #expect(c.session(id)?.messages.last?.text.contains("ainda não informou") == true)
    }

    @Test func modelOpensThePickerThroughTheUICallback() {
        let (c, r, id) = make()
        var actions: [(SessionID, CommandUIAction)] = []
        c.onCommandUI = { sid, action in actions.append((sid, action)) }
        run(c, id, "/model")
        #expect(actions.count == 1)
        #expect(actions.first?.0 == id)
        #expect(actions.first?.1 == .openModelPicker)
        #expect(r.requests.isEmpty)
        #expect(c.session(id)?.draft.isEmpty == true)
    }

    // MARK: /compact

    @Test func compactRunsATurnWithTheCompactCommand() async {
        let (c, r, id) = make()
        run(c, id, "/compact")
        await r.waitForRequests(1)
        #expect(r.requests[0].command == .compact)
        #expect(r.requests[0].text == "/compact")
    }

    @Test func compactUnsupportedExplainsAndSendsNothing() {
        let (c, r, id) = make(AgentRuntimeCapabilities(commands: true))
        run(c, id, "/compact")
        #expect(r.requests.isEmpty)
        #expect(c.session(id)?.messages.last?.text.contains("não oferece compactação") == true)
    }

    // MARK: Comandos esperam o fim do turno

    @Test func commandsDuringATurnAreQueuedNeverSteered() async {
        let (c, r, id) = make()
        c.sendWhileRunning = .steer
        c.updateDraft(id, "trabalhe")
        #expect(c.submit(id))
        await r.waitForRequests(1)
        r.emit(.accepted(runID: RunID("r1"), providerSessionRef: "ref-1"))
        await c.waitForStatus(id, .running)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(c.pendingSubmitAction(id) == .steer)

        run(c, id, "/compact")
        #expect(r.steers.isEmpty)
        #expect(c.session(id)?.queuedMessages.map(\.text) == ["/compact"])

        r.emit(.completed)
        await r.waitForRequests(2)
        #expect(r.requests[1].command == .compact)
    }

    @Test func queuedClearRunsLocallyWhenTheTurnEnds() async {
        let (c, r, id) = make()
        c.updateDraft(id, "trabalhe")
        #expect(c.submit(id))
        await r.waitForRequests(1)
        r.emit(.accepted(runID: RunID("r1"), providerSessionRef: "ref-1"))
        await c.waitForStatus(id, .running)
        run(c, id, "/clear")
        r.emit(.completed)
        await c.waitUntilIdle(id)
        for _ in 0..<100 where c.session(id)?.providerSessionRef != nil { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(c.session(id)?.providerSessionRef == nil)
        #expect(c.session(id)?.messages.last?.marker == .newProviderSession)
        #expect(c.session(id)?.queuedMessages.isEmpty == true)
    }

    // MARK: /goal

    @Test func goalSetRunsANativeGoalTurnAndTracksTheGoal() async {
        let (c, r, id) = make()
        run(c, id, "/goal todos os testes passam")
        await r.waitForRequests(1)
        #expect(r.requests[0].command == .goal(.set("todos os testes passam")))
        #expect(c.session(id)?.goal == SessionGoal(objective: "todos os testes passam", status: .active))
        r.emit(.accepted(runID: RunID("r1"), providerSessionRef: "ref-1"))
        r.emit(.goalUpdated(SessionGoal(objective: "todos os testes passam", status: .complete)))
        r.emit(.completed)
        await c.waitUntilIdle(id)
        #expect(c.session(id)?.goal?.status == .complete)
    }

    @Test func goalClearRemovesTheGoal() async {
        let (c, r, id) = make()
        run(c, id, "/goal terminar")
        await r.waitForRequests(1)
        r.emit(.accepted(runID: RunID("r1"), providerSessionRef: "ref-1"))
        r.emit(.completed)
        await c.waitUntilIdle(id)
        run(c, id, "/goal clear")
        await r.waitForRequests(2)
        #expect(r.requests[1].command == .goal(.clear))
        #expect(c.session(id)?.goal == nil)
    }

    @Test func goalShowIsLocal() {
        let (c, r, id) = make()
        run(c, id, "/goal")
        #expect(r.requests.isEmpty)
        #expect(c.session(id)?.messages.last?.text.contains("Nenhum objetivo") == true)
    }

    @Test func goalPauseNeedsProviderSupport() {
        let (c, r, id) = make()
        run(c, id, "/goal pause")
        #expect(r.requests.isEmpty)
        #expect(c.session(id)?.messages.last?.text.contains("pausar") == true)
    }

    @Test func goalUnsupportedIsUnavailableWithExplanation() {
        let (c, r, id) = make(AgentRuntimeCapabilities(commands: true))
        run(c, id, "/goal x")
        #expect(r.requests.isEmpty)
        #expect(c.session(id)?.messages.last?.text.contains("não oferece objetivos") == true)
        #expect(!c.supports(.goal, provider: claude))
    }

    // MARK: /restart

    @Test func restartAsksTheRuntimeToReopenTheProviderSession() async {
        let (c, r, id) = make()
        await completeTurn(c, r, id, text: "oi", reply: "olá")
        run(c, id, "/restart")
        await r.waitForRestarts(1)
        #expect(r.restarts.first?.sessionID == id)
        #expect(r.restarts.first?.providerSessionRef == "ref-1")
        #expect(c.session(id)?.providerSessionRef == "ref-1")
        #expect(c.session(id)?.messages.last?.text.contains("reiniciada") == true)
    }

    @Test func restartActionIsBlockedWhileTheAgentWorks() async {
        let (c, r, id) = make()
        c.updateDraft(id, "trabalhe")
        #expect(c.submit(id))
        await r.waitForRequests(1)
        #expect(!c.canRestartAgentSession(id))
        #expect(!c.restartAgentSession(id))
    }

    // MARK: Comandos do provedor

    @Test func providerCommandsGoToTheAgentAsText() async {
        let (c, r, id) = make()
        run(c, id, "/review o diff")
        await r.waitForRequests(1)
        #expect(r.requests[0].text == "/review o diff")
        #expect(r.requests[0].command == nil)
    }

    @Test func providerCommandListComesFromTheRuntimeInfo() async {
        let (c, r, id) = make()
        c.updateDraft(id, "oi")
        #expect(c.submit(id))
        await r.waitForRequests(1)
        r.emit(.accepted(runID: RunID("r1"), providerSessionRef: "ref-1"))
        r.emit(.sessionInfo(RuntimeSessionInfo(commands: ["review", "compact"], skills: ["revisar"])))
        r.emit(.completed)
        await c.waitUntilIdle(id)
        let names = c.commandSuggestions(id, query: "").map(\.name)
        #expect(names.contains("review"))
        #expect(names.filter { $0 == "compact" }.count == 1)
    }
}
