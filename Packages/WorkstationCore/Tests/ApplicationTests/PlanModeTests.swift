import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Modo de planejamento")
struct PlanModeTests {
    let claude = ConnectorID("claude-code")
    let basic = ConnectorID("basico")

    func make(planMode: Bool = true) -> (SessionsController, FakeAgentRuntime, SessionID) {
        let runtime = FakeAgentRuntime(providerID: claude), other = FakeAgentRuntime(providerID: basic)
        runtime.capabilities = AgentRuntimeCapabilities(steer: true, queue: true, commands: true, compact: true,
                                                        permissionModes: [.acceptEdits], fork: true, planMode: planMode)
        let controller = SessionsController(runtimeResolver: { id in [runtime, other].first { $0.providerID == id } })
        let id = controller.createSession(project: "P", workingDirectory: "/tmp/p")
        controller.setSelection(id, AgentSelection(providerID: claude, modelID: "sonnet"))
        return (controller, runtime, id)
    }

    func run(_ c: SessionsController, _ id: SessionID, _ text: String) {
        c.updateDraft(id, text)
        #expect(c.submit(id))
    }

    /// Termina o turno em andamento, com um plano quando `plan` é informado.
    func finish(_ c: SessionsController, _ r: FakeAgentRuntime, _ id: SessionID, plan: String? = nil) async {
        r.emit(.accepted(runID: RunID("r\(r.requests.count)"), providerSessionRef: "ref-1"))
        if let plan { r.emit(.planProposed(plan)) }
        r.emit(.completed)
        await c.waitUntilIdle(id)
    }

    /// Sessão com um plano à espera de aprovação.
    func planned(_ plan: String = "1. Ler\n2. Mudar") async -> (SessionsController, FakeAgentRuntime, SessionID) {
        let (c, r, id) = make()
        run(c, id, "/plan corrigir a soma")
        await r.waitForRequests(1)
        await finish(c, r, id, plan: plan)
        return (c, r, id)
    }

    // MARK: Comando

    @Test func parsesTheCommand() {
        #expect(SlashCommand.parse("/plan") == .plan(.toggle))
        #expect(SlashCommand.parse("/plan off") == .plan(.off))
        #expect(SlashCommand.parse("/plan corrigir\na soma") == .plan(.request("corrigir\na soma")))
    }

    @Test func planTogglesTheModeWithoutCallingTheAgent() {
        let (c, r, id) = make()
        run(c, id, "/plan")
        #expect(c.session(id)?.isPlanning == true)
        #expect(c.session(id)?.draft.isEmpty == true)
        #expect(c.session(id)?.messages.last?.role == .system)
        run(c, id, "/plan")
        #expect(c.session(id)?.isPlanning == false)
        run(c, id, "/plan off")
        #expect(c.session(id)?.isPlanning == false)
        #expect(r.requests.isEmpty)
    }

    @Test func planWithARequestSendsOnlyTheRequestInPlanMode() async {
        let (c, r, id) = make()
        c.setPermissionMode(id, .acceptEdits)
        run(c, id, "/plan corrigir a soma")
        await r.waitForRequests(1)
        #expect(r.requests[0].text == "corrigir a soma")
        #expect(r.requests[0].isPlanning)
        #expect(r.requests[0].command == nil)
        await finish(c, r, id)
        #expect(c.session(id)?.draft.isEmpty == true)
        #expect(c.session(id)?.isPlanning == true)
        #expect(c.session(id)?.permissionMode == .acceptEdits)
    }

    @Test func ordinaryTurnsAreNotPlanned() async {
        let (c, r, id) = make()
        run(c, id, "oi")
        await r.waitForRequests(1)
        #expect(!r.requests[0].isPlanning)
    }

    @Test func planDuringATurnWaitsInTheQueueAndKeepsTheNewDraft() async {
        let (c, r, id) = make()
        run(c, id, "trabalhe")
        await r.waitForRequests(1)
        r.emit(.accepted(runID: RunID("r1"), providerSessionRef: "ref-1"))
        run(c, id, "/plan corrigir a soma")
        #expect(c.session(id)?.isPlanning == false)
        c.updateDraft(id, "texto novo")
        r.emit(.completed)
        await r.waitForRequests(2)
        #expect(r.requests[1].isPlanning)
        #expect(c.session(id)?.draft == "texto novo")
    }

