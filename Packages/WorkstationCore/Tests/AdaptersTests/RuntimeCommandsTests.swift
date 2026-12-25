import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// Fase 3 nos adaptadores, só com transportes simulados: comandos nativos, bifurcação e reinício.
@Suite("Adaptadores: comandos, objetivos e bifurcação")
struct RuntimeCommandsTests {
    // MARK: Claude Code

    func claude(_ text: String = "Olá", ref: String? = nil, command: AgentCommand? = nil, forkFrom: String? = nil) -> AgentTurnRequest {
        var r = ClaudeCodeConnectorTests.request(ref: ref)
        r.text = text
        r.command = command
        r.forkFromRef = forkFrom
        return r
    }

    func userTexts(_ t: FakeClaudeTransport) -> [String] {
        t.sent.filter { $0["type"]?.string == "user" }.compactMap { $0["message"]?["content"]?.array?.first?["text"]?.string }
    }

    @Test func claudeInitAnnouncesCommandsAndSkills() async throws {
        let h = ClaudeCodeConnectorTests.Harness(script: { message, t in
            guard message["type"]?.string == "user" else { return }
            t.emit(["type": "system", "subtype": "init", "session_id": "sess-1", "model": "sonnet", "cwd": "/tmp/projeto",
                    "slash_commands": ["compact", "review", "__interno", "revisar"], "skills": ["revisar"]])
            t.emit(["type": "result", "subtype": "success", "is_error": false, "session_id": "sess-1"])
        })
        var info: RuntimeSessionInfo?
        for try await e in h.connector.startTurn(claude()) { if case .sessionInfo(let i) = e { info = i } }
        #expect(info?.commands == ["compact", "review", "revisar"])
        #expect(info?.skills == ["revisar"])
    }

    @Test func claudeNativeCommandsAreSentAsSlashText() async throws {
        let h = ClaudeCodeConnectorTests.Harness(script: ClaudeCodeConnectorTests.replyScript)
        for try await _ in h.connector.startTurn(claude("/compact", command: .compact)) {}
        for try await _ in h.connector.startTurn(claude("/goal testes passam", ref: "sess-1", command: .goal(.set("testes passam")))) {}
        for try await _ in h.connector.startTurn(claude("/goal clear", ref: "sess-1", command: .goal(.clear))) {}
        #expect(userTexts(h.spawns[0].transport) == ["/compact", "/goal testes passam", "/goal clear"])
    }

    @Test func claudeForkResumesTheSourceWithForkSession() async throws {
        let h = ClaudeCodeConnectorTests.Harness(script: ClaudeCodeConnectorTests.replyScript)
        var accepted: String?
        for try await e in h.connector.startTurn(claude(forkFrom: "sess-origem")) {
            if case .accepted(_, let ref) = e { accepted = ref }
        }
        let args = try #require(h.spawns.first?.args)
        let resume = try #require(args.firstIndex(of: "--resume"))
        #expect(args[resume + 1] == "sess-origem")
        #expect(args.contains("--fork-session"))
        #expect(!args.contains("--session-id"))
        // A sessão nova é a que a CLI anuncia, não a de origem.
        #expect(accepted == "sess-1")
    }

    @Test func claudeRestartRespawnsWithResume() async throws {
        let h = ClaudeCodeConnectorTests.Harness(script: ClaudeCodeConnectorTests.replyScript)
        let first = claude()
        for try await _ in h.connector.startTurn(first) {}
        await h.connector.restartSession(sessionID: first.sessionID, providerSessionRef: "sess-1")
        for try await _ in h.connector.startTurn(claude(ref: "sess-1")) {}
        #expect(h.spawns.count == 2)
        #expect(h.spawns[1].args.suffix(2) == ["--resume", "sess-1"])
    }

    @Test func claudeDeclaresCommandCapabilities() {
        let caps = ClaudeCodeConnectorTests.Harness().connector.runtimeCapabilities
        #expect(caps.commands && caps.compact && caps.goal && caps.fork)
        #expect(!caps.goalPause)
        #expect(caps.skillMention == .slash)
    }

    // MARK: Codex

    let thread = "6f1c1b6a-0000-4000-8000-000000000001"
    let source = "6f1c1b6a-0000-4000-8000-0000000000aa"

