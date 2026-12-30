import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// O que a CLI simulada guarda entre processos: os textos que cada conversa nativa recebeu, na ordem.
private final class NativeMemory: @unchecked Sendable {
    private let lock = NSLock()
    private var conversations: [String: [String]] = [:]
    private var _resumed: [String] = []
    private var turns = 0

    func open() -> String {
        let ref = UUID().uuidString.lowercased()
        lock.withLock { conversations[ref] = [] }
        return ref
    }
    func adopt(_ ref: String) { lock.withLock { conversations[ref] = [] } }
    func resume(_ ref: String) -> Bool {
        lock.withLock {
            _resumed.append(ref)
            return conversations[ref] != nil
        }
    }
    func receive(_ text: String, in ref: String) { lock.withLock { conversations[ref, default: []].append(text) } }
    func forgetAll() { lock.withLock { conversations = [:] } }
    func nextTurn() -> Int { lock.withLock { turns += 1; return turns } }
    func text(_ ref: String?) -> String { lock.withLock { ref.flatMap { conversations[$0] }?.joined(separator: "\n") ?? "" } }
    var count: Int { lock.withLock { conversations.count } }
    var resumed: [String] { lock.withLock { _resumed } }
}

/// Uma das cinco CLIs, simulada no próprio protocolo e sobre a mesma memória.
private final class SyntheticCLI: LineTransport, @unchecked Sendable {
    enum Kind: String, CaseIterable, Sendable { case claude, codex, copilot, openCode, antigravity }

    let incoming: AsyncStream<String>
    private let continuation: AsyncStream<String>.Continuation
    private let kind: Kind, memory: NativeMemory
    private let lock = NSLock()
    private var ref: String?
    private var missing = false

    init(_ kind: Kind, memory: NativeMemory, arguments: [String]) {
        self.kind = kind
        self.memory = memory
        (incoming, continuation) = AsyncStream<String>.makeStream()
        guard kind == .claude else { return }
        if let index = arguments.firstIndex(of: "--resume") {
            ref = arguments[index + 1]
            missing = !memory.resume(arguments[index + 1])
        } else if let index = arguments.firstIndex(of: "--session-id") {
            ref = arguments[index + 1]
            memory.adopt(arguments[index + 1])
        }
    }

    func close() { continuation.finish() }
    private func emit(_ message: JSONValue) { continuation.yield(String(decoding: try! message.data(), as: UTF8.self)) }
    private func notify(_ method: String, _ params: JSONValue) { emit(["jsonrpc": "2.0", "method": .string(method), "params": params]) }

    func send(_ line: String) throws {
        let message = try JSONValue.parse(Data(line.utf8))
        if kind == .claude { return claude(message) }
        guard let id = message["id"], let method = message["method"]?.string else { return }
        let params = message["params"] ?? .null
        switch kind == .codex ? codex(method, params) : acp(method, params) {
        case .success(let result): emit(["jsonrpc": "2.0", "id": id, "result": result])
        case .failure(let error): emit(["jsonrpc": "2.0", "id": id, "error": ["code": .number(Double(error.code)), "message": .string(error.message)]])
        }
        if method == "turn/start" { finishCodexTurn(params["threadId"]?.string ?? "") }
    }

    private func reply() -> String { "resposta-\(kind.rawValue)-\(memory.nextTurn())" }

    private func claude(_ message: JSONValue) {
        guard message["type"]?.string == "user", let ref else { return }
        if missing {
            emit(["type": "result", "subtype": "error_during_execution", "is_error": true, "session_id": "x",
                  "errors": ["No conversation found with session ID: x"], "startup_failure_reason": "resume_target_not_found"])
            return close()
        }
        memory.receive(message["message"]?["content"]?.array?.first?["text"]?.string ?? message["message"]?["content"]?.string ?? "", in: ref)
        emit(["type": "assistant", "session_id": .string(ref), "parent_tool_use_id": .null, "uuid": .string(UUID().uuidString),
              "message": ["id": .string(UUID().uuidString), "content": [["type": "text", "text": .string(reply())]]]])
        emit(["type": "result", "subtype": "success", "is_error": false, "session_id": .string(ref), "result": ""])
    }

