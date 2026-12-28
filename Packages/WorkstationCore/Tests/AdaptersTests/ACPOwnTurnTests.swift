import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// O OpenCode termina o turno com o comando em segundo plano e responde depois, fora do `session/prompt`.
/// O Copilot e o Antigravity seguram o turno até a tarefa acabar, e o processo deles fecha como antes.
@Suite("Turnos iniciados pelo agente via ACP")
struct ACPOwnTurnTests {
    private final class Transport: LineTransport, @unchecked Sendable {
        let inner = FakeLineTransport()
        private let lock = NSLock()
        private var _closed = false
        var closed: Bool { lock.withLock { _closed } }
        var incoming: AsyncStream<String> { inner.incoming }
        func send(_ line: String) throws { try inner.send(line) }
        func close() { lock.withLock { _closed = true }; inner.close() }
        func update(_ update: JSONValue) { inner.notify("session/update", ["sessionId": "s1", "update": update]) }
        func say(_ text: String) {
            update(["sessionUpdate": "agent_message_chunk", "messageId": .string("m-\(text)"), "content": ["type": "text", "text": .string(text)]])
        }
    }

    /// Conector com processos simulados e o fim das tarefas sob controle do teste.
    private final class Harness: @unchecked Sendable {
        private let lock = NSLock()
        private var _transports: [Transport] = []
        private var exits: [Int32: @Sendable () -> Void] = [:]
        private(set) var agent: ACPAgentConnector!
        let session = SessionID()
        var transports: [Transport] { lock.withLock { _transports } }

        /// `jobs`: processos que cada `session/prompt`, na ordem, deixa rodando.
        init(_ cli: AgentCLI = .openCode, jobs: [[Int32]] = [[42]],
             timing: ACPBackgroundTiming = ACPBackgroundTiming(quiet: .milliseconds(40), resume: .milliseconds(150), limit: .seconds(60))) {
            let prompts = OSAllocatedCounter()
            agent = ACPAgentConnector(
                cli, locator: ExecutableLocator(isExecutable: { $0.hasPrefix("/mock/") }, loginShellPath: { nil }, processPath: "/mock", home: "/mock"),
                runner: RecordingCommandRunner(), timing: timing,
                watchExit: { [weak self] pid, handler in
                    self?.lock.withLock { self?.exits[pid] = handler }
                    return {}
                },
                launch: { [weak self] _, _, _, _ in
                    let t = Transport()
                    t.inner.on("initialize", result: ["protocolVersion": 1, "agentCapabilities": ["loadSession": true]])
                    let state: JSONValue = ["sessionId": "s1", "configOptions": [
                        ["id": "mode", "category": "mode", "currentValue": "default", "options": [["value": "default"]]]]]
                    t.inner.on("session/new", result: state)
                    t.inner.on("session/load", result: state)
                    t.inner.on("session/prompt") { [weak t] _, _ in
                        let index = prompts.next() - 1
                        for pid in index < jobs.count ? jobs[index] : [] {
                            t?.update(["sessionUpdate": "tool_call_update", "toolCallId": .string("t\(pid)"), "status": "completed", "kind": "execute",
                                       "rawInput": ["command": "baixar", "background": true],
                                       "rawOutput": ["metadata": ["status": "running", "shellID": .string("sh\(pid)"), "pid": .number(Double(pid))]]])
                        }
                        t?.say("resposta \(index + 1)")
                        return ["stopReason": "end_turn"]
                    }
                    self?.lock.withLock { self?._transports.append(t) }
                    return t
                }, openTerminal: { _ in })
        }

        func exit(_ pid: Int32) { lock.withLock { exits.removeValue(forKey: pid) }?() }

        @discardableResult
        func turn(ref: String? = nil, directory: String = "/synthetic") async throws -> [AgentEvent] {
            var events: [AgentEvent] = []
            for try await event in agent.startTurn(AgentTurnRequest(
                sessionID: session, providerSessionRef: ref, text: "Oi", selection: AgentSelection(providerID: agent.providerID, modelID: ""),
                context: [], workingDirectory: directory)) { events.append(event) }
            return events
        }

        func waitUntil(_ condition: () -> Bool) async {
            for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
        }
    }

