import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// Formato do pedido conferido com a CLI 2.1.355.
@Suite("Claude Code: perguntas e lista de etapas")
struct ClaudeQuestionTests {
    typealias Harness = ClaudeCodeConnectorTests.Harness

    static func question(_ text: String, multiple: Bool = false) -> JSONValue {
        ["question": .string(text), "header": "Banco", "multiSelect": .bool(multiple),
         "options": [["label": "SQLite", "description": "Local"], ["label": "Postgres", "description": "Servidor"]]]
    }

    /// Faz as perguntas, responde e devolve os eventos e a resposta enviada à CLI.
    func ask(_ questions: [JSONValue], _ response: QuestionResponse) async throws -> (events: [AgentEvent], reply: JSONValue) {
        let input: JSONValue = ["questions": .array(questions)]
        let h = Harness(script: { message, t in
            if message["type"]?.string == "user" {
                t.emit(["type": "system", "subtype": "init", "session_id": "sess-1"])
                t.emit(["type": "assistant", "parent_tool_use_id": .null, "session_id": "sess-1", "message": ["id": "m1", "content": [
                    ["type": "tool_use", "id": "toolu_q", "name": "AskUserQuestion", "input": input]]]])
                t.emit(["type": "control_request", "request_id": "perm-1", "request": [
                    "subtype": "can_use_tool", "tool_name": "AskUserQuestion", "tool_use_id": "toolu_q", "input": input]])
            }
            if message["type"]?.string == "control_response" {
                t.emit(["type": "user", "parent_tool_use_id": .null, "message": ["content": [
                    ["type": "tool_result", "tool_use_id": "toolu_q", "content": "ok"]]]])
                t.emit(["type": "result", "subtype": "success", "is_error": false, "session_id": "sess-1"])
            }
        })
        var events: [AgentEvent] = []
        for try await e in h.connector.startTurn(ClaudeCodeConnectorTests.request()) {
            events.append(e)
            if case .questionRequested(let q) = e { await h.connector.respond(to: q, response: response) }
            if case .approvalRequested(let a) = e { await h.connector.respond(to: a, decision: .decline) }
        }
        let sent = try #require(h.spawns.first?.transport.sent.first { $0["type"]?.string == "control_response" })
        return (events, try #require(sent["response"]?["response"]))
    }

    @Test func questionBecomesOptionsAndNotAnApproval() async throws {
        let (events, reply) = try await ask([Self.question("Qual banco?")], .answers(["0": QuestionAnswer(selected: ["SQLite"])]))
        let request = try #require(events.compactMap { if case .questionRequested(let q) = $0 { q } else { nil } }.first)
        #expect(request.questions == [UserQuestion(id: "0", header: "Banco", text: "Qual banco?", options: [
            .init(id: "SQLite", label: "SQLite", detail: "Local"), .init(id: "Postgres", label: "Postgres", detail: "Servidor")], textFormat: .text)])
        #expect(request.acceptsReply)
        #expect(!events.contains { if case .approvalRequested = $0 { true } else { false } })
        // O cartão já mostra a pergunta: a ferramenta não vira ação na conversa.
        #expect(!events.contains { if case .activityStarted = $0 { true } else { false } })
        #expect(reply["behavior"]?.string == "allow")
        #expect(reply["updatedInput"]?["answers"] == ["Qual banco?": "SQLite"])
        #expect(reply["updatedInput"]?["questions"]?.array?.count == 1)
    }

    @Test func multipleAnswersAndTextAreJoined() async throws {
        let (_, reply) = try await ask([Self.question("Quais?", multiple: true), Self.question("Qual?")], .answers([
            "0": QuestionAnswer(selected: ["SQLite", "Postgres"], text: "DuckDB"), "1": QuestionAnswer(text: "Nenhum")]))
        #expect(reply["updatedInput"]?["answers"] == ["Quais?": "SQLite, Postgres, DuckDB", "Qual?": "Nenhum"])
    }

    @Test func composerTextIsTheAnswer() async throws {
        let one = try await ask([Self.question("Qual?")], .reply("DuckDB")).reply
        #expect(one["updatedInput"]?["answers"] == ["Qual?": "DuckDB"])
        let two = try await ask([Self.question("Qual?"), Self.question("E o cache?")], .reply("Você escolhe")).reply
        #expect(two["updatedInput"]?["response"]?.string == "Você escolhe")
    }

    @Test func dismissingDeniesTheTool() async throws {
        #expect(try await ask([Self.question("Qual?")], .dismissed).reply["behavior"]?.string == "deny")
    }

    @Test func questionsAreAvailableToTheAgent() {
        #expect(!ClaudeCodeConnector.baseArguments.contains("AskUserQuestion"))
    }

    /// Sem isto, os modelos atuais não recebem nenhuma ferramenta de lista.
    @Test func turnsEnableTheTodoList() {
        let env = ClaudeCodeConnector.turnEnvironment(["HOME": "/h", "ANTHROPIC_API_KEY": "x"])
        #expect(env == ["HOME": "/h", "CLAUDE_CODE_ENABLE_TODO_TOOLS": "1", "CLAUDE_CODE_ENABLE_TASKS": "0"])
    }

    /// A CLI adia `TodoWrite`: o modelo vê só o nome e não a usa sem uma instrução.
    @Test func turnsAskTheAgentToKeepTheTodoList() async throws {
        let h = Harness(script: { message, t in
            guard message["type"]?.string == "user" else { return }
            t.emit(["type": "result", "subtype": "success", "is_error": false, "session_id": "sess-1"])
        })
        for try await _ in h.connector.startTurn(ClaudeCodeConnectorTests.request()) {}
        let arguments = try #require(h.spawns.first?.args)
        let flag = try #require(arguments.firstIndex(of: "--append-system-prompt"))
        let instructions = try #require(arguments.dropFirst(flag + 1).first)
        #expect(instructions.contains("TodoWrite"))
        #expect(instructions.contains("select:TodoWrite"))
        // Consultas e textos auxiliares não têm lista.
        #expect(!ClaudeCodeConnector.baseArguments.contains("--append-system-prompt"))
    }

    /// Sem este pedido, o agente encerra o turno com o último passo ainda em andamento.
    @Test func todoInstructionsAskToCloseTheListBeforeTheFinalAnswer() {
        #expect(ClaudeCodeConnector.todoInstructions.contains("before writing the final answer"))
    }
}