    func codex(_ text: String = "x", ref: String? = nil, command: AgentCommand? = nil, forkFrom: String? = nil,
               through: RunID? = nil) -> AgentTurnRequest {
        AgentTurnRequest(sessionID: SessionID(), providerSessionRef: ref, text: text,
                         selection: AgentSelection(providerID: ConnectorID("codex"), modelID: "gpt-5.5"),
                         context: [], workingDirectory: "/tmp/projeto", command: command, forkFromRef: forkFrom,
                         forkThroughRunID: through)
    }

    func turnStarted(_ h: CodexConnectorTests.Harness, _ thread: String, _ turn: String) {
        h.transport.notify("turn/started", ["threadId": .string(thread), "turn": ["id": .string(turn), "status": "inProgress", "items": []]])
    }

    func turnCompleted(_ h: CodexConnectorTests.Harness, _ thread: String, _ turn: String) {
        h.transport.notify("turn/completed", ["threadId": .string(thread), "turn": ["id": .string(turn), "status": "completed", "items": []]])
    }

    @Test func codexCompactStartsTheNativeCompactionTurn() async throws {
        let h = CodexConnectorTests.Harness()
        h.transport.on("thread/resume", result: ["thread": ["id": .string(thread)]])
        h.transport.on("thread/compact/start", result: [:])
        let stream = h.connector.startTurn(codex("/compact", ref: thread, command: .compact))
        let collector = Task { var all: [AgentEvent] = []; for try await e in stream { all.append(e) }; return all }
        await h.transport.waitFor("thread/compact/start")
        turnStarted(h, thread, "C1")
        h.transport.notify("thread/compacted", ["threadId": .string(thread), "turnId": "C1"])
        turnCompleted(h, thread, "C1")
        let events = try await collector.value
        #expect(h.transport.sent("thread/compact/start").first?["params"]?["threadId"]?.string == thread)
        #expect(h.transport.sent("turn/start").isEmpty)
        #expect(events.first == .accepted(runID: RunID("C1"), providerSessionRef: thread))
        #expect(events.contains(.providerNotice(ProviderNotice(level: .info, text: "Contexto compactado."))))
        #expect(events.last == .completed)
    }

    @Test func codexGoalSetUsesThreadGoalAndFollowsTheTurnItStarts() async throws {
        let h = CodexConnectorTests.Harness()
        h.transport.on("thread/resume", result: ["thread": ["id": .string(thread)]])
        h.transport.on("thread/goal/set", result: ["goal": ["threadId": .string(thread), "objective": "testes passam", "status": "active",
                                                            "tokenBudget": .null, "tokensUsed": 0, "timeUsedSeconds": 0,
                                                            "createdAt": 1, "updatedAt": 1]])
        let stream = h.connector.startTurn(codex("/goal testes passam", ref: thread, command: .goal(.set("testes passam"))))
        let collector = Task { var all: [AgentEvent] = []; for try await e in stream { all.append(e) }; return all }
        await h.transport.waitFor("thread/goal/set")
        turnStarted(h, thread, "G1")
        h.transport.notify("thread/goal/updated", ["threadId": .string(thread), "turnId": "G1",
                                                   "goal": ["threadId": .string(thread), "objective": "testes passam", "status": "complete",
                                                            "tokenBudget": .null, "tokensUsed": 10, "timeUsedSeconds": 3,
                                                            "createdAt": 1, "updatedAt": 2]])
        turnCompleted(h, thread, "G1")
        let events = try await collector.value
        let params = try #require(h.transport.sent("thread/goal/set").first?["params"])
        #expect(params["objective"]?.string == "testes passam")
        #expect(params["status"]?.string == "active")
        #expect(params["origin"]?.string == "user")
        // A resposta de `thread/goal/set` pode chegar depois do fim do turno; o estado final vem da notificação.
        #expect(events.contains(.accepted(runID: RunID("G1"), providerSessionRef: thread)))
        #expect(events.contains(.goalUpdated(SessionGoal(objective: "testes passam", status: .complete))))
        #expect(events.last == .completed)
    }

