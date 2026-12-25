import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// Perguntas que não seguram o turno: o agente segue e a resposta vai como mensagem.
@MainActor
@Suite("Perguntas que não seguram o turno")
struct SessionAsyncQuestionTests {
    let agent = ConnectorID("agente")
    static let request = QuestionRequest(id: "q1", runID: RunID("r1"), questions: [
        UserQuestion(id: "banco", text: "Qual banco?", options: [.init(id: "s", label: "SQLite"), .init(id: "p", label: "Postgres")], textFormat: .text),
    ], acceptsReply: true, isBlocking: false)
    let sqlite = QuestionResponse.answers(["banco": QuestionAnswer(selected: ["s"])])

    func asked(steer: Bool = true) async -> (SessionsController, FakeAgentRuntime, SessionID) {
        let r = FakeAgentRuntime(providerID: agent)
        r.capabilities = AgentRuntimeCapabilities(steer: steer, queue: true)
        let c = SessionsController(runtimeResolver: { $0 == r.providerID ? r : nil })
        let id = c.createSession(project: "P")
        c.setSelection(id, AgentSelection(providerID: agent, modelID: "m"))
        c.updateDraft(id, "Crie o app")
        #expect(c.submit(id))
        await r.waitForRequests(1)
        r.emit(.accepted(runID: RunID("r1"), providerSessionRef: "t1"))
        r.emit(.questionRequested(Self.request))
        for _ in 0..<400 where c.session(id)?.pendingQuestions.isEmpty == true { try? await Task.sleep(for: .milliseconds(5)) }
        return (c, r, id)
    }

    func finish(_ c: SessionsController, _ r: FakeAgentRuntime, _ id: SessionID) async {
        r.emit(.messageCompleted("Usei SQLite por enquanto."))
        r.emit(.completed)
        await c.waitUntilIdle(id)
    }

    @Test func agentKeepsWorkingAndTheUserIsNotified() async {
        let r = FakeAgentRuntime(providerID: agent)
        let c = SessionsController(runtimeResolver: { $0 == r.providerID ? r : nil })
        var notices: [SessionNotice.Kind] = []
        c.onNotice = { notices.append($0.kind) }
        let id = c.createSession(project: "P")
        c.setSelection(id, AgentSelection(providerID: agent, modelID: "m"))
        c.updateDraft(id, "Crie o app")
        #expect(c.submit(id))
        await r.waitForRequests(1)
        r.emit(.accepted(runID: RunID("r1"), providerSessionRef: nil))
        r.emit(.questionRequested(Self.request))
        for _ in 0..<400 where notices.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(notices == [.awaitingAnswer])
        #expect(c.session(id)?.status == .running)
        #expect(c.projection(id)?.thread.questions == [Self.request])
    }

    @Test func answerDuringTheTurnGuidesIt() async {
        let (c, r, id) = await asked()
        await c.respond(id, question: Self.request, response: sqlite)
        await r.waitForSteers(1)
        #expect(r.steers.map(\.text) == ["Qual banco? → SQLite"])
        #expect(r.questionResponses.isEmpty)
        #expect(c.session(id)?.pendingQuestions.isEmpty == true)
        #expect(c.session(id)?.messages.map(\.text) == ["Crie o app", "Qual banco? → SQLite"])
        #expect(c.session(id)?.messages.last?.role == .user)
        // Um segundo clique não responde de novo.
        await c.respond(id, question: Self.request, response: sqlite)
        #expect(r.steers.count == 1)
    }

    @Test func answerWaitsInTheQueueWithoutSteer() async {
        let (c, r, id) = await asked(steer: false)
        await c.respond(id, question: Self.request, response: sqlite)
        #expect(c.session(id)?.queuedMessages.map(\.text) == ["Qual banco? → SQLite"])
        #expect(c.session(id)?.pendingQuestions.isEmpty == true)
        #expect(r.steers.isEmpty)
    }