    // MARK: Sem suporte

    @Test func unsupportedAgentExplainsAndHidesTheCommand() {
        let (c, r, id) = make(planMode: false)
        run(c, id, "/plan corrigir a soma")
        #expect(r.requests.isEmpty)
        #expect(c.session(id)?.isPlanning == false)
        #expect(c.session(id)?.messages.last?.text.contains("não oferece o modo de planejamento") == true)
        #expect(c.commandSuggestions(id, query: "plan").isEmpty)
        #expect(!c.setPlanning(id, true))
    }

    @Test func supportedAgentListsTheCommand() {
        let (c, _, id) = make()
        #expect(c.commandSuggestions(id, query: "plan").map(\.name) == ["plan"])
    }

    /// Trocar para um agente sem planejamento não pode virar execução.
    @Test func switchingToAnUnsupportedAgentRefusesTheTurn() {
        let (c, r, id) = make()
        #expect(c.setPlanning(id, true))
        c.setSelection(id, AgentSelection(providerID: basic, modelID: "m"))
        c.updateDraft(id, "corrigir")
        #expect(!c.submit(id))
        #expect(c.session(id)?.lastError?.code == "plan-unsupported")
        #expect(c.session(id)?.draft == "corrigir")
        #expect(r.requests.isEmpty)
    }

    /// O objetivo faz o agente trabalhar até cumprir, o oposto de planejar.
    @Test func goalsWaitForTheEndOfPlanning() {
        let (c, r, id) = make()
        r.capabilities.goal = true
        #expect(c.setPlanning(id, true))
        run(c, id, "/goal terminar")
        #expect(r.requests.isEmpty)
        #expect(c.session(id)?.goal == nil)
        #expect(c.session(id)?.messages.last?.text.contains("/plan off") == true)
    }

    @Test func noticeSaysThePlanIsReady() async {
        let (c, r, id) = make()
        var titles: [String] = []
        c.onNotice = { titles.append($0.title) }
        run(c, id, "/plan corrigir a soma")
        await r.waitForRequests(1)
        await finish(c, r, id, plan: "1. Ler")
        #expect(titles.last?.hasPrefix("Plano pronto: ") == true)
    }

    /// O cartão lê a projeção, que não traz as mensagens.
    @Test func projectionTellsWhenThePlanWaits() async {
        let (c, r, id) = await planned()
        #expect(c.projection(id)?.thread.planDecision == c.session(id)?.planProposal?.messageID)
        #expect(c.projection(id)?.info.awaitsPlanDecision == true)
        #expect(c.implementPlan(id))
        #expect(c.projection(id)?.thread.planDecision == nil)
        await r.waitForRequests(2)
        await finish(c, r, id)
        #expect(c.projection(id)?.thread.planDecision == nil)
    }

    // MARK: Plano pronto

    @Test func theProposedPlanBecomesAMessageWaitingForApproval() async {
        let (c, _, id) = await planned()
        let s = try! #require(c.session(id))
        #expect(s.messages.last?.role == .agent)
        #expect(s.messages.last?.text == "1. Ler\n2. Mudar")
        #expect(s.planProposal?.messageID == s.messages.last?.id)
        #expect(s.planProposal?.isPending == true)
        #expect(s.status == .completed)
        #expect(s.isPlanning)
    }

    @Test func aPlanThatRepeatsTheReplyIsNotDuplicated() async {
        let (c, r, id) = make()
        run(c, id, "/plan corrigir")
        await r.waitForRequests(1)
        r.emit(.accepted(runID: RunID("r1"), providerSessionRef: "ref-1"))
        r.emit(.textDelta("1. Ler\n"))
        r.emit(.planProposed("1. Ler"))
        r.emit(.completed)
        await c.waitUntilIdle(id)
        let replies = c.session(id)?.messages.filter { $0.role == .agent } ?? []
        #expect(replies.count == 1)
        #expect(replies.first?.state == .completed)
        #expect(c.session(id)?.planProposal?.messageID == replies.first?.id)
    }

