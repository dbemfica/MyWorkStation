import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// Formatos conferidos com o `codex app-server` 0.179 e uma API local falsa.
@Suite("Perguntas do Codex")
struct CodexQuestionTests {
    typealias Harness = CodexConnectorTests.Harness

    private func start(_ h: Harness) async throws -> AsyncThrowingStream<AgentEvent, Error>.Iterator {
        h.transport.on("thread/start", result: ["thread": ["id": "T1"]])
        h.transport.on("turn/start", result: ["turn": ["id": "U1", "status": "inProgress", "items": []]])
        let stream = h.connector.startTurn(AgentTurnRequest(
            sessionID: SessionID(), providerSessionRef: nil, text: "Oi",
            selection: AgentSelection(providerID: ConnectorID("codex"), modelID: "gpt-6.3-astra"), context: [],
            workingDirectory: "/tmp/projeto"))
        var iterator = stream.makeAsyncIterator()
        await h.transport.waitFor("turn/start")
        h.transport.notify("turn/started", ["threadId": "T1", "turn": ["id": "U1", "status": "inProgress", "items": []]])
        _ = try await iterator.next()
        return iterator
    }

    @Test func asyncQuestionsBecomeACardThatDoesNotHoldTheTurn() async throws {
        let h = Harness()
        var iterator = try await start(h)
        let item: JSONValue = ["type": "agentMessage", "id": "call_1", "text": "Qual banco?\n- SQLite\n- Postgres\n\nQual nome?",
                               "phase": "final_answer", "delivery": "async",
                               "questions": [["title": "Qual banco?", "options": ["SQLite", "Postgres"]], ["title": "Qual nome?", "options": nil]]]
        h.transport.notify("item/started", ["threadId": "T1", "turnId": "U1", "item": item])
        h.transport.notify("item/completed", ["threadId": "T1", "turnId": "U1", "item": item])
        guard case .questionRequested(let request)? = try await iterator.next() else { Issue.record("esperava pergunta"); return }
        #expect(!request.isBlocking)
        #expect(request.acceptsReply)
        #expect(request.runID == RunID("U1"))
        #expect(request.questions.map(\.text) == ["Qual banco?", "Qual nome?"])
        #expect(request.questions[0].options.map(\.label) == ["SQLite", "Postgres"])
        #expect(request.questions.map(\.textFormat) == [.text, .text])
        // O texto da pergunta não se repete como mensagem.
        h.transport.notify("item/completed", ["threadId": "T1", "turnId": "U1", "item": ["type": "agentMessage", "id": "m2", "text": "Sigo com SQLite."]])
        #expect(try await iterator.next() == .messageCompleted("Sigo com SQLite."))
    }

    private func ask(_ h: Harness, secret: Bool = false) {
        h.transport.serverRequest(id: 7, "item/tool/requestUserInput", [
            "threadId": "T1", "turnId": "U1", "itemId": "call_1", "isBlocking": false, "autoResolutionMs": nil,
            "questions": [["id": "banco", "header": "Banco", "question": "Qual banco?", "isOther": true, "isSecret": .bool(secret),
                           "options": [["label": "SQLite", "description": "Local"], ["label": "Postgres", "description": "Servidor"]]]],
        ])
    }

    static let responses: [(QuestionResponse, JSONValue)] = [
        (.answers(["banco": QuestionAnswer(selected: ["SQLite"])]), ["banco": ["answers": ["SQLite"]]]),
        (.reply("DuckDB"), ["banco": ["answers": ["DuckDB"]]]),
        (.dismissed, [:]),
    ]

    @Test(arguments: responses)
    func pendingRequestIsAnswered(_ response: QuestionResponse, _ answers: JSONValue) async throws {
        let h = Harness()
        var iterator = try await start(h)
        ask(h)
        guard case .questionRequested(let request)? = try await iterator.next() else { Issue.record("esperava pergunta"); return }
        #expect(request.isBlocking)
        #expect(request.answersOnTap)
        #expect(request.questions[0].header == "Banco")
        #expect(request.questions[0].options.first?.detail == "Local")
        await h.connector.respond(to: request, response: response)
        let sent = try #require(h.transport.sent.last)
        #expect(sent["id"] == 7)
        #expect(sent["result"]?["answers"] == answers)
    }

    /// A resposta fica registrada na conversa, então um segredo não pode passar por aqui.
    @Test func secretQuestionIsRefused() async throws {
        let h = Harness()
        var iterator = try await start(h)
        ask(h, secret: true)
        guard case .providerNotice(let notice)? = try await iterator.next() else { Issue.record("esperava aviso"); return }
        #expect(notice.level == .warning)
        for _ in 0..<400 where h.transport.sent.last?["id"] != 7 { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(h.transport.sent.last?["result"]?["answers"] == [:])
    }
}
