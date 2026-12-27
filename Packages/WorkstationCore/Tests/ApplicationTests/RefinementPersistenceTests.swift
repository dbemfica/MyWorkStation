import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Refinamento: escolha e persistência")
struct RefinementPersistenceTests {
    let provider = ConnectorID("claude-code")
    let issue = ContextItem(kind: .issue, source: RepositoryReference.gitHub, title: "#42 Filtro",
                            externalID: "https://exemplo.test/42", scope: "exemplo/app")

    func make() -> (SessionsController, FakeAgentRuntime, SessionID) {
        let runtime = FakeAgentRuntime(providerID: provider)
        runtime.capabilities = AgentRuntimeCapabilities(steer: true, queue: true, commands: true, planMode: true)
        let c = SessionsController(runtimeResolver: { $0 == runtime.providerID ? runtime : nil })
        let id = c.createSession(project: "P", workingDirectory: "/tmp/p")
        c.setSelection(id, AgentSelection(providerID: provider, modelID: "m"))
        return (c, runtime, id)
    }

    func cards(_ c: SessionsController, _ id: SessionID) -> [Int] { c.session(id)?.refinableCards.map(\.number) ?? [] }

    func sendAndFinish(_ c: SessionsController, _ r: FakeAgentRuntime, _ id: SessionID, _ text: String) async {
        let count = r.requests.count
        c.updateDraft(id, text)
        #expect(c.submit(id))
        await r.waitForRequests(count + 1)
        r.emit(.accepted(runID: RunID("r\(count)"), providerSessionRef: "ref"))
        r.emit(.messageCompleted("Pronto"))
        r.emit(.completed)
        await c.waitUntilIdle(id)
    }

    @Test func onlyThePickInTheMenuCounts() {
        let (c, _, id) = make()
        c.addContext(id, issue)
        #expect(cards(c, id) == [])
        c.pickReference(id, issue)
        #expect(cards(c, id) == [42])
        #expect(c.session(id)?.context.count == 1)
        c.removeContext(id, c.session(id)!.context[0].id)
        #expect(cards(c, id) == [])
        #expect(c.session(id)?.referencePicks == [])
    }

    @Test func anAcceptedSendConsumesThePickAndPickingAgainBringsItBack() async {
        let (c, r, id) = make()
        c.pickReference(id, issue)
        await sendAndFinish(c, r, id, "Implementa #42")
        #expect(c.session(id)?.context.count == 1)
        #expect(cards(c, id) == [])
        c.pickReference(id, issue)
        #expect(cards(c, id) == [42])
        #expect(c.session(id)?.context.count == 1)
    }

    @Test func aRefusedSendKeepsThePick() async {
        let (c, r, id) = make()
        c.pickReference(id, issue)
        c.updateDraft(id, "Implementa")
        #expect(c.submit(id))
        await r.waitForRequests(1)
        r.emit(.failed(NormalizedError(code: "x", message: "recusado")))
        await c.waitUntilIdle(id)
        #expect(cards(c, id) == [42])
    }

    @Test func messagesSentDuringATurnConsumeThePick() async {
        let (c, r, id) = make()
        c.updateDraft(id, "Olá")
        #expect(c.submit(id))
        await r.waitForRequests(1)
        r.emit(.accepted(runID: RunID("r"), providerSessionRef: "ref"))
        await c.waitForStatus(id, .running)
        c.pickReference(id, issue)
        c.updateDraft(id, "Veja #42")
        #expect(c.submit(id))
        #expect(cards(c, id) == [])
        r.emit(.completed)
        await r.waitForRequests(2)
        r.emit(.completed)
        await c.waitUntilIdle(id)
    }