    private func codex(_ method: String, _ params: JSONValue) -> Result<JSONValue, JSONRPCError> {
        let thread = params["threadId"]?.string ?? ""
        switch method {
        case "initialize": return .success(["userAgent": "codex/0.179"])
        case "account/read": return .success(Fixture.json("account-chatgpt"))
        case "thread/start": return .success(["thread": ["id": .string(memory.open())]])
        case "thread/resume":
            return memory.resume(thread) ? .success(["thread": ["id": .string(thread)]])
                : .failure(JSONRPCError(code: -32600, message: "no rollout found for thread id \(thread)"))
        case "thread/inject_items":
            for item in params["items"]?.array ?? [] { memory.receive(item["content"]?.array?.first?["text"]?.string ?? "", in: thread) }
            return .success([:])
        case "turn/start":
            memory.receive(params["input"]?.array?.first?["text"]?.string ?? "", in: thread)
            let turn: JSONValue = ["id": .string("turno-\(UUID().uuidString)"), "status": "inProgress"]
            notify("turn/started", ["threadId": .string(thread), "turn": turn])
            return .success(["turn": turn])
        default: return .failure(JSONRPCError(code: -32601, message: "Method not found"))
        }
    }

    private func finishCodexTurn(_ thread: String) {
        notify("item/completed", ["threadId": .string(thread), "item": ["type": "agentMessage", "id": .string(UUID().uuidString), "text": .string(reply())]])
        notify("turn/completed", ["threadId": .string(thread), "turn": ["id": "t", "status": "completed"]])
    }

    private func acp(_ method: String, _ params: JSONValue) -> Result<JSONValue, JSONRPCError> {
        let session = params["sessionId"]?.string ?? ""
        switch method {
        case "initialize": return .success(["protocolVersion": 1, "agentCapabilities": ["loadSession": true]])
        case "session/new": return .success(["sessionId": .string(memory.open())])
        case "session/load":
            return memory.resume(session) ? .success([:]) : .failure(JSONRPCError(code: -32602, message: "Invalid params: session not found: \(session)"))
        case "session/set_model": return .success([:])
        case "session/prompt":
            memory.receive(params["prompt"]?.array?.first?["text"]?.string ?? "", in: session)
            notify("session/update", ["sessionId": .string(session), "update": [
                "sessionUpdate": "agent_message_chunk", "messageId": "m", "content": ["type": "text", "text": .string(reply())]]])
            return .success(["stopReason": "end_turn"])
        default: return .failure(JSONRPCError(code: -32601, message: "Method not found"))
        }
    }
}

/// Ida e volta entre os cinco agentes, com os conectores de verdade sobre CLIs simuladas.
@MainActor
@Suite("Matriz de troca entre os cinco agentes", .timeLimit(.minutes(1)))
struct AgentMatrixTests {
    enum Return: CaseIterable, Sendable { case sameApp, reopened, forgotten }

    struct Pair: Sendable, CustomTestStringConvertible {
        fileprivate let from: SyntheticCLI.Kind, to: SyntheticCLI.Kind
        var testDescription: String { "\(from.rawValue) → \(to.rawValue)" }
    }

    nonisolated static let pairs = SyntheticCLI.Kind.allCases.flatMap { from in SyntheticCLI.Kind.allCases.filter { $0 != from }.map { Pair(from: from, to: $0) } }

    private func connector(_ kind: SyntheticCLI.Kind, _ memory: NativeMemory) -> any AgentRuntimePort {
        let locator = ExecutableLocator(isExecutable: { $0.hasPrefix("/mock/") }, loginShellPath: { nil }, processPath: "/mock", home: "/mock")
        let runner = FakeCommandRunner(results: ["claude --version": CommandResult(exitCode: 0, stdout: "2.1.352 (Claude Code)\n", stderr: ""),
                                                 "codex --version": CommandResult(exitCode: 0, stdout: "codex-cli 0.179.0\n", stderr: "")])
        func acp(_ cli: AgentCLI) -> any AgentRuntimePort {
            ACPAgentConnector(cli, locator: locator, runner: RecordingCommandRunner(),
                              transportFactory: { _, args, _ in SyntheticCLI(kind, memory: memory, arguments: args) }, openTerminal: { _ in })
        }
        return switch kind {
        case .claude: ClaudeCodeConnector(locator: locator, runner: runner,
                                          transportFactory: { _, args, _ in SyntheticCLI(kind, memory: memory, arguments: args) }, openTerminal: { _ in })
        case .codex: CodexConnector(locator: locator, runner: runner,
                                    transportFactory: { _, args in SyntheticCLI(kind, memory: memory, arguments: args) }, openURL: { _ in })
        case .copilot: GitHubCopilotConnector(locator: locator, transportFactory: { _, args, _ in SyntheticCLI(kind, memory: memory, arguments: args) },
                                              openTerminal: { _ in })
        case .openCode: acp(.openCode)
        case .antigravity: acp(.antigravity)
        }
    }

