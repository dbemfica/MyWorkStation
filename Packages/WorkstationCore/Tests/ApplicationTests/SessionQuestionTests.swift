import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Perguntas do agente na sessão")
struct SessionQuestionTests {
    let agent = ConnectorID("agente")
    static let request = QuestionRequest(id: "q1", runID: RunID("r1"), questions: [
        UserQuestion(id: "banco", text: "Qual banco?", options: [.init(id: "s", label: "SQLite"), .init(id: "p", label: "Postgres")]),
    ])
    let sqlite = QuestionResponse.answers(["banco": QuestionAnswer(selected: ["s"])])

    func asked(_ question: QuestionRequest = request, steer: Bool = true) async -> (SessionsController, FakeAgentRuntime, SessionID) {
        let r = FakeAgentRuntime(providerID: agent)
        r.capabilities = AgentRuntimeCapabilities(steer: steer, queue: true)
        let c = SessionsController(runtimeResolver: { $0 == r.providerID ? r : nil })
        let id = c.createSession(project: "P")
        c.setSelection(id, AgentSelection(providerID: agent, modelID: "m"))
        c.updateDraft(id, "Crie o app")
        #expect(c.submit(id))
        await r.waitForRequests(1)
        r.emit(.accepted(runID: RunID("r1"), providerSessionRef: nil))
        r.emit(.questionRequested(question))
        await c.waitForStatus(id, .awaitingAction)
        return (c, r, id)
    }

    @Test func questionWaitsForTheUserAndNotifies() async {
        let (c, _, id) = await asked()
        #expect(c.session(id)?.status == .awaitingAction)
        #expect(c.session(id)?.pendingQuestions == [Self.request])
        #expect(c.projection(id)?.thread.questions == [Self.request])
        #expect(c.session(id)?.badge(now: Date())?.kind == .input)
    }

    @Test func noticeNamesTheQuestion() async {
        let session = AgentSession(title: "App", project: "P", selection: AgentSelection(providerID: agent, modelID: "m"))
        let notice = SessionNotice.question(Self.request, session: session)
        #expect((notice.kind, notice.body) == (.awaitingAnswer, "Qual banco?"))
    }

    @Test func answerReachesTheAgentAndStaysInTheConversation() async {
        let (c, r, id) = await asked()
        await c.respond(id, question: Self.request, response: sqlite)
        #expect(r.questionResponses == ["q1": sqlite])
        #expect(c.session(id)?.pendingQuestions.isEmpty == true)
        #expect(c.session(id)?.status == .running)
        #expect(c.session(id)?.messages.last?.text == "Qual banco? → SQLite")
        // Um segundo clique não responde de novo.
        await c.respond(id, question: Self.request, response: .dismissed)
        #expect(r.questionResponses == ["q1": sqlite])
        r.emit(.messageCompleted("Pronto"))
        r.emit(.completed)
        await c.waitUntilIdle(id)
        #expect(c.session(id)?.status == .completed)
        #expect(c.session(id)?.messages.map(\.text) == ["Crie o app", "Qual banco? → SQLite", "Pronto"])
    }

    @Test func invalidAnswerIsNotSent() async {
        let (c, r, id) = await asked()
        await c.respond(id, question: Self.request, response: .answers([:]))
        #expect(r.questionResponses.isEmpty)
        #expect(c.session(id)?.pendingQuestions.count == 1)
    }

    @Test func approvalStillPendingKeepsTheSessionWaiting() async {
        let (c, r, id) = await asked()
        let approval = ApprovalRequest(id: "a1", runID: RunID("r1"), summary: "Executar `ls`", detail: nil)
        r.emit(.approvalRequested(approval))
        for _ in 0..<200 where c.session(id)?.pendingApprovals.isEmpty == true { try? await Task.sleep(for: .milliseconds(5)) }
        await c.respond(id, question: Self.request, response: sqlite)
        #expect(c.session(id)?.status == .awaitingAction)
        #expect(r.approvalDecisions.isEmpty)
        await c.respond(id, approval: approval, decision: .approve)
        #expect(c.session(id)?.status == .running)
    }

    @Test func answeringTheApprovalKeepsWaitingForTheQuestion() async {
        let (c, r, id) = await asked()
        let approval = ApprovalRequest(id: "a1", runID: RunID("r1"), summary: "Executar `ls`", detail: nil)
        r.emit(.approvalRequested(approval))
        for _ in 0..<200 where c.session(id)?.pendingApprovals.isEmpty == true { try? await Task.sleep(for: .milliseconds(5)) }
        await c.respond(id, approval: approval, decision: .approve)
        #expect(c.session(id)?.status == .awaitingAction)
    }

    @Test func composerTextAnswersWhenTheAgentAcceptsIt() async {
        var question = Self.request
        question.acceptsReply = true
        let (c, r, id) = await asked(question)
        c.updateDraft(id, "DuckDB")
        #expect(c.submit(id))
        for _ in 0..<200 where r.questionResponses.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(r.questionResponses == ["q1": .reply("DuckDB")])
        #expect(r.steers.isEmpty)
        #expect(c.session(id)?.draft == "")
        #expect(c.session(id)?.messages.last?.text == "Qual banco? → DuckDB")
    }

    @Test func composerTextDismissesAndGuidesOtherwise() async {
        let (c, r, id) = await asked()
        c.updateDraft(id, "Use DuckDB")
        #expect(c.submit(id))
        await r.waitForSteers(1)
        #expect(r.questionResponses == ["q1": .dismissed])
        #expect(r.steers.first?.text == "Use DuckDB")
        #expect(c.session(id)?.pendingQuestions.isEmpty == true)
    }

    @Test func composerTextWaitsInTheQueueWithoutSteer() async {
        let (c, r, id) = await asked(steer: false)
        c.updateDraft(id, "Use DuckDB")
        #expect(c.submit(id))
        for _ in 0..<200 where r.questionResponses.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(r.questionResponses == ["q1": .dismissed])
        #expect(c.session(id)?.queuedMessages.map(\.text) == ["Use DuckDB"])
    }

    @Test(arguments: [AgentEvent.completed, .cancelled, .failed(NormalizedError(code: "x", message: "Falhou"))])
    func questionExpiresWithTheTurn(_ end: AgentEvent) async {
        let (c, r, id) = await asked()
        r.emit(end)
        await c.waitUntilIdle(id)
        #expect(c.session(id)?.pendingQuestions.isEmpty == true)
        #expect(c.session(id)?.status.isActive == false)
    }

    @Test func questionExpiresWhenTheAppReopens() {
        var s = AgentSession(title: "T", project: "P", selection: AgentSelection(providerID: agent, modelID: "m"), status: .awaitingAction)
        s.pendingQuestions = [Self.request]
        let state = PersistedState(sessions: [s], selectedSessionID: nil, preferences: Preferences())
        #expect(state.preparedForRestore().sessions[0].pendingQuestions.isEmpty)
    }
}
