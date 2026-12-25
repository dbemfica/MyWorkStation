import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// Cada sessão mantém um processo `claude`. Ele fecha quando a sessão é apagada ou fica parada,
/// e o turno seguinte retoma a conversa com `--resume`.
@Suite("Processos parados do Claude Code")
struct ClaudeIdleProcessTests {
    /// Registra o encerramento, que a CLI simulada comum não conta.
    final class Transport: LineTransport, @unchecked Sendable {
        let inner: FakeClaudeTransport
        private let lock = NSLock()
        private var _closed = false
        var closed: Bool { lock.withLock { _closed } }
        var incoming: AsyncStream<String> { inner.incoming }
        init(_ script: @escaping FakeClaudeTransport.Script) { inner = FakeClaudeTransport(script: script) }
        func send(_ line: String) throws { try inner.send(line) }
        func close() { lock.withLock { _closed = true }; inner.close() }
    }

    final class Harness: @unchecked Sendable {
        private let lock = NSLock()
        private var _spawns: [(args: [String], transport: Transport)] = []
        var spawns: [(args: [String], transport: Transport)] { lock.withLock { _spawns } }
        private(set) var connector: ClaudeCodeConnector!

        init(idleLimit: Duration, script: @escaping FakeClaudeTransport.Script) {
            connector = ClaudeCodeConnector(
                locator: ExecutableLocator(isExecutable: { $0 == "/opt/homebrew/bin/claude" }, loginShellPath: { nil }, processPath: "", home: "/x"),
                runner: FakeCommandRunner(results: ["claude --version": CommandResult(exitCode: 0, stdout: "2.1.352 (Claude Code)\n", stderr: "")]),
                transportFactory: { [weak self] _, args, _ in
                    let t = Transport(script)
                    self?.lock.withLock { self?._spawns.append((args, t)) }
                    return t
                },
                idleLimit: idleLimit, openTerminal: { _ in })
        }

        func turn(ref: String? = nil) async throws {
            for try await _ in connector.startTurn(ClaudeCodeConnectorTests.request(ref: ref)) {}
        }

        func waitUntil(_ condition: () -> Bool) async {
            for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
        }
    }

    private let session = ClaudeCodeConnectorTests.request().sessionID

    @Test("sessão parada fecha o processo, e o próximo turno retoma a conversa")
    func idleSessionClosesAndResumes() async throws {
        let h = Harness(idleLimit: .milliseconds(30), script: ClaudeCodeConnectorTests.replyScript)
        try await h.turn()
        await h.waitUntil { h.spawns[0].transport.closed }
        #expect(h.spawns[0].transport.closed)
        try await h.turn(ref: "sess-1")
        #expect(h.spawns.count == 2)
        let args = h.spawns[1].args
        #expect(args[try #require(args.firstIndex(of: "--resume")) + 1] == "sess-1")
    }

    @Test("turno em andamento não é encerrado pela espera do turno anterior")
    func runningTurnIsNeverClosed() async throws {
        let turns = OSAllocatedCounter()
        let h = Harness(idleLimit: .milliseconds(30), script: { message, t in
            guard message["type"]?.string == "user" else { return }
            if turns.next() == 1 { ClaudeCodeConnectorTests.replyScript(message, t) }
        })
        try await h.turn()
        let second = Task { try await h.turn(ref: "sess-1") }
        await h.waitUntil { turns.value == 2 }
        // Bem além do limite da sessão parada.
        try await Task.sleep(for: .milliseconds(150))
        #expect(h.spawns.count == 1)
        #expect(!h.spawns[0].transport.closed)
        await h.connector.closeSession(sessionID: session)
        _ = try? await second.value
    }

    @Test("processo com comando em segundo plano continua aberto")
    func backgroundCommandKeepsTheProcess() async throws {
        let h = Harness(idleLimit: .milliseconds(30), script: { message, t in
            guard message["type"]?.string == "user" else { return }
            t.emit(["type": "assistant", "parent_tool_use_id": .null, "session_id": "sess-1",
                    "message": ["content": [["type": "tool_use", "id": "t1", "name": "Bash",
                                             "input": ["command": "npm run dev", "run_in_background": true]]]]])
            t.emit(["type": "result", "subtype": "success", "is_error": false, "session_id": "sess-1"])
        })
        try await h.turn()
        try await Task.sleep(for: .milliseconds(150))
        #expect(!h.spawns[0].transport.closed)
    }

    @Test("apagar a sessão fecha o processo na hora, mesmo com turno em andamento", arguments: [true, false])
    func closingTheSessionEndsTheProcess(running: Bool) async throws {
        let script: FakeClaudeTransport.Script = { message, t in
            if !running { ClaudeCodeConnectorTests.replyScript(message, t) }
        }
        let h = Harness(idleLimit: .seconds(900), script: script)
        let turn = Task { try await h.turn() }
        if running {
            await h.waitUntil { (h.spawns.first?.transport.inner.sent ?? []).contains { $0["type"]?.string == "user" } }
        } else {
            try await turn.value
        }
        await h.connector.closeSession(sessionID: session)
        #expect(h.spawns.first?.transport.closed == true)
        turn.cancel()
    }
}

final class OSAllocatedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func next() -> Int { lock.withLock { count += 1; return count } }
}
