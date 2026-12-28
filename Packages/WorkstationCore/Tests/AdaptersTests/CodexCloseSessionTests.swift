import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// `closeSession` interrompe o turno da sessão no `codex app-server`, que é um processo único para todas elas.
@Suite("Codex: encerrar a sessão")
struct CodexCloseSessionTests {
    typealias Harness = CodexConnectorTests.Harness

    /// Lê o fluxo em segundo plano, para um teste que falha não ficar esperando o fim do turno.
    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var _events: [AgentEvent] = []
        private var _finished = false
        private var task: Task<Void, Never>?
        var events: [AgentEvent] { lock.withLock { _events } }
        var finished: Bool { lock.withLock { _finished } }

        init(_ stream: AsyncThrowingStream<AgentEvent, Error>) {
            task = Task { [weak self] in
                do { for try await event in stream { self?.add(event) } } catch {}
                self?.finish()
            }
        }

        private func add(_ event: AgentEvent) { lock.withLock { _events.append(event) } }
        private func finish() { lock.withLock { _finished = true } }
        func cancel() { task?.cancel() }
        var wasAccepted: Bool { events.contains { if case .accepted = $0 { true } else { false } } }
    }

    private func wait(_ condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    /// Tempo para um envio indevido aparecer.
    private func settle() async { try? await Task.sleep(for: .milliseconds(80)) }

    /// Cada `thread/start` devolve T1, T2…; cada `turn/start`, o turno da thread: U-T1, U-T2…
    private func harness() -> Harness {
        let h = Harness()
        h.transport.on("thread/start") { [weak transport = h.transport] _, _ in
            ["thread": ["id": .string("T\(transport?.sent("thread/start").count ?? 0)")]]
        }
        h.transport.on("turn/start") { _, params in
            ["turn": ["id": .string("U-" + (params["threadId"]?.string ?? "")), "status": "inProgress", "items": []]]
        }
        h.transport.on("turn/interrupt", result: [:])
        return h
    }

    private func start(_ h: Harness, _ session: SessionID, ref: String? = nil, command: AgentCommand? = nil) -> Recorder {
        Recorder(h.connector.startTurn(AgentTurnRequest(
            sessionID: session, providerSessionRef: ref, text: "Oi",
            selection: AgentSelection(providerID: ConnectorID("codex"), modelID: "gpt-5.5"),
            context: [], workingDirectory: "/tmp/projeto", command: command)))
    }

    private func running(_ h: Harness, _ session: SessionID) async -> Recorder {
        let recorder = start(h, session)
        await wait { recorder.wasAccepted }
        return recorder
    }

    private func turn(_ h: Harness, _ method: String, _ thread: String, _ turn: String, _ status: String) {
        h.transport.notify(method, ["threadId": .string(thread), "turn": ["id": .string(turn), "status": .string(status), "items": []]])
    }

    private func reply(_ h: Harness, to method: String, _ result: JSONValue) throws {
        let id = try #require(h.transport.sent(method).last?["id"])
        h.transport.emit(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private func response(_ h: Harness, _ id: JSONValue) -> JSONValue? {
        h.transport.sent.first { $0["id"] == id && $0["method"] == nil }?["result"]
    }

    @Test func runningTurnIsInterrupted() async {
        let h = harness(), session = SessionID()
        let recorder = await running(h, session)
        await h.connector.closeSession(sessionID: session)
        #expect(h.transport.sent("turn/interrupt").map { $0["params"] } == [["threadId": "T1", "turnId": "U-T1"]])
        await wait { recorder.finished }
        #expect(recorder.finished)
    }

    @Test func otherSessionsKeepRunning() async {
        let h = harness(), closed = SessionID(), kept = SessionID()
        _ = await running(h, closed)
        let other = await running(h, kept)
        await h.connector.closeSession(sessionID: closed)
        #expect(h.transport.sent("turn/interrupt").map { $0["params"]?["threadId"] } == ["T1"])
        turn(h, "turn/completed", "T1", "U-T1", "interrupted")
        turn(h, "turn/completed", "T2", "U-T2", "completed")
        await wait { other.finished }
        #expect(other.events.last == .completed)
        #expect(h.transport.sent("initialize").count == 1)
    }

    @Test func pendingApprovalAndQuestionAreRefusedBeforeTheInterrupt() async throws {
        let h = harness(), session = SessionID()
        let recorder = await running(h, session)
        h.transport.serverRequest(id: 41, "item/commandExecution/requestApproval",
                                  ["threadId": "T1", "turnId": "U-T1", "itemId": "C1", "command": "swift test"])
        h.transport.serverRequest(id: 42, "item/tool/requestUserInput",
                                  ["threadId": "T1", "turnId": "U-T1", "itemId": "Q1",
                                   "questions": [["id": "banco", "header": "Banco", "question": "Qual banco?", "options": []]]])
        await wait { recorder.events.count >= 3 }
        await h.connector.closeSession(sessionID: session)
        #expect(response(h, 41) == ["decision": "decline"])
        #expect(response(h, 42) == ["answers": [:]])
        #expect(h.transport.sent.last?["method"]?.string == "turn/interrupt")
    }

    @Test func requestsArrivingAfterTheCloseAreRefused() async {
        let h = harness(), session = SessionID()
        _ = await running(h, session)
        await h.connector.closeSession(sessionID: session)
        h.transport.serverRequest(id: 41, "item/fileChange/requestApproval", ["threadId": "T1", "turnId": "U-T1", "itemId": "C1"])
        h.transport.serverRequest(id: 42, "item/tool/requestUserInput", ["threadId": "T1", "turnId": "U-T1", "itemId": "Q1", "questions": []])
        await wait { response(h, 42) != nil }
        #expect(response(h, 41) == ["decision": "decline"])
        #expect(response(h, 42) == ["answers": [:]])
    }

    @Test func closingWhileTheThreadOpensSendsNoTurn() async throws {
        let h = harness(), session = SessionID()
        h.transport.on("thread/start") { _, _ in JSONValue?.none }
        let recorder = start(h, session)
        await h.transport.waitFor("thread/start")
        await h.connector.closeSession(sessionID: session)
        try reply(h, to: "thread/start", ["thread": ["id": "T1"]])
        await wait { recorder.finished }
        await settle()
        #expect(recorder.finished)
        #expect(!recorder.wasAccepted)
        #expect(h.transport.sent("turn/start").isEmpty)
        #expect(h.transport.sent("turn/interrupt").isEmpty)
    }

    @Test(arguments: [true, false])
    func closingWhileTheTurnStartsInterruptsItOnce(notificationFirst: Bool) async throws {
        let h = harness(), session = SessionID()
        h.transport.on("turn/start") { _, _ in JSONValue?.none }
        let recorder = start(h, session)
        await h.transport.waitFor("turn/start")
        await h.connector.closeSession(sessionID: session)
        #expect(h.transport.sent("turn/interrupt").isEmpty)
        if notificationFirst { turn(h, "turn/started", "T1", "U1", "inProgress"); await h.transport.waitFor("turn/interrupt") }
        try reply(h, to: "turn/start", ["turn": ["id": "U1", "status": "inProgress", "items": []]])
        await h.transport.waitFor("turn/interrupt")
        if !notificationFirst { turn(h, "turn/started", "T1", "U1", "inProgress") }
        await settle()
        #expect(h.transport.sent("turn/interrupt").map { $0["params"] } == [["threadId": "T1", "turnId": "U1"]])
        #expect(!recorder.wasAccepted)
    }

    /// Apagar a sessão cancela a leitura do fluxo; o aviso de encerramento pode chegar antes de o turno se registrar.
    @Test func cancelledReaderInterruptsTheTurnThatWasStarting() async throws {
        let h = harness(), session = SessionID()
        h.transport.on("turn/start") { _, _ in JSONValue?.none }
        let recorder = start(h, session)
        await h.transport.waitFor("turn/start")
        recorder.cancel()
        await wait { recorder.finished }
        try reply(h, to: "turn/start", ["turn": ["id": "U1", "status": "inProgress", "items": []]])
        await h.transport.waitFor("turn/interrupt")
        #expect(h.transport.sent("turn/interrupt").count == 1)
    }

    static let thread = "01a290ff-aba0-7c93-8f7b-99c89d8b2e6d"

    /// A compactação só informa o turno por `turn/started`.
    @Test func compactionIsInterruptedWhenItsTurnStarts() async {
        let h = harness(), session = SessionID()
        h.transport.on("thread/resume", result: ["thread": ["id": .string(Self.thread)]])
        h.transport.on("thread/compact/start", result: [:])
        _ = start(h, session, ref: Self.thread, command: .compact)
        await h.transport.waitFor("thread/compact/start")
        await settle()
        await h.connector.closeSession(sessionID: session)
        turn(h, "turn/started", Self.thread, "C1", "inProgress")
        await h.transport.waitFor("turn/interrupt")
        #expect(h.transport.sent("turn/interrupt").map { $0["params"]?["turnId"] } == ["C1"])
    }

    @Test func activeGoalIsPausedBeforeTheInterrupt() async {
        let h = harness(), session = SessionID()
        h.transport.on("thread/goal/set", result: [:])
        let recorder = await running(h, session)
        h.transport.notify("thread/goal/updated", ["threadId": "T1", "turnId": "U-T1", "goal": ["objective": "testes passam", "status": "active"]])
        await wait { recorder.events.count >= 2 }
        await h.connector.closeSession(sessionID: session)
        #expect(h.transport.sent.compactMap { $0["method"]?.string }.suffix(2) == ["thread/goal/set", "turn/interrupt"])
        #expect(h.transport.sent("thread/goal/set").first?["params"] == ["threadId": "T1", "origin": "user", "status": "paused"])
    }

    @Test func goalBeingSetIsPausedWhenTheAnswerArrives() async throws {
        let h = harness(), session = SessionID()
        h.transport.on("thread/resume", result: ["thread": ["id": .string(Self.thread)]])
        h.transport.on("thread/goal/set") { _, params in params["status"]?.string == "active" ? JSONValue?.none : [:] }
        _ = start(h, session, ref: Self.thread, command: .goal(.set("testes passam")))
        await h.transport.waitFor("thread/goal/set")
        await h.connector.closeSession(sessionID: session)
        try reply(h, to: "thread/goal/set", ["goal": ["objective": "testes passam", "status": "active"]])
        await h.transport.waitFor("thread/goal/set", count: 2)
        #expect(h.transport.sent("thread/goal/set").last?["params"]?["status"] == "paused")
    }

    @Test func nothingToCloseSendsNothing() async {
        let h = harness(), session = SessionID()
        await h.connector.closeSession(sessionID: session)
        #expect(h.transport.sent.isEmpty)

        let recorder = await running(h, session)
        turn(h, "turn/completed", "T1", "U-T1", "completed")
        await wait { recorder.finished }
        let idle = h.transport.sent.count
        await h.connector.closeSession(sessionID: session)
        #expect(h.transport.sent.count == idle)

        _ = await running(h, session)
        await h.connector.closeSession(sessionID: session)
        await h.connector.closeSession(sessionID: session)
        #expect(h.transport.sent("turn/interrupt").count == 1)
    }

    /// O fim atrasado do turno interrompido não pode terminar o turno novo, nem na mesma thread.
    @Test func sameSessionRunsANewTurnAfterwards() async {
        let h = harness(), session = SessionID()
        h.transport.on("thread/start", result: ["thread": ["id": .string(Self.thread)]])
        h.transport.on("thread/resume", result: ["thread": ["id": .string(Self.thread)]])
        h.transport.on("turn/start") { [weak transport = h.transport] _, _ in
            ["turn": ["id": .string("U\(transport?.sent("turn/start").count ?? 0)"), "status": "inProgress", "items": []]]
        }
        _ = await running(h, session)
        await h.connector.closeSession(sessionID: session)

        let second = start(h, session, ref: Self.thread)
        await wait { second.wasAccepted }
        turn(h, "turn/completed", Self.thread, "U1", "interrupted")
        h.transport.notify("item/agentMessage/delta", ["threadId": .string(Self.thread), "turnId": "U2", "itemId": "I1", "delta": "Olá"])
        turn(h, "turn/completed", Self.thread, "U2", "completed")
        await wait { second.finished }
        #expect(second.events == [.accepted(runID: RunID("U2"), providerSessionRef: Self.thread), .textDelta("Olá"), .completed])
        #expect(h.transport.sent("thread/resume").count == 1)
        #expect(h.transport.sent("turn/interrupt").count == 1)
    }
}
