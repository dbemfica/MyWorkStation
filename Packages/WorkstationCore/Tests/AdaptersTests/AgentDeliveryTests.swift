import Foundation
import Testing
import Domain
import Application
@testable import Adapters

private extension AgentEvent {
    var delivery: AgentDelivery? { if case .delivery(let step) = self { step } else { nil } }
    var isAccepted: Bool { if case .accepted = self { true } else { false } }
    var isFailure: Bool { if case .failed = self { true } else { false } }
}

private func collect(_ stream: AsyncThrowingStream<AgentEvent, Error>) async throws -> [AgentEvent] {
    var events: [AgentEvent] = []
    for try await event in stream { events.append(event) }
    return events
}

/// Histórico sintético de dois itens, como o controlador monta.
private func withHistory(_ request: AgentTurnRequest) -> AgentTurnRequest {
    var request = request
    let message = request.text
    request.reportsDelivery = true
    request.text = "RESUMO\n\n" + message
    request.history = AgentHistory(entries: [HandoffPlan.Entry(id: UUID(), role: .user, text: "pergunta antiga"),
                                             HandoffPlan.Entry(id: UUID(), role: .agent, text: "resposta antiga"),
                                             HandoffPlan.Entry(id: nil, role: .record, text: "Editou a.swift")],
                                   note: "Mensagens de outro agente.", message: message)
    return request
}

// MARK: - Claude Code

@Suite("Entrega no Claude Code")
struct ClaudeDeliveryTests {
    private static func request(ref: String? = nil) -> AgentTurnRequest {
        var request = ClaudeCodeConnectorTests.request(ref: ref)
        request.reportsDelivery = true
        return request
    }

    private static let missing: FakeClaudeTransport.Script = { message, t in
        guard message["type"]?.string == "user" else { return }
        t.emit(["type": "result", "subtype": "error_during_execution", "is_error": true, "num_turns": 0, "session_id": "outra",
                "errors": ["No conversation found with session ID: sess-1"], "startup_failure_reason": "resume_target_not_found"])
        t.close()
    }

    @Test("informa o envio e, no primeiro conteúdo, o recebimento, uma vez")
    func confirmsOnFirstContent() async throws {
        let h = ClaudeCodeConnectorTests.Harness(script: ClaudeCodeConnectorTests.replyScript)
        let events = try await collect(h.connector.startTurn(Self.request()))
        #expect(events.compactMap(\.delivery) == [.sending, .received])
        let received = try #require(events.firstIndex(of: .delivery(.received)))
        let accepted = try #require(events.firstIndex { $0.isAccepted })
        #expect(accepted < received)
        #expect(events.last == .completed)
    }

    @Test("sem pedir, nenhum evento de entrega aparece")
    func silentByDefault() async throws {
        let h = ClaudeCodeConnectorTests.Harness(script: ClaudeCodeConnectorTests.replyScript)
        let events = try await collect(h.connector.startTurn(ClaudeCodeConnectorTests.request()))
        #expect(events.compactMap(\.delivery).isEmpty)
    }

    @Test("a conversa que não existe mais é recusada, sem aceitar o turno, e a próxima começa em outro processo")
    func missingConversation() async throws {
        let h = ClaudeCodeConnectorTests.Harness(script: Self.missing)
        let events = try await collect(h.connector.startTurn(Self.request(ref: "sess-1")))
        #expect(events.compactMap(\.delivery) == [.sending, .resumeRefused])
        #expect(!events.contains { $0.isAccepted } && events.last?.isFailure == true)
        _ = try await collect(h.connector.startTurn(Self.request()))
        #expect(h.spawns.count == 2 && h.spawns.last?.args.contains("--resume") == false)
    }

    @Test("o processo que cai antes de responder não é recusa nem recebimento")
    func crashIsNotRefusal() async throws {
        let h = ClaudeCodeConnectorTests.Harness(script: { message, t in if message["type"]?.string == "user" { t.close() } })
        let events = try await collect(h.connector.startTurn(Self.request(ref: "sess-1")))
        #expect(events.compactMap(\.delivery) == [.sending] && events.last?.isFailure == true)
    }