    @Test func recoveredContextIsNotAPick() async {
        let (c, r, id) = make()
        c.pickReference(id, issue)
        await sendAndFinish(c, r, id, "Implementa #42")
        c.pickReference(id, issue)
        #expect(c.previousPrompt(id))
        #expect(cards(c, id) == [])
        #expect(c.nextPrompt(id))

        c.pickReference(id, issue)
        c.updateDraft(id, "Guardar")
        #expect(c.stashDraft(id))
        #expect(c.restoreStashed(id, c.stash.entries[0].id))
        #expect(c.session(id)?.context.isEmpty == false)
        #expect(cards(c, id) == [])

        let message = c.session(id)!.messages.first { $0.role == .user }!
        #expect(c.editFromMessage(id, messageID: message.id))
        #expect(c.session(id)?.context.isEmpty == false)
        #expect(cards(c, id) == [])
    }

    @Test func parallelRunsDoNotCarryThePick() async {
        let (c, r, id) = make()
        c.pickReference(id, issue)
        c.updateDraft(id, "Implementa")
        let other = c.startInBackground(id)
        #expect(other.flatMap { c.session($0)?.referencePicks } == [])
        await r.waitForRequests(1)
        r.emit(.completed)
        if let other { await c.waitUntilIdle(other) }
    }

    // MARK: Refinamento salvo

    func refined(_ phase: [RequirementRefinement.Phase]) -> AgentSession {
        var s = AgentSession(title: "S", project: "P", selection: AgentSelection(providerID: provider, modelID: "m"), status: .completed)
        let start = Message(role: .user, text: "Refine")
        s.messages = [start]
        s.isPlanning = true
        s.refinement = RequirementRefinement(card: RefinementCardReference(source: RepositoryReference.gitHub, kind: .issue, number: 42,
                                                                          scope: "exemplo/app", title: "Filtro", link: nil),
                                             account: "pessoa", wasPlanning: false)
        s.refinement?.startMessageID = start.id
        s.refinement?.move(to: .refining)
        s.receiveRefinementPlan("## Objetivo\n\nFiltrar", selection: s.selection)
        for next in phase { s.refinement?.move(to: next) }
        return s
    }

    @Test func reopeningInterruptsWithoutResending() {
        var running = refined([.refining])
        running.status = .running
        let restored = PersistedState(sessions: [running, refined([])], selectedSessionID: nil, preferences: Preferences()).preparedForRestore()
        #expect(restored.sessions[0].refinement?.phase == .interrupted)
        #expect(restored.sessions[0].refinement?.revisions.count == 1)
        #expect(restored.sessions[0].isPlanning)
        #expect(restored.sessions[1].refinement?.phase == .reviewing)

        var implementing = refined([.implementing])
        implementing.status = .running
        implementing.isPlanning = false
        #expect(PersistedState(sessions: [implementing], selectedSessionID: nil, preferences: Preferences()).preparedForRestore()
            .sessions[0].refinement?.phase == .finished)
    }

    @Test func forkKeepsRevisionsWithoutApprovalOrPublication() throws {
        let (c, _, _) = make()
        var s = refined([])
        s.refinement?.publication = .init(revision: 1, date: Date())
        c.restore(sessions: [s], selected: s.id, favorites: [])
        let plan = try #require(s.refinement?.latestRevision?.messageID)
        #expect(c.fork(s.id, from: plan))
        let copy = try #require(c.selectedSession)
        #expect(copy.id != s.id)
        #expect(copy.refinement?.revisions.count == 1)
        #expect(copy.refinement?.publication == nil)
        #expect(copy.refinement?.approval == nil)
        #expect(copy.refinement?.phase == .reviewing)
        #expect(copy.refinement?.id != s.refinement?.id)
        #expect(copy.isPlanning)
    }

    @Test func clearEndsTheRefinement() {
        let (c, _, _) = make()
        let s = refined([])
        c.restore(sessions: [s], selected: s.id, favorites: [])
        c.updateDraft(s.id, "/clear")
        #expect(c.submit(s.id))
        #expect(c.session(s.id)?.refinement == nil)
        #expect(c.session(s.id)?.isPlanning == false)
    }
}
