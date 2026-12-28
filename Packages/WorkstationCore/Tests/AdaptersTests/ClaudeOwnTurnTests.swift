import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// O Claude Code retoma a conversa sozinho quando algo que deixou em segundo plano termina.
@Suite("Turnos iniciados pelo Claude Code")
struct ClaudeOwnTurnTests {
    private typealias Harness = ClaudeIdleProcessTests.Harness
    private let session = ClaudeCodeConnectorTests.request().sessionID

    private static func text(_ text: String) -> JSONValue {
        ["type": "assistant", "parent_tool_use_id": .null, "session_id": "sess-1", "uuid": "u-1",
         "message": ["content": [["type": "text", "text": .string(text)]]]]
    }
    private static let result: JSONValue = ["type": "result", "subtype": "success", "is_error": false, "session_id": "sess-1"]
    private static func tasks(_ tasks: [JSONValue]) -> JSONValue {
        ["type": "system", "subtype": "background_tasks_changed", "session_id": "sess-1", "tasks": .array(tasks)]
    }
    private static let download: JSONValue = ["task_id": "t1", "task_type": "local_bash", "description": "Baixar"]
    private static let permission: JSONValue = ["type": "control_request", "request_id": "perm-1", "request": [
        "subtype": "can_use_tool", "tool_name": "Bash", "tool_use_id": "tool-1", "input": ["command": "ls"]]]

    private func controls(_ h: Harness, _ subtype: String) -> [JSONValue] {
        h.spawns.flatMap(\.transport.inner.sent).filter { $0["request"]?["subtype"]?.string == subtype }
    }

    @Test func anAnswerAfterTheTurnOpensAnotherOne() async throws {
        let h = Harness(idleLimit: .seconds(900), script: ClaudeCodeConnectorTests.replyScript)
        let log = SignalLog(h.connector)
        try await h.turn()
        let t = h.spawns[0].transport.inner
        // Avisos da CLI não são trabalho do agente.
        t.emit(["type": "system", "subtype": "task_notification", "session_id": "sess-1", "task_id": "t1"])
        t.emit(["type": "system", "subtype": "init", "session_id": "sess-1"])
        t.emit(Self.text("O download acabou."))
        t.emit(Self.result)
        await log.waitUntil { $0.turns.first?.isFinished == true }
        let turn = try #require(log.turns.first)
        #expect(log.turns.count == 1)
        #expect(turn.session == session)
        #expect(turn.events.first?.acceptedRun != nil)
        #expect(turn.events.dropFirst() == [.messageCompleted("O download acabou."), .checkpoint("u-1"), .completed])
        #expect(h.spawns.count == 1)
    }

    @Test func approvalOutsideTheTurnReachesTheUser() async throws {
        let h = Harness(idleLimit: .seconds(900), script: ClaudeCodeConnectorTests.replyScript)
        let log = SignalLog(h.connector)
        try await h.turn()
        h.spawns[0].transport.inner.emit(Self.permission)
        await log.waitUntil { ($0.turns.first?.events.count ?? 0) == 2 }
        guard case .approvalRequested(let approval)? = log.turns.first?.events.last else { Issue.record("esperava a aprovação"); return }
        await h.connector.respond(to: approval, decision: .approve)
        let answer = h.spawns[0].transport.inner.sent.last { $0["type"]?.string == "control_response" }
        #expect(answer?["response"]?["response"]?["behavior"]?.string == "allow")
    }

