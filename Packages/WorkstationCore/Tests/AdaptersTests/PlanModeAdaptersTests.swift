import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// Modo de planejamento do Claude Code e do Codex. As amostras são sintéticas, no formato gravado das CLIs
/// (Claude Code 2.1.355 e Codex 0.179.0).
@Suite("Adaptadores: modo de planejamento", .timeLimit(.minutes(1)))
struct PlanModeAdaptersTests {
    // MARK: Claude Code

    func claude(planning: Bool, mode: PermissionMode = .supervised, ref: String? = nil) -> AgentTurnRequest {
        var r = ClaudeCodeConnectorTests.request(ref: ref)
        r.permissionMode = mode
        r.isPlanning = planning
        return r
    }

    /// Propõe um plano e, recusado com interrupção, encerra o turno com erro, como a CLI faz.
    static let planScript: FakeClaudeTransport.Script = { message, t in
        let input: JSONValue = ["plan": "1. Ler\n2. Mudar", "planFilePath": "/synthetic/plano.md"]
        if message["type"]?.string == "user" {
            t.emit(["type": "system", "subtype": "init", "session_id": "sess-1", "permissionMode": "plan"])
            t.emit(["type": "assistant", "uuid": "a1", "parent_tool_use_id": .null, "session_id": "sess-1",
                    "message": ["id": "m1", "content": [["type": "tool_use", "id": "tool-1", "name": "ExitPlanMode", "input": input]]]])
            t.emit(["type": "control_request", "request_id": "req-1",
                    "request": ["subtype": "can_use_tool", "tool_name": "ExitPlanMode", "tool_use_id": "tool-1", "input": input]])
        }
        if message["type"]?.string == "control_response", message["response"]?["request_id"]?.string == "req-1" {
            t.emit(["type": "user", "parent_tool_use_id": .null, "session_id": "sess-1", "message": ["role": "user", "content": [
                ["type": "tool_result", "tool_use_id": "tool-1", "is_error": true, "content": "recusado"]]]])
            t.emit(["type": "result", "subtype": "error_during_execution", "is_error": true, "session_id": "sess-1"])
        }
    }

    func mode(_ args: [String]) -> String? { args.firstIndex(of: "--permission-mode").map { args[$0 + 1] } }

    @Test func claudePlansWhateverThePermission() async throws {
        for permission in PermissionMode.allCases {
            let h = ClaudeCodeConnectorTests.Harness(script: ClaudeCodeConnectorTests.replyScript)
            for try await _ in h.connector.startTurn(claude(planning: true, mode: permission)) {}
            #expect(mode(h.spawns[0].args) == "plan")
            #expect(!h.spawns[0].args.contains("--dangerously-skip-permissions"))
        }
    }

    @Test func claudePlanEndsTheTurnWaitingForTheUser() async throws {
        let h = ClaudeCodeConnectorTests.Harness(script: Self.planScript)
        var events: [AgentEvent] = []
        for try await e in h.connector.startTurn(claude(planning: true)) { events.append(e) }
        #expect(events.contains(.planProposed("1. Ler\n2. Mudar")))
        #expect(events.last == .completed)
        // Nem aprovação genérica nem ação que falhou.
        #expect(!events.contains { if case .approvalRequested = $0 { true } else { false } })
        #expect(!events.contains { if case .activityStarted = $0 { true } else { false } })
        #expect(!events.contains { if case .activityCompleted = $0 { true } else { false } })
        let reply = try #require(h.spawns[0].transport.sent.first { $0["type"]?.string == "control_response" })
        #expect(reply["response"]?["response"]?["behavior"]?.string == "deny")
        #expect(reply["response"]?["response"]?["interrupt"]?.bool == true)
    }

    /// Retomada sem modo, a CLI continuaria planejando.
    @Test func claudeLeavesPlanModeExplicitlyWhenResuming() async throws {
        let h = ClaudeCodeConnectorTests.Harness(script: Self.planScript)
        for try await _ in h.connector.startTurn(claude(planning: true)) {}
        for try await _ in h.connector.startTurn(claude(planning: false, ref: "sess-1")) {}
        #expect(h.spawns.count == 2)
        #expect(mode(h.spawns[1].args) == "default")
        #expect(h.spawns[1].args.suffix(2) == ["--resume", "sess-1"])
    }

    /// O modelo pode entrar em planejamento sozinho: o processo não serve para implementar.
    @Test func claudeReopensAProcessThatPlannedOnItsOwn() async throws {
        let h = ClaudeCodeConnectorTests.Harness(script: Self.planScript)
        for try await _ in h.connector.startTurn(claude(planning: false)) {}
        for try await _ in h.connector.startTurn(claude(planning: false, ref: "sess-1")) {}
        #expect(h.spawns.count == 2)
        #expect(mode(h.spawns[1].args) == "default")
    }

    @Test func claudeKeepsTheProcessWhileAdjustingThePlan() async throws {
        let h = ClaudeCodeConnectorTests.Harness(script: Self.planScript)
        for try await _ in h.connector.startTurn(claude(planning: true)) {}
        for try await _ in h.connector.startTurn(claude(planning: true, ref: "sess-1")) {}
        #expect(h.spawns.count == 1)
    }

    // MARK: Codex

    static let thread = "11111111-2222-3333-4444-555555555555"