    @Test("um erro sem conteúdo não confirma o recebimento")
    func errorWithoutContent() async throws {
        let h = ClaudeCodeConnectorTests.Harness(script: { message, t in
            guard message["type"]?.string == "user" else { return }
            t.emit(["type": "result", "subtype": "error_during_execution", "is_error": true, "session_id": "sess-1", "errors": ["Falha interna"]])
        })
        let events = try await collect(h.connector.startTurn(Self.request(ref: "sess-1")))
        #expect(events.compactMap(\.delivery) == [.sending] && events.last?.isFailure == true)
    }
}

// MARK: - Codex

@Suite("Entrega no Codex")
struct CodexDeliveryTests {
    private static let saved = "0199aaaa-0000-7000-8000-000000000001"

    private final class Harness: @unchecked Sendable {
        let transport = ScriptedLineTransport()
        private(set) var connector: CodexConnector!

        init() {
            let transport = self.transport
            transport.inner.on("initialize", result: ["userAgent": "codex/0.179"])
            transport.inner.on("account/read", result: Fixture.json("account-chatgpt"))
            transport.inner.on("thread/start", result: ["thread": ["id": "T1"]])
            transport.inner.on("thread/resume", result: ["thread": ["id": .string(CodexDeliveryTests.saved)]])
            transport.inner.on("thread/inject_items", result: [:])
            transport.inner.on("turn/start", result: ["turn": ["id": "U1", "status": "inProgress"]])
            connector = CodexConnector(
                locator: ExecutableLocator(isExecutable: { $0 == "/opt/homebrew/bin/codex" }, loginShellPath: { nil }, processPath: "", home: "/x"),
                runner: FakeCommandRunner(results: ["codex --version": CommandResult(exitCode: 0, stdout: "codex-cli 0.179.0\n", stderr: "")]),
                transportFactory: { _, _ in transport }, openURL: { _ in })
        }

        /// Roda um turno até o fim. O servidor só o conclui se o pedido chegou a abrir um turno.
        func turn(_ request: AgentTurnRequest, thread: String = "T1", status: String = "completed") async throws -> [AgentEvent] {
            var events: [AgentEvent] = []
            for try await event in connector.startTurn(request) {
                events.append(event)
                if event.isAccepted {
                    transport.inner.notify("turn/completed", ["threadId": .string(thread), "turn": ["id": "U1", "status": .string(status), "error": ["message": "x"]]])
                }
            }
            return events
        }
    }

    private func request(ref: String? = nil) -> AgentTurnRequest {
        var request = CodexConnectorTests().request(ref: ref)
        request.reportsDelivery = true
        return request
    }

    private func text(_ h: Harness) -> String? {
        h.transport.inner.sent("turn/start").last?["params"]?["input"]?.array?.first?["text"]?.string
    }

    @Test("a resposta de `turn/start` confirma o recebimento")
    func confirmsOnTurnStart() async throws {
        let h = Harness()
        let events = try await h.turn(request())
        #expect(events.compactMap(\.delivery) == [.sending, .received])
        #expect(h.transport.inner.sent("thread/inject_items").isEmpty)
    }

    @Test("um turno que falhou no servidor recebeu a mensagem")
    func failedTurnWasReceived() async throws {
        let h = Harness()
        let events = try await h.turn(request(), status: "failed")
        #expect(events.compactMap(\.delivery) == [.sending, .received] && events.last?.isFailure == true)
    }

