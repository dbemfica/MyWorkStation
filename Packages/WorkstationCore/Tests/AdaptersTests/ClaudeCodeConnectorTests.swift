import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// CLI `claude` simulada em modo stream-json: registra as linhas recebidas e responde por script.
final class FakeClaudeTransport: LineTransport, @unchecked Sendable {
    typealias Script = @Sendable (_ message: JSONValue, _ transport: FakeClaudeTransport) -> Void
    let incoming: AsyncStream<String>
    private let continuation: AsyncStream<String>.Continuation
    private let lock = NSLock()
    private var _sent: [JSONValue] = []
    private let script: Script

    init(script: @escaping Script) {
        (incoming, continuation) = AsyncStream<String>.makeStream(bufferingPolicy: .unbounded)
        self.script = script
    }

    var sent: [JSONValue] { lock.withLock { _sent } }

    func send(_ line: String) throws {
        let message = try JSONValue.parse(Data(line.utf8))
        lock.withLock { _sent.append(message) }
        if message["type"]?.string == "control_request", message["request"]?["subtype"]?.string == "initialize" {
            emit(["type": "control_response", "response": ["subtype": "success", "request_id": message["request_id"] ?? .null,
                                                           "response": Fixture.json("claude-initialize")]])
        }
        script(message, self)
    }

    func emit(_ message: JSONValue) { continuation.yield(String(decoding: try! message.data(), as: UTF8.self)) }
    func close() { continuation.finish() }
}

@Suite("Conector Claude Code (CLI simulada)")
struct ClaudeCodeConnectorTests {
    final class SpawnLog: @unchecked Sendable {
        private let lock = NSLock()
        private var _spawns: [(args: [String], cwd: String?, transport: FakeClaudeTransport)] = []
        var spawns: [(args: [String], cwd: String?, transport: FakeClaudeTransport)] { lock.withLock { _spawns } }
        func add(_ args: [String], _ cwd: String?, _ t: FakeClaudeTransport) { lock.withLock { _spawns.append((args, cwd, t)) } }
    }

    final class Harness: @unchecked Sendable {
        let commands = CommandRecorder()
        let log = SpawnLog()
        var spawns: [(args: [String], cwd: String?, transport: FakeClaudeTransport)] { log.spawns }
        let connector: ClaudeCodeConnector

        init(status: String = "claude-auth-claudeai", found: Bool = true, version: String = "2.1.352 (Claude Code)",
             script: @escaping FakeClaudeTransport.Script = { _, _ in }) {
            let commands = self.commands
            let log = self.log
            connector = ClaudeCodeConnector(
                locator: ExecutableLocator(isExecutable: { found && $0 == "/opt/homebrew/bin/claude" }, loginShellPath: { nil }, processPath: "", home: "/x"),
                runner: FakeCommandRunner(results: [
                    "claude --version": CommandResult(exitCode: 0, stdout: version + "\n", stderr: ""),
                    "claude auth status --json": CommandResult(exitCode: 0, stdout: String(decoding: try! Fixture.json(status).data(), as: UTF8.self), stderr: ""),
                ]),
                transportFactory: { path, args, cwd in
                    #expect(path == "/opt/homebrew/bin/claude")
                    let t = FakeClaudeTransport(script: script)
                    log.add(args, cwd, t)
                    return t
                },
                openTerminal: { commands.record($0) })
        }
    }