    func codex(planning: Bool, mode: PermissionMode = .supervised, ref: String? = nil, forkFrom: String? = nil) -> AgentTurnRequest {
        var r = AgentTurnRequest(sessionID: SessionID(), providerSessionRef: ref, text: "x",
                                 selection: AgentSelection(providerID: ConnectorID("codex"), modelID: "gpt-5.5", effort: "low"),
                                 context: [], workingDirectory: "/synthetic", permissionMode: mode, forkFromRef: forkFrom)
        r.isPlanning = planning
        return r
    }

    func codexHarness(resumedMode: String? = nil) -> CodexConnectorTests.Harness {
        let h = CodexConnectorTests.Harness()
        let thread: JSONValue = ["thread": ["id": .string(Self.thread)]]
        h.transport.on("thread/start", result: thread)
        h.transport.on("thread/fork", result: thread)
        h.transport.on("thread/resume", result: ["thread": ["id": .string(Self.thread)],
                                                 "collaborationMode": resumedMode.map { ["mode": .string($0)] } ?? .null])
        h.transport.on("turn/start", result: ["turn": ["id": "U1", "status": "inProgress", "items": []]])
        return h
    }

    /// Roda um turno e devolve os parâmetros do `turn/start` e os eventos.
    func turn(_ h: CodexConnectorTests.Harness, _ request: AgentTurnRequest,
              notifying: [(String, JSONValue)] = []) async throws -> (params: JSONValue, events: [AgentEvent]) {
        let before = h.transport.sent("turn/start").count
        let stream = h.connector.startTurn(request)
        let collector = Task { var all: [AgentEvent] = []; for try await e in stream { all.append(e) }; return all }
        for _ in 0..<400 where h.transport.sent("turn/start").count == before { try await Task.sleep(for: .milliseconds(5)) }
        for (method, params) in notifying { h.transport.notify(method, params) }
        h.transport.notify("turn/completed", ["threadId": .string(Self.thread), "turn": ["id": "U1", "status": "completed", "items": []]])
        let events = try await collector.value
        return (try #require(h.transport.sent("turn/start").last?["params"]), events)
    }

    @Test func codexPlansReadOnlyWhateverThePermission() async throws {
        for permission in PermissionMode.allCases {
            let h = codexHarness()
            let (params, _) = try await turn(h, codex(planning: true, mode: permission))
            #expect(params["collaborationMode"] == ["mode": "plan", "settings": [
                "model": "gpt-5.5", "reasoning_effort": "low", "developer_instructions": .null]])
            #expect(params["sandboxPolicy"]?["type"]?.string == "readOnly")
            #expect(params["approvalPolicy"]?.string == "on-request")
            #expect(params["approvalsReviewer"]?.string == "user")
            #expect(h.transport.sent("thread/start").first?["params"]?["sandbox"]?.string == "read-only")
            #expect(h.transport.sent("initialize").first?["params"]?["capabilities"]?["experimentalApi"]?.bool == true)
        }
    }

    @Test func codexPlanItemBecomesTheProposal() async throws {
        let item: JSONValue = ["type": "plan", "id": "p1", "text": "1. Ler\n2. Mudar"]
        let (_, events) = try await turn(codexHarness(), codex(planning: true), notifying: [
            ("item/started", ["threadId": .string(Self.thread), "turnId": "U1", "item": ["type": "plan", "id": "p1", "text": ""]]),
            ("item/completed", ["threadId": .string(Self.thread), "turnId": "U1", "item": item]),
        ])
        #expect(events.filter { if case .planProposed = $0 { true } else { false } } == [.planProposed("1. Ler\n2. Mudar")])
        #expect(events.last == .completed)
    }

    @Test func codexLeavesPlanModeExplicitlyAndOnlyOnce() async throws {
        let h = codexHarness()
        _ = try await turn(h, codex(planning: true))
        let (first, _) = try await turn(h, codex(planning: false, ref: Self.thread))
        #expect(first["collaborationMode"]?["mode"]?.string == "default")
        #expect(first["sandboxPolicy"]?["type"]?.string == "workspaceWrite")
        let (second, _) = try await turn(h, codex(planning: false, ref: Self.thread))
        #expect(second["collaborationMode"] == nil)
    }

    @Test func codexOrdinaryThreadsKeepTheirSettings() async throws {
        let (new, _) = try await turn(codexHarness(), codex(planning: false))
        #expect(new["collaborationMode"] == nil)
        let (resumed, _) = try await turn(codexHarness(resumedMode: "default"), codex(planning: false, ref: Self.thread))
        #expect(resumed["collaborationMode"] == nil)
    }

    /// Reaberto o app, a thread volta em planejamento; na bifurcação, o servidor não informa o modo.
    @Test func codexLeavesAPlanInheritedFromAnotherProcess() async throws {
        let (resumed, _) = try await turn(codexHarness(resumedMode: "plan"), codex(planning: false, ref: Self.thread))
        #expect(resumed["collaborationMode"]?["mode"]?.string == "default")
        let (forked, _) = try await turn(codexHarness(), codex(planning: false, forkFrom: Self.thread))
        #expect(forked["collaborationMode"]?["mode"]?.string == "default")
    }

    @Test func bothDeclarePlanMode() {
        #expect(ClaudeCodeConnectorTests.Harness().connector.runtimeCapabilities.planMode)
        #expect(CodexConnectorTests.Harness().connector.runtimeCapabilities.planMode)
    }
}