    @Test func theAnswerAfterTheTaskReachesTheSession() async throws {
        let h = Harness(), log = SignalLog(h.agent)
        #expect(try await h.turn().last == .completed)
        let t = try #require(h.transports.first)
        #expect(!t.closed)
        await log.waitUntil { !$0.tasks.isEmpty }
        #expect(log.tasks.map { $0.map(\.id) } == [["sh42"]])
        #expect(log.tasks.first?.first?.title == "baixar")
        h.exit(42)
        await log.waitUntil { $0.tasks.count == 2 }
        #expect(log.tasks.last == [])
        t.say("O download acabou.")
        await log.waitUntil { $0.turns.first?.isFinished == true }
        #expect(log.turns.map(\.session) == [h.session])
        #expect(log.turns.first?.events.first?.acceptedRun != nil)
        #expect(log.turns.first?.events.dropFirst() == [.textDelta("O download acabou."), .completed])
        // Sem outra tarefa, o processo não tem mais o que esperar.
        await h.waitUntil { t.closed }
        #expect(t.closed)
    }

    @Test func eachTaskCanAnswerOnItsOwn() async throws {
        let h = Harness(jobs: [[1, 2]]), log = SignalLog(h.agent)
        try await h.turn()
        h.exit(1)
        h.transports[0].say("primeira")
        await log.waitUntil { $0.turns.first?.isFinished == true }
        try await Task.sleep(for: .milliseconds(250))
        #expect(!h.transports[0].closed)
        #expect(log.tasks.last?.map(\.id) == ["sh2"])
        h.exit(2)
        h.transports[0].say("segunda")
        await log.waitUntil { $0.turns.last?.isFinished == true && $0.turns.count == 2 }
        #expect(log.turns.count == 2)
    }

    @Test func aTurnWithoutATaskClosesTheProcess() async throws {
        let h = Harness(jobs: []), log = SignalLog(h.agent)
        try await h.turn()
        #expect(h.transports[0].closed)
        #expect(log.tasks.isEmpty)
    }

    /// Só o OpenCode responde depois do turno; as outras CLIs não podem deixar processo aberto.
    @Test func otherCLIsKeepClosingTheProcess() async throws {
        let h = Harness(.antigravity)
        try await h.turn()
        #expect(h.transports[0].closed)
    }

    @Test func theNextMessageUsesTheSameProcess() async throws {
        let h = Harness(), log = SignalLog(h.agent)
        try await h.turn()
        let events = try await h.turn(ref: "s1")
        #expect(h.transports.count == 1)
        #expect(h.transports[0].inner.sent("session/prompt").count == 2)
        #expect(h.transports[0].inner.sent("session/load").isEmpty)
        #expect(events.dropFirst() == [.textDelta("resposta 2"), .completed])
        #expect(!h.transports[0].closed)
        #expect(log.turns.isEmpty)
        // A tarefa do primeiro turno ainda responde depois do segundo.
        h.exit(42)
        h.transports[0].say("acabou")
        await log.waitUntil { $0.turns.first?.isFinished == true }
        #expect(log.turns.count == 1)
    }

    /// Pasta, permissão ou executável diferente pede outro processo, e o anterior não pode sobrar.
    @Test func anotherConfigurationReplacesTheProcess() async throws {
        let h = Harness(), log = SignalLog(h.agent)
        try await h.turn()
        try await h.turn(ref: "s1", directory: "/outra")
        #expect(h.transports.count == 2)
        #expect(h.transports[0].closed)
        #expect(h.transports[1].inner.sent("session/load").count == 1)
        await log.waitUntil { $0.tasks.last == [] }
        #expect(log.tasks.last == [])
    }

    @Test func aMessageDuringTheTurnReceivesTheRest() async throws {
        let h = Harness(timing: ACPBackgroundTiming(quiet: .seconds(30), resume: .seconds(30), limit: .seconds(60)))
        let log = SignalLog(h.agent)
        try await h.turn()
        h.transports[0].say("parte 1")
        await log.waitUntil { ($0.turns.first?.events.count ?? 0) == 2 }
        let events = try await h.turn(ref: "s1")
        await log.waitUntil { $0.turns.first?.isFinished == true }
        #expect(log.turns.first?.events.last == .completed)
        #expect(events.last == .completed)
        #expect(h.transports.count == 1)
        await h.agent.closeSession(sessionID: h.session)
    }