    @Test func theUserCanInterruptTheTurn() async throws {
        let h = Harness(idleLimit: .seconds(900), script: ClaudeCodeConnectorTests.replyScript)
        let log = SignalLog(h.connector)
        try await h.turn()
        h.spawns[0].transport.inner.emit(Self.text("Vou continuar"))
        await log.waitUntil { ($0.turns.first?.events.count ?? 0) == 2 }
        await h.connector.cancelTurn(runID: try #require(log.turns.first?.events.first?.acceptedRun))
        #expect(controls(h, "interrupt").count == 1)
        h.spawns[0].transport.inner.emit(Self.result)
        await log.waitUntil { $0.turns.first?.isFinished == true }
        #expect(log.turns.first?.events.last == .cancelled)
    }

    /// A mensagem espera o fim do turno do agente e recebe o que falta dele, sem encerrar o processo.
    @Test(arguments: ["sonnet", "opus"])
    func aMessageDuringTheTurnWaitsForItsEnd(model: String) async throws {
        let h = Harness(idleLimit: .seconds(900), script: ClaudeCodeConnectorTests.replyScript)
        let log = SignalLog(h.connector)
        try await h.turn()
        let first = h.spawns[0].transport.inner
        first.emit(Self.text("Acabou."))
        await log.waitUntil { ($0.turns.first?.events.count ?? 0) == 2 }
        let connector = h.connector!
        let events = Task {
            var events: [AgentEvent] = []
            for try await e in connector.startTurn(ClaudeCodeConnectorTests.request(ref: "sess-1", model: model)) { events.append(e) }
            return events
        }
        await log.waitUntil { $0.turns.first?.isFinished == true }
        #expect(first.sent.filter { $0["type"]?.string == "user" }.count == 1)
        #expect(!h.spawns[0].transport.closed)
        first.emit(Self.text("E validei."))
        first.emit(Self.result)
        let received = try await events.value
        #expect(received.compactMap(\.acceptedRun).count == 1)
        #expect(received.first?.acceptedRun != nil)
        #expect(received.filter { $0 == .completed }.count == 1)
        let texts = received.compactMap { if case .messageCompleted(let text) = $0 { text } else { nil } }
        #expect(texts == ["E validei.", "Oi!"])
        // Outro modelo pede outro processo, mas só depois do turno do agente.
        #expect(h.spawns.count == (model == "sonnet" ? 1 : 2))
    }

    @Test func theTaskListIsPublishedAndHoldsTheProcess() async throws {
        let h = Harness(idleLimit: .milliseconds(30), script: { message, t in
            guard message["type"]?.string == "user" else { return }
            t.emit(Self.tasks([Self.download, ["task_id": "t2", "description": "Interno", "ambient": true]]))
            t.emit(Self.text("Aviso depois."))
            t.emit(Self.result)
        })
        let log = SignalLog(h.connector)
        try await h.turn()
        await log.waitUntil { !$0.tasks.isEmpty }
        #expect(log.tasks.map { $0.map(\.id) } == [["t1"]])
        #expect(log.tasks.first?.first?.title == "Baixar")
        try await Task.sleep(for: .milliseconds(150))
        #expect(!h.spawns[0].transport.closed)
        h.spawns[0].transport.inner.emit(Self.tasks([]))
        await h.waitUntil { h.spawns[0].transport.closed }
        #expect(h.spawns[0].transport.closed)
        #expect(log.tasks.map { $0.map(\.id) } == [["t1"], []])
        #expect(log.turns.isEmpty)
    }

    @Test func stoppingAsksTheCLIToEndEachTask() async throws {
        let h = Harness(idleLimit: .seconds(900), script: { message, t in
            guard message["type"]?.string == "user" else { return }
            t.emit(Self.tasks([Self.download]))
            t.emit(Self.result)
        })
        try await h.turn()
        await h.connector.stopBackgroundTasks(sessionID: session)
        #expect(controls(h, "stop_task").map { $0["request"]?["task_id"]?.string } == ["t1"])
    }

    @Test func aClosedProcessLeavesNoTasks() async throws {
        let h = Harness(idleLimit: .seconds(900), script: { message, t in
            guard message["type"]?.string == "user" else { return }
            t.emit(Self.tasks([Self.download]))
            t.emit(Self.result)
        })
        let log = SignalLog(h.connector)
        try await h.turn()
        h.spawns[0].transport.inner.close()
        await log.waitUntil { $0.tasks.count == 2 }
        #expect(log.tasks.last == [])
    }
}
