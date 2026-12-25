import Foundation
import Testing
import Domain
import Application
@testable import Adapters

@Suite("Perguntas via ACP")
struct ACPQuestionTests {
    private static let pick: JSONValue = ["type": "object", "required": ["pm"], "properties": [
        "pm": ["type": "string", "title": "Gerenciador", "oneOf": [["const": "bun", "title": "Bun", "description": "Rápido"], ["const": "npm", "title": "npm"]]],
    ]]

    private func agent(_ transport: FakeLineTransport) -> ACPAgentConnector {
        ACPAgentConnector(
            .openCode, locator: ExecutableLocator(isExecutable: { $0 == "/mock/opencode" }, loginShellPath: { nil }, processPath: "/mock", home: "/mock"),
            runner: RecordingCommandRunner(), transportFactory: { _, _, _ in transport }, openTerminal: { _ in })
    }

    /// Faz a pergunta, deixa `act` responder e devolve o pedido e a resposta enviada à CLI.
    private func ask(_ schema: JSONValue, session: String = "s1", mode: String = "form",
                     act: @escaping (ACPAgentConnector, QuestionRequest) async -> Void) async throws -> (request: QuestionRequest?, reply: JSONValue?, transport: FakeLineTransport) {
        let transport = FakeLineTransport()
        transport.on("initialize", result: ["protocolVersion": 1])
        transport.on("session/new", result: ["sessionId": "s1"])
        transport.on("session/prompt") { _, _ in
            transport.serverRequest(id: 7, "elicitation/create", [
                "mode": .string(mode), "sessionId": .string(session), "message": "Qual gerenciador?", "requestedSchema": schema])
            return nil
        }
        let agent = agent(transport)
        // O agente encerra o turno depois de receber a resposta.
        let finisher = Task {
            for _ in 0..<400 where !transport.sent.contains(where: { $0["id"]?.number == 7 && $0["method"] == nil }) {
                try? await Task.sleep(for: .milliseconds(5))
            }
            guard let id = transport.sent("session/prompt").last?["id"] else { return }
            transport.emit(["jsonrpc": "2.0", "id": id, "result": ["stopReason": "end_turn"]])
        }
        var request: QuestionRequest?
        for try await event in agent.startTurn(AgentTurnRequest(
            sessionID: SessionID(), providerSessionRef: nil, text: "Oi", selection: AgentSelection(providerID: agent.providerID, modelID: "opencode/default"),
            context: [], workingDirectory: "/synthetic")) {
            if case .questionRequested(let q) = event {
                request = q
                await act(agent, q)
            }
        }
        await finisher.value
        return (request, transport.sent.first { $0["id"]?.number == 7 && $0["method"] == nil }, transport)
    }

    @Test func singleChoiceIsShownAndAnswered() async throws {
        let (request, reply, transport) = try await ask(Self.pick) { await $0.respond(to: $1, response: .answers(["pm": QuestionAnswer(selected: ["bun"])])) }
        #expect(request?.questions == [UserQuestion(id: "pm", header: "Gerenciador", text: "Qual gerenciador?", options: [
            .init(id: "bun", label: "Bun", detail: "Rápido"), .init(id: "npm", label: "npm")])])
        #expect(request?.acceptsReply == false)
        #expect(reply?["result"] == ["action": "accept", "content": ["pm": "bun"]])
        // Sem anunciar formulários, as CLIs não oferecem a pergunta ao modelo.
        #expect(transport.sent("initialize").first?["params"]?["clientCapabilities"]?["elicitation"]?["form"] == [:])
    }

    @Test func everyFieldTypeKeepsItsValue() async throws {
        let schema: JSONValue = ["type": "object", "required": ["tags", "ok", "n", "x", "nome"], "properties": [
            "tags": ["type": "array", "description": "Quais?", "items": ["anyOf": [["const": "a", "title": "A"], ["const": "b", "title": "B"]]]],
            "ok": ["type": "boolean", "title": "Continuar?"], "n": ["type": "integer", "title": "Quantos?"],
            "x": ["type": "number", "title": "Peso?"], "nome": ["type": "string", "title": "Nome?"], "nota": ["type": "string", "title": "Nota?"],
        ]]
        let (request, reply, _) = try await ask(schema) { await $0.respond(to: $1, response: .answers([
            "tags": QuestionAnswer(selected: ["b", "a"]), "ok": QuestionAnswer(selected: ["false"]), "n": QuestionAnswer(text: "3"),
            "x": QuestionAnswer(text: "1.5"), "nome": QuestionAnswer(text: " Ana ")])) }
        #expect(request?.message == "Qual gerenciador?")
        // Obrigatórias na ordem do agente; as demais depois.
        #expect(request?.questions.map(\.id) == ["tags", "ok", "n", "x", "nome", "nota"])
        #expect(request?.questions.map(\.text) == ["Quais?", "Continuar?", "Quantos?", "Peso?", "Nome?", "Nota?"])
        #expect(reply?["result"]?["content"] == ["tags": ["a", "b"], "ok": false, "n": 3, "x": .number(1.5), "nome": "Ana"])
    }

    @Test func composerTextAnswersASingleTextField() async throws {
        let schema: JSONValue = ["type": "object", "required": ["nome"], "properties": ["nome": ["type": "string"]]]
        let (request, reply, _) = try await ask(schema) { await $0.respond(to: $1, response: .reply("Ana")) }
        #expect(request?.acceptsReply == true)
        #expect(reply?["result"] == ["action": "accept", "content": ["nome": "Ana"]])
    }

    @Test func dismissingDeclines() async throws {
        #expect(try await ask(Self.pick) { await $0.respond(to: $1, response: .dismissed) }.reply?["result"] == ["action": "decline"])
    }

    @Test func stoppingTheTurnCancelsTheQuestion() async throws {
        #expect(try await ask(Self.pick) { await $0.cancelTurn(runID: $1.runID) }.reply?["result"] == ["action": "cancel"])
    }

    @Test func anotherSessionAndUnknownRequiredFieldsAreCancelled() async throws {
        let foreign = try await ask(Self.pick, session: "outra") { _, _ in }
        #expect(foreign.request == nil)
        #expect(foreign.reply?["result"] == ["action": "cancel"])
        let unknown = try await ask(["type": "object", "required": ["o"], "properties": ["o": ["type": "object"]]]) { _, _ in }
        #expect(unknown.request == nil)
        #expect(unknown.reply?["result"] == ["action": "cancel"])
    }

    @Test func otherModesAreRefused() async throws {
        #expect(try await ask(Self.pick, mode: "url") { _, _ in }.reply?["error"]?["code"]?.number == -32602)
    }
}