    @Test func codexGoalClearEndsWithoutATurn() async throws {
        let h = CodexConnectorTests.Harness()
        h.transport.on("thread/resume", result: ["thread": ["id": .string(thread)]])
        h.transport.on("thread/goal/clear", result: ["cleared": true])
        var events: [AgentEvent] = []
        for try await e in h.connector.startTurn(codex("/goal clear", ref: thread, command: .goal(.clear))) { events.append(e) }
        #expect(h.transport.sent("thread/goal/clear").first?["params"]?["threadId"]?.string == thread)
        #expect(events.contains(.goalUpdated(nil)))
        #expect(events.last == .completed)
    }

    @Test func codexGoalPauseSetsThePausedStatus() async throws {
        let h = CodexConnectorTests.Harness()
        h.transport.on("thread/resume", result: ["thread": ["id": .string(thread)]])
        h.transport.on("thread/goal/set", result: ["goal": ["threadId": .string(thread), "objective": "x", "status": "paused",
                                                            "tokenBudget": .null, "tokensUsed": 0, "timeUsedSeconds": 0,
                                                            "createdAt": 1, "updatedAt": 1]])
        var events: [AgentEvent] = []
        for try await e in h.connector.startTurn(codex("/goal pause", ref: thread, command: .goal(.pause))) { events.append(e) }
        let params = try #require(h.transport.sent("thread/goal/set").first?["params"])
        #expect(params["status"]?.string == "paused")
        #expect(params["objective"] == nil)
        #expect(events.contains(.goalUpdated(SessionGoal(objective: "x", status: .paused))))
        #expect(events.last == .completed)
    }

    @Test func codexForkUsesThreadForkThroughTheLastTurn() async throws {
        let h = CodexConnectorTests.Harness()
        h.transport.on("thread/fork", result: ["thread": ["id": "T-fork"], "cwd": "/tmp/projeto", "model": "gpt-5.5"])
        h.transport.on("turn/start", result: ["turn": ["id": "U1", "status": "inProgress", "items": []]])
        let stream = h.connector.startTurn(codex(forkFrom: source, through: RunID("U0")))
        let collector = Task { var all: [AgentEvent] = []; for try await e in stream { all.append(e) }; return all }
        await h.transport.waitFor("turn/start")
        turnCompleted(h, "T-fork", "U1")
        let events = try await collector.value
        let fork = try #require(h.transport.sent("thread/fork").first?["params"])
        #expect(fork["threadId"]?.string == source)
        #expect(fork["lastTurnId"]?.string == "U0")
        #expect(h.transport.sent("thread/start").isEmpty)
        #expect(h.transport.sent("turn/start").first?["params"]?["threadId"]?.string == "T-fork")
        #expect(events.contains(.accepted(runID: RunID("U1"), providerSessionRef: "T-fork")))
    }

    @Test func codexRestartResumesTheThreadAgain() async throws {
        let h = CodexConnectorTests.Harness()
        h.transport.on("thread/resume", result: ["thread": ["id": .string(thread)]])
        h.transport.on("turn/start", result: ["turn": ["id": "U1", "status": "inProgress", "items": []]])
        func turn() async throws {
            let stream = h.connector.startTurn(codex(ref: thread))
            let collector = Task { for try await _ in stream {} }
            await h.transport.waitFor("turn/start", count: h.transport.sent("turn/start").count + 1)
            turnCompleted(h, thread, "U1")
            try await collector.value
        }
        try await turn()
        try await turn()
        #expect(h.transport.sent("thread/resume").count == 1)
        await h.connector.restartSession(sessionID: SessionID(), providerSessionRef: thread)
        try await turn()
        #expect(h.transport.sent("thread/resume").count == 2)
    }

    @Test func codexDeclaresCommandCapabilities() {
        let caps = CodexConnectorTests.Harness().connector.runtimeCapabilities
        #expect(caps.compact && caps.goal && caps.goalPause && caps.fork)
        #expect(caps.skillMention == .dollar)
    }

    @Test func codexGoalStatusMapping() {
        #expect(CodexMapping.goal(["objective": "a", "status": "usageLimited"]) == SessionGoal(objective: "a", status: .limited))
        #expect(CodexMapping.goal(["objective": "a", "status": "budgetLimited"])?.status == .limited)
        #expect(CodexMapping.goal(["objective": "a", "status": "blocked"])?.status == .blocked)
        #expect(CodexMapping.goal(["status": "active"]) == nil)
    }
}