    @Test("o histórico entra na thread antes do pedido, que segue sozinho")
    func injectsHistory() async throws {
        let h = Harness()
        let events = try await h.turn(withHistory(request()))
        #expect(events.compactMap(\.delivery) == [.sending, .historyInjected, .received])
        #expect(h.transport.methods.filter { ["thread/start", "thread/inject_items", "turn/start"].contains($0) }
            == ["thread/start", "thread/inject_items", "turn/start"])
        let params = try #require(h.transport.inner.sent("thread/inject_items").first?["params"])
        let items = params["items"]?.array ?? []
        #expect(params["threadId"]?.string == "T1")
        #expect(items.compactMap { $0["role"]?.string } == ["user", "user", "assistant", "user"])
        #expect(items.allSatisfy { $0["type"]?.string == "message" })
        #expect(items.compactMap { $0["content"]?.array?.first?["type"]?.string } == ["input_text", "input_text", "output_text", "input_text"])
        let texts = items.compactMap { $0["content"]?.array?.first?["text"]?.string }
        #expect(texts[0].contains("Mensagens de outro agente.") && texts[1] == "pergunta antiga" && texts[2] == "resposta antiga")
        #expect(texts[3].contains("Registro") && texts[3].contains("Editou a.swift"))
        #expect(text(h) == "Revise o login")
    }

    @Test("sem o método, o histórico vai no texto e o método não é tentado de novo", arguments: [
        (-32601, "Method not found"), (-32600, "Invalid request: unknown variant `thread/inject_items`, expected one of `initialize`"),
    ])
    func fallsBackToText(code: Int, message: String) async throws {
        let h = Harness()
        h.transport.fail("thread/inject_items", code, message)
        for _ in 0..<2 {
            let events = try await h.turn(withHistory(request()))
            #expect(events.compactMap(\.delivery) == [.sending, .received])
            #expect(text(h) == "RESUMO\n\nRevise o login")
        }
        #expect(h.transport.methods.count { $0 == "thread/inject_items" } == 1)
    }

    @Test("um item recusado leva o histórico no texto só neste turno")
    func refusedItem() async throws {
        let h = Harness()
        h.transport.fail("thread/inject_items", -32600, "items[0] is not a valid response item: x")
        _ = try await h.turn(withHistory(request()))
        #expect(text(h) == "RESUMO\n\nRevise o login")
        h.transport.recover("thread/inject_items")
        #expect(try await h.turn(withHistory(request())).compactMap(\.delivery) == [.sending, .historyInjected, .received])
    }

    @Test("a queda durante a injeção deixa a dúvida, sem repetir nem enviar o pedido")
    func crashWhileInjecting() async throws {
        let h = Harness()
        h.transport.die(on: "thread/inject_items")
        let events = try await h.turn(withHistory(request()))
        #expect(events.compactMap(\.delivery) == [.sending] && events.last?.isFailure == true)
        #expect(!h.transport.methods.contains("turn/start"))
    }

    @Test("o pedido recusado depois da injeção não desfaz o histórico entregue")
    func turnRefusedAfterInjection() async throws {
        let h = Harness()
        h.transport.fail("turn/start", -32600, "model not supported")
        let events = try await h.turn(withHistory(request()))
        #expect(events.compactMap(\.delivery) == [.sending, .historyInjected, .rejected] && events.last?.isFailure == true)
    }

    @Test("a thread que não existe mais é recusada antes de enviar", arguments: [
        "no rollout found for thread id 0199aaaa", "thread not found: 0199aaaa", "invalid session id: 0199aaaa",
    ])
    func missingThread(message: String) async throws {
        let h = Harness()
        h.transport.fail("thread/resume", -32600, message)
        let events = try await h.turn(withHistory(request(ref: Self.saved)))
        #expect(events.compactMap(\.delivery) == [.resumeRefused] && events.last?.isFailure == true)
        #expect(!h.transport.methods.contains("turn/start") && !h.transport.methods.contains("thread/start"))
    }

    @Test("outro erro ao retomar não é recusa")
    func otherResumeErrors() async throws {
        let h = Harness()
        h.transport.fail("thread/resume", -32603, "internal error")
        #expect(try await h.turn(request(ref: Self.saved)).compactMap(\.delivery).isEmpty)
        let fallen = Harness()
        fallen.transport.die(on: "thread/resume")
        #expect(try await fallen.turn(request(ref: Self.saved)).compactMap(\.delivery).isEmpty)
    }

    @Test("uma referência que não é do Codex é recusada em vez de virar uma thread sem histórico")
    func foreignReference() async throws {
        let h = Harness()
        let events = try await h.turn(request(ref: "sim-1"))
        #expect(events.compactMap(\.delivery) == [.resumeRefused])
        #expect(!h.transport.methods.contains("thread/start"))
    }
}

// MARK: - ACP

@Suite("Entrega via ACP")
struct ACPDeliveryTests {
    static let agents = [AgentCLI.antigravity, .openCode]

    private func transport(load: Bool = true) -> ScriptedLineTransport {
        let transport = ScriptedLineTransport()
        transport.inner.on("initialize", result: ["protocolVersion": 1, "agentCapabilities": ["loadSession": .bool(load)]])
        transport.inner.on("session/new", result: ["sessionId": "s1"])
        transport.inner.on("session/load", result: [:])
        transport.inner.on("session/prompt", result: ["stopReason": "end_turn"])
        return transport
    }

