import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// Com um objetivo ativo, o Codex abre turnos sem um `turn/start` do app.
@Suite("Turnos iniciados pelo Codex")
struct CodexOwnTurnTests {
    typealias Harness = CodexConnectorTests.Harness
    private let session = SessionID()

    private func harness() -> Harness {
        let h = Harness()
        h.transport.on("thread/start", result: ["thread": ["id": "T1"]])
        h.transport.on("turn/start") { [weak transport = h.transport] _, _ in
            ["turn": ["id": .string("U\(transport?.sent("turn/start").count ?? 0)"), "status": "inProgress", "items": []]]
        }
        h.transport.on("turn/interrupt", result: [:])
        h.transport.on("thread/goal/set", result: [:])
        return h
    }

    private func collect(_ h: Harness, ref: String? = nil) -> Task<[AgentEvent], Error> {
        let stream = h.connector.startTurn(AgentTurnRequest(
            sessionID: session, providerSessionRef: ref, text: "Oi", selection: AgentSelection(providerID: ConnectorID("codex"), modelID: "gpt-5.5"),
            context: [], workingDirectory: "/tmp/projeto"))
        return Task {
            var events: [AgentEvent] = []
            for try await event in stream { events.append(event) }
            return events
        }
    }

    private func turn(_ h: Harness, _ method: String, _ id: String, _ status: String = "completed", thread: String = "T1") {
        h.transport.notify(method, ["threadId": .string(thread), "turn": ["id": .string(id), "status": .string(status), "items": []]])
    }

    private func say(_ h: Harness, _ text: String, _ turn: String) {
        h.transport.notify("item/completed", ["threadId": "T1", "turnId": .string(turn),
                                              "item": ["type": "agentMessage", "id": .string("m-\(text)"), "text": .string(text)]])
    }

    private func goal(_ h: Harness, _ status: String) {
        h.transport.notify("thread/goal/updated", ["threadId": "T1", "turnId": .null, "goal": ["objective": "testes passam", "status": .string(status)]])
    }

    /// Primeiro turno, do usuário, que deixa o objetivo ativo.
    private func firstTurn(_ h: Harness, goal status: String? = "active") async throws {
        let events = collect(h)
        await h.transport.waitFor("turn/start")
        if let status { goal(h, status) }
        turn(h, "turn/completed", "U1")
        _ = try await events.value
    }