    @Test func anEmptyPlanIsIgnored() async {
        let (c, _, id) = await planned(" \n")
        #expect(c.session(id)?.planProposal == nil)
    }

    @Test func adjustingKeepsTheModeAndTheNewPlanReplacesTheOld() async {
        let (c, r, id) = await planned()
        let first = c.session(id)?.planProposal?.messageID
        run(c, id, "inclua testes")
        await r.waitForRequests(2)
        #expect(r.requests[1].isPlanning)
        #expect(c.session(id)?.planProposal?.messageID == first)
        await finish(c, r, id, plan: "1. Testar")
        #expect(c.session(id)?.planProposal?.messageID != first)
    }

    // MARK: Implementar

    @Test func implementingLeavesPlanModeAndSendsThePlan() async {
        let (c, r, id) = await planned()
        c.setPermissionMode(id, .acceptEdits)
        c.updateDraft(id, "rascunho")
        #expect(c.implementPlan(id))
        await r.waitForRequests(2)
        #expect(!r.requests[1].isPlanning)
        #expect(r.requests[1].permissionMode == .acceptEdits)
        #expect(r.requests[1].text.contains("1. Ler\n2. Mudar"))
        #expect(!c.implementPlan(id))
        await finish(c, r, id)
        let s = try! #require(c.session(id))
        #expect(!s.isPlanning)
        #expect(s.planProposal?.isPending == false)
        #expect(s.draft == "rascunho")
        // A conversa já mostra o plano: a mensagem do usuário não o repete.
        let sent = s.messages.last { $0.role == .user }
        #expect(sent?.text.contains("1. Ler") == false)
        #expect(!c.implementPlan(id))
    }

    @Test func aRefusedImplementationCanBeTriedAgain() async {
        let (c, r, id) = await planned()
        #expect(c.implementPlan(id))
        await r.waitForRequests(2)
        r.emit(.failed(NormalizedError(code: "x", message: "sem rede")))
        await c.waitUntilIdle(id)
        #expect(c.session(id)?.planProposal?.isPending == true)
        #expect(c.implementPlan(id))
        await r.waitForRequests(3)
        #expect(r.requests[2].text.contains("1. Ler"))
    }

    @Test func nothingToImplementWithoutAPlan() {
        let (c, r, id) = make()
        #expect(!c.implementPlan(id))
        #expect(r.requests.isEmpty)
    }

    /// O plano vale para outro agente, mesmo um sem planejamento.
    @Test func anotherAgentCanImplementThePlan() async {
        let (c, _, id) = await planned()
        c.setSelection(id, AgentSelection(providerID: basic, modelID: "m"))
        #expect(c.implementPlan(id))
        #expect(c.session(id)?.isPlanning == false)
    }

    @Test func anOrdinaryTurnOutsidePlanModeDropsThePlan() async {
        let (c, r, id) = await planned()
        #expect(c.setPlanning(id, false))
        #expect(c.session(id)?.planProposal?.isPending == true)
        run(c, id, "outra coisa")
        await r.waitForRequests(2)
        #expect(c.session(id)?.planProposal == nil)
    }

    // MARK: Sessão

    @Test func clearDropsThePlanAndKeepsTheMode() async {
        let (c, _, id) = await planned()
        run(c, id, "/clear")
        #expect(c.session(id)?.planProposal == nil)
        #expect(c.session(id)?.isPlanning == true)
    }

    @Test func forkKeepsTheModeAndThePlan() async {
        let (c, _, id) = await planned()
        run(c, id, "/fork")
        let copy = try! #require(c.selectedSession)
        #expect(copy.id != id)
        #expect(copy.isPlanning)
        #expect(copy.planProposal?.isPending == true)
        #expect(copy.planText == "1. Ler\n2. Mudar")
    }

    @Test func parallelRunsStayInPlanMode() async {
        let (c, r, id) = make()
        #expect(c.setPlanning(id, true))
        c.updateDraft(id, "corrigir")
        let selection = AgentSelection(providerID: claude, modelID: "sonnet")
        _ = c.startParallel(id, selections: [selection, selection])
        await r.waitForRequests(2)
        #expect(r.requests.count == 2)
        #expect(r.requests.map(\.isPlanning) == [true, true])
    }
}