    private func turn(_ cli: AgentCLI, _ transport: ScriptedLineTransport, ref: String? = nil) async throws -> [AgentEvent] {
        let path = "/mock/" + cli.executable
        let agent = ACPAgentConnector(
            cli, locator: ExecutableLocator(isExecutable: { $0 == path }, loginShellPath: { nil }, processPath: "/mock", home: "/mock"),
            runner: RecordingCommandRunner(), transportFactory: { _, _, _ in transport }, openTerminal: { _ in })
        var request = AgentTurnRequest(sessionID: SessionID(), providerSessionRef: ref, text: "Oi",
                                       selection: AgentSelection(providerID: agent.providerID, modelID: ""), context: [], workingDirectory: "/synthetic")
        request.reportsDelivery = true
        return try await collect(agent.startTurn(request))
    }

    @Test("aceitar vem antes de enviar; a resposta confirma", arguments: agents)
    func confirmsOnResponse(_ cli: AgentCLI) async throws {
        let events = try await turn(cli, transport())
        #expect(events.first?.isAccepted == true)
        #expect(Array(events.dropFirst()) == [.delivery(.sending), .delivery(.received), .completed])
    }

    @Test("o primeiro conteúdo já confirma, uma vez", arguments: agents)
    func confirmsOnContent(_ cli: AgentCLI) async throws {
        let transport = transport()
        transport.inner.on("session/prompt") { [inner = transport.inner] _, _ in
            for text in ["Olá", "!"] {
                inner.notify("session/update", ["sessionId": "s1", "update": ["sessionUpdate": "agent_message_chunk", "messageId": "m",
                                                                              "content": ["type": "text", "text": .string(text)]]])
            }
            return ["stopReason": "end_turn"]
        }
        let events = try await turn(cli, transport)
        #expect(Array(events.dropFirst()) == [.delivery(.sending), .delivery(.received), .textDelta("Olá"), .textDelta("!"), .completed])
    }

    @Test("a sessão que não existe mais é recusada antes de enviar", arguments: agents, [
        (-32002, "Resource not found"), (-32602, "Invalid params: session not found: s0"), (-32602, "Invalid params: Invalid session ID"),
    ])
    func missingSession(_ cli: AgentCLI, _ error: (Int, String)) async throws {
        let transport = transport()
        transport.fail("session/load", error.0, error.1)
        let events = try await turn(cli, transport, ref: "s0")
        #expect(events.compactMap(\.delivery) == [.resumeRefused] && !events.contains { $0.isAccepted } && events.last?.isFailure == true)
        #expect(!transport.methods.contains("session/prompt") && !transport.methods.contains("session/new"))
    }

    @Test("um agente que não carrega sessões recusa a retomada", arguments: agents)
    func withoutLoading(_ cli: AgentCLI) async throws {
        let transport = transport(load: false)
        #expect(try await turn(cli, transport, ref: "s0").compactMap(\.delivery) == [.resumeRefused])
        #expect(!transport.methods.contains("session/load"))
    }

    @Test("queda e erro interno ao carregar não são recusa", arguments: agents)
    func otherLoadErrors(_ cli: AgentCLI) async throws {
        let failing = transport()
        failing.fail("session/load", -32603, "Internal error")
        #expect(try await turn(cli, failing, ref: "s0").compactMap(\.delivery).isEmpty)
        let dying = transport()
        dying.die(on: "session/load")
        #expect(try await turn(cli, dying, ref: "s0").compactMap(\.delivery).isEmpty)
    }

    @Test("a queda depois de enviar deixa a dúvida; o pedido inválido é uma recusa", arguments: agents)
    func afterSending(_ cli: AgentCLI) async throws {
        let dying = transport()
        dying.die(on: "session/prompt")
        #expect(try await turn(cli, dying).compactMap(\.delivery) == [.sending])
        let invalid = transport()
        invalid.fail("session/prompt", -32602, "Invalid params")
        #expect(try await turn(cli, invalid).compactMap(\.delivery) == [.sending, .rejected])
        let broken = transport()
        broken.fail("session/prompt", -32603, "Internal error")
        #expect(try await turn(cli, broken).compactMap(\.delivery) == [.sending])
    }
}