    private func wait(_ condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func theNextGoalTurnReachesTheSession() async throws {
        let h = harness(), log = SignalLog(h.connector)
        try await firstTurn(h)
        turn(h, "turn/started", "G2", "inProgress")
        say(h, "Mais um passo.", "G2")
        turn(h, "turn/completed", "G2")
        await log.waitUntil { $0.turns.first?.isFinished == true }
        #expect(log.turns.map(\.session) == [session])
        #expect(log.turns.first?.events == [.accepted(runID: RunID("G2"), providerSessionRef: "T1"), .messageCompleted("Mais um passo."), .completed])
    }

    @Test func threadsWithoutASessionAreIgnored() async throws {
        let h = harness(), log = SignalLog(h.connector)
        try await firstTurn(h, goal: nil)
        turn(h, "turn/started", "X1", "inProgress", thread: "outra")
        try await Task.sleep(for: .milliseconds(80))
        #expect(log.turns.isEmpty)
        #expect(log.tasks.isEmpty)
    }

    @Test func anActiveGoalCountsAsBackgroundWork() async throws {
        let h = harness(), log = SignalLog(h.connector)
        try await firstTurn(h)
        #expect(log.tasks.map { $0.map(\.title) } == [["testes passam"]])
        goal(h, "complete")
        await log.waitUntil { $0.tasks.count == 2 }
        #expect(log.tasks.last == [])
        #expect(log.goals == [SessionGoal(objective: "testes passam", status: .complete)])
    }

    @Test func stoppingBetweenTurnsPausesTheGoal() async throws {
        let h = harness(), log = SignalLog(h.connector)
        try await firstTurn(h)
        await h.connector.stopBackgroundTasks(sessionID: session)
        #expect(h.transport.sent("thread/goal/set").map { $0["params"]?["status"]?.string } == ["paused"])
        await log.waitUntil { $0.tasks.last == [] }
        #expect(log.tasks.last == [])
    }

    /// Sem a pausa antes, o Codex abriria outro turno logo depois da interrupção.
    @Test func cancellingATurnPausesTheGoalFirst() async throws {
        let h = harness(), log = SignalLog(h.connector)
        try await firstTurn(h)
        turn(h, "turn/started", "G2", "inProgress")
        await log.waitUntil { $0.turns.count == 1 }
        await h.connector.cancelTurn(runID: RunID("G2"))
        #expect(h.transport.sent.compactMap { $0["method"]?.string }.suffix(2) == ["thread/goal/set", "turn/interrupt"])
    }

    @Test func aMessageDuringTheTurnWaitsForItsEnd() async throws {
        let h = harness(), log = SignalLog(h.connector)
        try await firstTurn(h)
        turn(h, "turn/started", "G2", "inProgress")
        await log.waitUntil { $0.turns.count == 1 }
        let events = collect(h)
        await log.waitUntil { $0.turns.first?.isFinished == true }
        try await Task.sleep(for: .milliseconds(50))
        #expect(h.transport.sent("turn/start").count == 1)
        say(h, "Fim do passo.", "G2")
        turn(h, "turn/completed", "G2")
        await h.transport.waitFor("turn/start", count: 2)
        say(h, "Resposta.", "U2")
        turn(h, "turn/completed", "U2")
        let watchdog = Task { try await Task.sleep(for: .seconds(5)); h.transport.close() }
        let received = try await events.value
        watchdog.cancel()
        #expect(received.compactMap(\.acceptedRun) == [RunID("G2"), RunID("U2")])
        #expect(received.compactMap { if case .messageCompleted(let text) = $0 { text } else { nil } } == ["Fim do passo.", "Resposta."])
        #expect(received.filter { $0 == .completed }.count == 1)
    }

    @Test func closingTheSessionWhileAMessageWaitsEndsBoth() async throws {
        let h = harness(), log = SignalLog(h.connector)
        try await firstTurn(h)
        turn(h, "turn/started", "G2", "inProgress")
        await log.waitUntil { $0.turns.count == 1 }
        let events = collect(h)
        await log.waitUntil { $0.turns.first?.isFinished == true }
        let watchdog = Task { try await Task.sleep(for: .seconds(5)); h.transport.close() }
        await h.connector.closeSession(sessionID: session)
        #expect(try await events.value.last == .cancelled)
        watchdog.cancel()
        #expect(h.transport.sent("turn/start").count == 1)
        #expect(h.transport.sent("turn/interrupt").last?["params"]?["turnId"] == "G2")
    }

    /// Apagar a sessão entre dois turnos não pode deixar o objetivo rodando.
    @Test func closingBetweenTurnsPausesTheGoal() async throws {
        let h = harness(), log = SignalLog(h.connector)
        try await firstTurn(h)
        await h.connector.closeSession(sessionID: session)
        #expect(h.transport.sent("thread/goal/set").map { $0["params"]?["status"]?.string } == ["paused"])
        turn(h, "turn/started", "G2", "inProgress")
        await h.transport.waitFor("turn/interrupt")
        #expect(h.transport.sent("turn/interrupt").count == 1)
        #expect(log.turns.isEmpty)
    }

    @Test func aClosedProcessLeavesNoTasks() async throws {
        let h = harness(), log = SignalLog(h.connector)
        try await firstTurn(h)
        h.transport.close()
        await log.waitUntil { $0.tasks.count == 2 }
        #expect(log.tasks.last == [])
    }
}