    private func open(_ memories: [SyntheticCLI.Kind: NativeMemory]) -> (SessionsController, [SyntheticCLI.Kind: ConnectorID]) {
        let runtimes = memories.map { ($0.key, connector($0.key, $0.value)) }
        let byID = Dictionary(uniqueKeysWithValues: runtimes.map { ($0.1.providerID, $0.1) })
        return (SessionsController(runtimeResolver: { byID[$0] }), Dictionary(uniqueKeysWithValues: runtimes.map { ($0.0, $0.1.providerID) }))
    }

    @Test("20 direções: cada conversa nativa recebe cada mensagem uma vez", arguments: pairs, Return.allCases)
    func roundTrip(_ pair: Pair, _ way: Return) async throws {
        let memories = [pair.from: NativeMemory(), pair.to: NativeMemory()]
        let a = try #require(memories[pair.from]), b = try #require(memories[pair.to])
        var (sessions, ids) = open(memories)
        let id = sessions.createSession(project: "P", workingDirectory: "/simulado")

        func turn(_ kind: SyntheticCLI.Kind, _ text: String) async throws {
            let provider = try #require(ids[kind])
            sessions.setSelection(id, AgentSelection(providerID: provider, modelID: "modelo-\(kind.rawValue)"))
            sessions.updateDraft(id, text)
            #expect(sessions.send(id))
            await sessions.waitUntilIdle(id)
            let s = try #require(sessions.session(id))
            #expect(s.status == .completed && s.lastError == nil, "\(kind.rawValue): \(s.lastError?.message ?? "")")
        }
        func ref(_ kind: SyntheticCLI.Kind) -> String? {
            ids[kind].flatMap { sessions.session(id)?.binding(AgentAccountRef($0, .main))?.ref }
        }
        /// Quantas vezes a conversa nativa atual do agente recebeu cada texto.
        func counts(_ memory: NativeMemory, _ kind: SyntheticCLI.Kind, _ texts: [String]) -> [Int] {
            let text = memory.text(ref(kind))
            return texts.map { text.components(separatedBy: $0).count - 1 }
        }

        try await turn(pair.from, "pedido-um")
        let first = try #require(ref(pair.from))
        let replyA = "resposta-\(pair.from.rawValue)-1", replyB = "resposta-\(pair.to.rawValue)-1"
        try await turn(pair.to, "pedido-dois")
        #expect(counts(b, pair.to, ["pedido-um", replyA, "pedido-dois"]) == [1, 1, 1])

        switch way {
        case .sameApp: break
        case .reopened:
            let saved = PersistedState(sessions: sessions.sessions, selectedSessionID: id, preferences: Preferences())
            let state = try JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(saved)).preparedForRestore()
            (sessions, ids) = open(memories)
            sessions.restore(sessions: state.sessions, selected: id, favorites: [])
        case .forgotten:
            // A CLI apagou a conversa, e o processo que a tinha aberta já saiu.
            a.forgetAll()
            let saved = PersistedState(sessions: sessions.sessions, selectedSessionID: id, preferences: Preferences())
            (sessions, ids) = open(memories)
            sessions.restore(sessions: saved.preparedForRestore().sessions, selected: id, favorites: [])
        }

        try await turn(pair.from, "pedido-tres")
        if way == .forgotten {
            #expect(ref(pair.from) != first && a.count == 1 && a.resumed == [first])
            #expect(counts(a, pair.from, ["pedido-um", replyA, "pedido-dois", replyB, "pedido-tres"]) == [1, 1, 1, 1, 1])
        } else {
            #expect(ref(pair.from) == first && a.count == 1)
            // A própria resposta não volta para quem a escreveu.
            #expect(counts(a, pair.from, ["pedido-um", replyA, "pedido-dois", replyB, "pedido-tres"]) == [1, 0, 1, 1, 1])
        }

        let second = ref(pair.to)
        try await turn(pair.to, "pedido-quatro")
        #expect(ref(pair.to) == second && b.count == 1)
        #expect(counts(b, pair.to, ["pedido-um", replyA, "pedido-dois", replyB, "pedido-tres", "resposta-\(pair.from.rawValue)-2", "pedido-quatro"])
            == [1, 1, 1, 0, 1, 1, 1])

        // A conversa do app mostra cada mensagem uma vez, com o agente de cada turno.
        let s = try #require(sessions.session(id))
        let shown = s.messages.filter { $0.role != .system }
        #expect(shown.count == 8 && Set(shown.map(\.text)).count == 8)
        #expect(s.handoffs.allSatisfy { $0.state == .delivered || (way == .forgotten && $0.state == .failed) })
    }
}