    @Test func approvalOutsideTheTurnHoldsItOpen() async throws {
        let h = Harness(), log = SignalLog(h.agent)
        try await h.turn()
        h.transports[0].inner.serverRequest(id: 9, "session/request_permission", [
            "sessionId": "s1", "toolCall": ["toolCallId": "x", "title": "Validar", "kind": "execute"],
            "options": [["optionId": "sim", "kind": "allow_once"], ["optionId": "nao", "kind": "reject_once"]]])
        await log.waitUntil { ($0.turns.first?.events.count ?? 0) == 2 }
        guard case .approvalRequested(let approval)? = log.turns.first?.events.last else { Issue.record("esperava a aprovação"); return }
        // Bem além do silêncio que encerraria o turno.
        try await Task.sleep(for: .milliseconds(150))
        #expect(log.turns.first?.isFinished == false)
        await h.agent.respond(to: approval, decision: .approve)
        #expect(h.transports[0].inner.sent.last?["result"]?["outcome"]?["optionId"] == "sim")
        h.transports[0].say("validado")
        await log.waitUntil { $0.turns.first?.isFinished == true }
        #expect(log.turns.first?.events.last == .completed)
    }

    @Test func interruptingTheTurnClosesTheProcess() async throws {
        let h = Harness(timing: ACPBackgroundTiming(quiet: .seconds(30), resume: .seconds(30), limit: .seconds(60)))
        let log = SignalLog(h.agent)
        try await h.turn()
        h.transports[0].say("continuando")
        await log.waitUntil { ($0.turns.first?.events.count ?? 0) == 2 }
        await h.agent.cancelTurn(runID: try #require(log.turns.first?.events.first?.acceptedRun))
        await log.waitUntil { $0.turns.first?.isFinished == true }
        #expect(log.turns.first?.events.last == .cancelled)
        #expect(h.transports[0].closed)
        #expect(h.transports[0].inner.sent("session/cancel").count == 1)
    }

    enum Ending: CaseIterable { case stop, close, restart, disconnect, process, limit }

    @Test(arguments: Ending.allCases)
    func everyEndingClosesTheProcessAndTheTasks(_ ending: Ending) async throws {
        let h = Harness(timing: ACPBackgroundTiming(quiet: .milliseconds(40), resume: .seconds(30),
                                                    limit: ending == .limit ? .milliseconds(60) : .seconds(60)))
        let log = SignalLog(h.agent)
        try await h.turn()
        switch ending {
        case .stop: await h.agent.stopBackgroundTasks(sessionID: h.session)
        case .close: await h.agent.closeSession(sessionID: h.session)
        case .restart: await h.agent.restartSession(sessionID: h.session, providerSessionRef: "s1")
        case .disconnect: _ = await h.agent.disconnect()
        case .process: h.transports[0].inner.close()
        case .limit: break
        }
        await log.waitUntil { $0.tasks.last == [] }
        #expect(log.tasks.last == [])
        await h.waitUntil { h.transports[0].closed }
        #expect(h.transports[0].closed)
        #expect(log.turns.isEmpty)
    }

    /// Apagar a sessão com o turno em andamento não pode deixar a CLI aberta.
    @Test func closingTheSessionEndsTheTurnInProgress() async throws {
        let t = Transport()
        t.inner.on("initialize", result: ["protocolVersion": 1, "agentCapabilities": [:]])
        t.inner.on("session/new", result: ["sessionId": "s1", "configOptions": [
            ["id": "mode", "category": "mode", "currentValue": "default", "options": [["value": "default"]]]]])
        t.inner.on("session/prompt") { _, _ in nil }
        let agent = GitHubCopilotConnector(
            locator: ExecutableLocator(isExecutable: { $0.hasPrefix("/mock/") }, loginShellPath: { nil }, processPath: "/mock", home: "/mock"),
            transportFactory: { _, _, _ in t }, openTerminal: { _ in })
        let session = SessionID()
        let turn = Task {
            var last: AgentEvent?
            for try await event in agent.startTurn(AgentTurnRequest(
                sessionID: session, providerSessionRef: nil, text: "Oi", selection: AgentSelection(providerID: agent.providerID, modelID: ""),
                context: [], workingDirectory: "/synthetic")) { last = event }
            return last
        }
        await t.inner.waitFor("session/prompt")
        await agent.closeSession(sessionID: session)
        for _ in 0..<200 where !t.closed { try await Task.sleep(for: .milliseconds(5)) }
        #expect(t.closed)
        if !t.closed { turn.cancel(); t.close() }
        #expect(try await turn.value == .cancelled)
    }

    /// Processo real e local, sem CLI nenhuma: confere o aviso do sistema.
    @Test func theSystemReportsTheEndOfAProcess() async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["0.1"]
        try process.run()
        let count = OSAllocatedCounter()
        let cancel = ProcessExit.watch(process.processIdentifier) { _ = count.next() }
        for _ in 0..<400 where count.value == 0 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(count.value > 0)
        cancel()
    }
}