    @Test func questionOutlivesTheTurnAndTheAnswerStartsAnother() async {
        let (c, r, id) = await asked()
        await finish(c, r, id)
        #expect(c.session(id)?.status == .completed)
        #expect(c.session(id)?.pendingQuestions == [Self.request])
        #expect(c.session(id)?.badge(now: Date())?.kind == .input)

        c.updateDraft(id, "outro assunto")
        await c.respond(id, question: Self.request, response: sqlite)
        await r.waitForRequests(2)
        #expect(r.requests.last?.text == "Qual banco? → SQLite")
        #expect(r.requests.last?.providerSessionRef == "t1")
        #expect(c.session(id)?.pendingQuestions.isEmpty == true)
        #expect(c.session(id)?.draft == "outro assunto")
    }

    @Test func questionStaysWhenTheAnswerCannotBeSent() async {
        let (c, r, id) = await asked()
        await finish(c, r, id)
        c.pause(id)
        await c.respond(id, question: Self.request, response: sqlite)
        #expect(r.requests.count == 1)
        #expect(c.session(id)?.pendingQuestions.count == 1)
    }

    @Test func composerTextIsTheAnswer() async {
        let (c, r, id) = await asked()
        c.sendWhileRunning = .queue
        c.updateDraft(id, "DuckDB")
        #expect(c.submit(id))
        await r.waitForSteers(1)
        #expect(r.steers.map(\.text) == ["DuckDB"])
        #expect(c.session(id)?.pendingQuestions.isEmpty == true)
        #expect(c.session(id)?.messages.map(\.text) == ["Crie o app", "DuckDB"])
    }

    @Test func composerTextAfterTheTurnIsTheAnswer() async {
        let (c, r, id) = await asked()
        await finish(c, r, id)
        c.updateDraft(id, "DuckDB")
        #expect(c.submit(id))
        await r.waitForRequests(2)
        #expect(r.requests.last?.text == "DuckDB")
        #expect(c.session(id)?.pendingQuestions.isEmpty == true)
    }

    @Test func dismissingOnlyRemovesTheCard() async {
        let (c, r, id) = await asked()
        await finish(c, r, id)
        await c.respond(id, question: Self.request, response: .dismissed)
        #expect(c.session(id)?.pendingQuestions.isEmpty == true)
        #expect(c.session(id)?.messages.last?.text == "Qual banco? → pergunta dispensada")
        #expect(c.session(id)?.status == .completed)
        #expect(r.requests.count == 1)
    }

    @Test func rewindingOrClearingDropsTheQuestion() async throws {
        for command in [nil, "/clear"] {
            let (c, r, id) = await asked()
            await finish(c, r, id)
            if let command {
                c.updateDraft(id, command)
                #expect(c.submit(id))
            } else {
                let first = try #require(c.session(id)?.messages.first)
                #expect(c.editFromMessage(id, messageID: first.id))
            }
            #expect(c.session(id)?.pendingQuestions.isEmpty == true, "\(command ?? "voltar")")
        }
    }

    @Test func approvalAnsweredResumesTheTurnDespiteTheQuestion() async {
        let (c, r, id) = await asked()
        let approval = ApprovalRequest(id: "a1", runID: RunID("r1"), summary: "Executar `ls`", detail: nil)
        r.emit(.approvalRequested(approval))
        await c.waitForStatus(id, .awaitingAction)
        await c.respond(id, approval: approval, decision: .approve)
        #expect(c.session(id)?.status == .running)
        #expect(c.session(id)?.pendingQuestions.count == 1)
    }

    @Test(arguments: [AgentEvent.cancelled, .failed(NormalizedError(code: "x", message: "Falhou"))])
    func interruptedTurnDropsTheQuestion(_ end: AgentEvent) async {
        let (c, r, id) = await asked()
        r.emit(end)
        await c.waitUntilIdle(id)
        #expect(c.session(id)?.pendingQuestions.isEmpty == true)
    }

    @Test func questionSavedByAnOlderVersionStillLoads() throws {
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(Self.request)) as? [String: Any])
        json["isBlocking"] = nil
        let loaded = try JSONDecoder().decode(QuestionRequest.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(loaded.isBlocking)
    }
}