    final class CommandRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var _commands: [[String]] = []
        var commands: [[String]] { lock.withLock { _commands } }
        func record(_ c: [String]) { lock.withLock { _commands.append(c) } }
    }

    static func request(ref: String? = nil, model: String = "sonnet", effort: String? = "high") -> AgentTurnRequest {
        AgentTurnRequest(sessionID: SessionID(UUID(uuidString: "00000000-0000-0000-0000-0000000000c1")!), providerSessionRef: ref, text: "Olá",
                         selection: AgentSelection(providerID: ConnectorID("claude-code"), modelID: model, effort: effort),
                         context: [], workingDirectory: "/tmp/projeto")
    }

    /// Responde a cada mensagem do usuário com texto em streaming e um resultado de sucesso.
    static let replyScript: FakeClaudeTransport.Script = { message, t in
        guard message["type"]?.string == "user" else { return }
        t.emit(["type": "system", "subtype": "init", "session_id": "sess-1"])
        t.emit(["type": "stream_event", "parent_tool_use_id": .null, "session_id": "sess-1",
                "event": ["type": "content_block_delta", "delta": ["type": "text_delta", "text": "Oi"]]])
        t.emit(["type": "assistant", "parent_tool_use_id": .null, "session_id": "sess-1",
                "message": ["content": [["type": "text", "text": "Oi!"]]]])
        t.emit(["type": "result", "subtype": "success", "is_error": false, "session_id": "sess-1"])
    }

    @Test func missingToolIsReported() async {
        let h = Harness(found: false)
        #expect(await h.connector.checkPrerequisites() == .toolMissing(tool: "claude"))
    }

    @Test func readsClaudeAiLogin() async {
        let h = Harness()
        guard case .ready(let details) = await h.connector.currentState() else { Issue.record("esperava pronto"); return }
        #expect(details.account == "pessoa@exemplo.test (Claude Pro)")
        #expect(details.toolVersion == "2.1.352")
    }

    @Test func apiKeyLoginIsRejected() async {
        let h = Harness(status: "claude-auth-apikey")
        guard case .unavailable = await h.connector.currentState() else { Issue.record("esperava indisponível"); return }
    }

    @Test func loggedOutOpensOfficialLoginInTerminal() async {
        let h = Harness(status: "claude-auth-none")
        #expect(await h.connector.connect() == .loginRequired)
        #expect(h.commands.commands == [["/opt/homebrew/bin/claude", "auth", "login"]])
    }

    @Test func modelsComeFromInitialize() async throws {
        let h = Harness()
        let models = try await h.connector.availableModels()
        #expect(models.map(\.id) == ["opus", "sonnet"])
        #expect(models.first?.isDefault == true)
        #expect(models.first?.efforts == ["low", "medium", "high", "xhigh", "max"])
        #expect(models.first?.defaultEffort == "high")
    }

    @Test func turnStreamsTextAndCompletes() async throws {
        let h = Harness(script: Self.replyScript)
        var events: [AgentEvent] = []
        for try await e in h.connector.startTurn(Self.request()) { events.append(e) }
        guard case .accepted(_, let ref) = events.first else { Issue.record("esperava aceito: \(events)"); return }
        #expect(ref == "sess-1")
        #expect(events.dropFirst() == [.textDelta("Oi"), .messageCompleted("Oi!"), .completed])
        let spawn = try #require(h.spawns.first)
        #expect(spawn.cwd == "/tmp/projeto")
        #expect(spawn.args.contains("--permission-prompt-tool"))
        #expect(Array(spawn.args.suffix(6)).prefix(4) == ["--model", "sonnet", "--effort", "high"])
        #expect(spawn.args.contains("--session-id"))
        let user = try #require(spawn.transport.sent.first { $0["type"]?.string == "user" })
        #expect(user["message"]?["content"]?.array?.first?["text"]?.string == "Olá")
    }

    @Test func secondTurnReusesProcessAndModelChangeResumes() async throws {
        let h = Harness(script: Self.replyScript)
        for try await _ in h.connector.startTurn(Self.request()) {}
        for try await _ in h.connector.startTurn(Self.request(ref: "sess-1")) {}
        #expect(h.spawns.count == 1)
        for try await _ in h.connector.startTurn(Self.request(ref: "sess-1", model: "opus")) {}
        #expect(h.spawns.count == 2)
        let args = h.spawns[1].args
        #expect(args.suffix(2) == ["--resume", "sess-1"])
    }

    @Test func toolPermissionBecomesApprovalAndAnswerIsSent() async throws {
        let h = Harness(script: { message, t in
            if message["type"]?.string == "user" {
                t.emit(["type": "system", "subtype": "init", "session_id": "sess-1"])
                t.emit(["type": "control_request", "request_id": "perm-1", "request": [
                    "subtype": "can_use_tool", "tool_name": "Bash", "input": ["command": "ls"], "description": "Listar arquivos",
                    "permission_suggestions": [["type": "addRules", "behavior": "allow", "destination": "localSettings"]],
                ]])
            }
            if message["type"]?.string == "control_response" {
                t.emit(["type": "result", "subtype": "success", "is_error": false, "session_id": "sess-1"])
            }
        })
        var approval: ApprovalRequest?
        for try await e in h.connector.startTurn(Self.request()) {
            if case .approvalRequested(let a) = e {
                approval = a
                #expect(a.summary == "Executar `ls`")
                await h.connector.respond(to: a, decision: .approveForSession)
            }
        }
        #expect(approval != nil)
        let response = try #require(h.spawns.first?.transport.sent.first { $0["type"]?.string == "control_response" })
        #expect(response["response"]?["request_id"]?.string == "perm-1")
        #expect(response["response"]?["response"]?["behavior"]?.string == "allow")
        #expect(response["response"]?["response"]?["updatedPermissions"]?.array?.first?["destination"]?.string == "session")
    }

    @Test func interruptYieldsCancelled() async throws {
        let h = Harness(script: { message, t in
            if message["type"]?.string == "user" { t.emit(["type": "system", "subtype": "init", "session_id": "sess-1"]) }
            if message["request"]?["subtype"]?.string == "interrupt" {
                t.emit(["type": "result", "subtype": "error_during_execution", "is_error": true, "session_id": "sess-1"])
            }
        })
        var last: AgentEvent?
        for try await e in h.connector.startTurn(Self.request()) {
            if case .accepted(let runID, _) = e { await h.connector.cancelTurn(runID: runID) }
            last = e
        }
        #expect(last == .cancelled)
    }

    @Test func environmentDropsAnthropicCredentials() {
        let env = ClaudeCodeConnector.environment(["ANTHROPIC_API_KEY": "x", "CLAUDE_CODE_OAUTH_TOKEN": "y", "CLAUDECODE": "1", "HOME": "/h"])
        #expect(env == ["HOME": "/h"])
    }
}
