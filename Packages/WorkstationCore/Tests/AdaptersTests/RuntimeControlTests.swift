import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// Fase 2 nos adaptadores, só com transportes simulados: modos de permissão e steer.
@Suite("Adaptadores: permissões e steer")
struct RuntimeControlTests {
    // MARK: Codex

    func codexRequest(_ mode: PermissionMode, ref: String? = nil) -> AgentTurnRequest {
        AgentTurnRequest(sessionID: SessionID(), providerSessionRef: ref, text: "x",
                         selection: AgentSelection(providerID: ConnectorID("codex"), modelID: "gpt-5.5"),
                         context: [], workingDirectory: "/tmp/projeto", permissionMode: mode)
    }

    func codexTurn(_ mode: PermissionMode) async throws -> CodexConnectorTests.Harness {
        let h = CodexConnectorTests.Harness()
        h.transport.on("thread/start", result: ["thread": ["id": "T1"]])
        h.transport.on("turn/start", result: ["turn": ["id": "U1", "status": "inProgress", "items": []]])
        let stream = h.connector.startTurn(codexRequest(mode))
        let collector = Task { for try await _ in stream {} }
        await h.transport.waitFor("turn/start")
        h.transport.notify("turn/completed", ["threadId": "T1", "turn": ["id": "U1", "status": "completed", "items": []]])
        try await collector.value
        return h
    }

    @Test func codexSupervisedAsksTheUser() async throws {
        let h = try await codexTurn(.supervised)
        let turn = try #require(h.transport.sent("turn/start").first?["params"])
        #expect(turn["approvalPolicy"]?.string == "on-request")
        #expect(turn["approvalsReviewer"]?.string == "user")
        #expect(turn["sandboxPolicy"]?["type"]?.string == "workspaceWrite")
        #expect(h.transport.sent("thread/start").first?["params"]?["sandbox"]?.string == "workspace-write")
    }

    @Test func codexAutoUsesAutomaticReview() async throws {
        let h = try await codexTurn(.auto)
        let turn = try #require(h.transport.sent("turn/start").first?["params"])
        #expect(turn["approvalPolicy"]?.string == "on-request")
        #expect(turn["approvalsReviewer"]?.string == "auto_review")
        #expect(turn["sandboxPolicy"]?["type"]?.string == "workspaceWrite")
    }

    @Test func codexFullAccessDropsApprovalsAndSandbox() async throws {
        let h = try await codexTurn(.fullAccess)
        let turn = try #require(h.transport.sent("turn/start").first?["params"])
        #expect(turn["approvalPolicy"]?.string == "never")
        #expect(turn["sandboxPolicy"] == ["type": "dangerFullAccess"])
        let thread = try #require(h.transport.sent("thread/start").first?["params"])
        #expect(thread["approvalPolicy"]?.string == "never")
        #expect(thread["sandbox"]?.string == "danger-full-access")
    }

    @Test func codexSteerSendsTurnSteerForTheActiveTurn() async throws {
        let h = CodexConnectorTests.Harness()
        h.transport.on("thread/start", result: ["thread": ["id": "T1"]])
        h.transport.on("turn/start", result: ["turn": ["id": "U1", "status": "inProgress", "items": []]])
        h.transport.on("turn/steer", result: ["turnId": "U1"])
        let stream = h.connector.startTurn(codexRequest(.supervised))
        var iterator = stream.makeAsyncIterator()
        await h.transport.waitFor("turn/start")
        h.transport.notify("turn/started", ["threadId": "T1", "turn": ["id": "U1", "status": "inProgress", "items": []]])
        // Como no app: o steer só acontece depois de o turno ser aceito.
        guard case .accepted? = try await iterator.next() else { Issue.record("esperava aceito"); return }
        var steer = codexRequest(.supervised, ref: "T1")
        steer.text = "Inclua testes"
        try await h.connector.steer(runID: RunID("U1"), request: steer)
        let params = try #require(h.transport.sent("turn/steer").first?["params"])
        #expect(params["threadId"]?.string == "T1")
        #expect(params["expectedTurnId"]?.string == "U1")
        #expect(params["input"]?.array?.first?["text"]?.string == "Inclua testes")
        h.transport.notify("turn/completed", ["threadId": "T1", "turn": ["id": "U1", "status": "completed", "items": []]])
        while let _ = try await iterator.next() {}
    }

    @Test func codexDeclaresSteerAndModes() {
        let caps = CodexConnectorTests.Harness().connector.runtimeCapabilities
        #expect(caps.steer)
        #expect(caps.permissionModes == [.auto, .fullAccess])
    }

    // MARK: Claude Code

    func claudeRequest(_ mode: PermissionMode, ref: String? = nil) -> AgentTurnRequest {
        var r = ClaudeCodeConnectorTests.request(ref: ref)
        r.permissionMode = mode
        return r
    }

    @Test func claudeModesBecomeLaunchFlagsBeforeTheModel() async throws {
        let h = ClaudeCodeConnectorTests.Harness(script: ClaudeCodeConnectorTests.replyScript)
        for try await _ in h.connector.startTurn(claudeRequest(.supervised)) {}
        for try await _ in h.connector.startTurn(claudeRequest(.acceptEdits, ref: "sess-1")) {}
        for try await _ in h.connector.startTurn(claudeRequest(.auto, ref: "sess-1")) {}
        for try await _ in h.connector.startTurn(claudeRequest(.fullAccess, ref: "sess-1")) {}
        #expect(h.spawns.count == 4)
        #expect(!h.spawns[0].args.contains("--permission-mode"))
        func mode(_ args: [String]) -> String? { args.firstIndex(of: "--permission-mode").map { args[$0 + 1] } }
        #expect(mode(h.spawns[1].args) == "acceptEdits")
        #expect(mode(h.spawns[2].args) == "auto")
        #expect(h.spawns[3].args.contains("--dangerously-skip-permissions"))
        for spawn in h.spawns.dropFirst() {
            #expect(spawn.args.suffix(2) == ["--resume", "sess-1"])
            #expect(spawn.args.firstIndex(of: "--model")! > (spawn.args.firstIndex(of: "--permission-mode") ?? spawn.args.firstIndex(of: "--dangerously-skip-permissions")!))
        }
    }

    @Test func claudeSteerWritesAUserMessageIntoTheOpenTurn() async throws {
        let h = ClaudeCodeConnectorTests.Harness(script: { message, t in
            if message["type"]?.string == "user", message["message"]?["content"]?.array?.first?["text"]?.string == "Olá" {
                t.emit(["type": "system", "subtype": "init", "session_id": "sess-1"])
            }
            if message["type"]?.string == "user", message["message"]?["content"]?.array?.first?["text"]?.string == "Inclua testes" {
                t.emit(["type": "assistant", "parent_tool_use_id": .null, "session_id": "sess-1", "message": ["content": [["type": "text", "text": "Com testes."]]]])
                t.emit(["type": "result", "subtype": "success", "is_error": false, "session_id": "sess-1"])
            }
        })
        var events: [AgentEvent] = []
        for try await e in h.connector.startTurn(claudeRequest(.supervised)) {
            events.append(e)
            if case .accepted(let runID, _) = e {
                var steer = claudeRequest(.supervised, ref: "sess-1")
                steer.text = "Inclua testes"
                try await h.connector.steer(runID: runID, request: steer)
            }
        }
        #expect(events.contains(.messageCompleted("Com testes.")))
        #expect(events.last == .completed)
        #expect(h.spawns.count == 1)
        let users = h.spawns[0].transport.sent.filter { $0["type"]?.string == "user" }
        #expect(users.count == 2)
    }

    @Test func claudeSteerWithoutAnOpenTurnFails() async {
        let h = ClaudeCodeConnectorTests.Harness()
        await #expect(throws: NormalizedError.self) { try await h.connector.steer(runID: RunID("nenhum"), request: claudeRequest(.supervised)) }
    }

    @Test func claudeDeclaresSteerAndModes() {
        let caps = ClaudeCodeConnectorTests.Harness().connector.runtimeCapabilities
        #expect(caps.steer)
        #expect(caps.permissionModes == [.acceptEdits, .auto, .fullAccess])
    }

    // MARK: Simulado

    @Test func simulatedAgentAcceptsSteerAndAllModes() async throws {
        let agent = SimulatedAgentConnector()
        #expect(agent.runtimeCapabilities.steer)
        #expect(agent.runtimeCapabilities.permissionModes == [.acceptEdits, .auto, .fullAccess])
        let request = AgentTurnRequest(sessionID: SessionID(), providerSessionRef: nil, text: "Olá",
                                       selection: AgentSelection(providerID: agent.providerID, modelID: "sim-rapido"),
                                       context: [], workingDirectory: nil, permissionMode: .auto)
        var events: [AgentEvent] = []
        for try await e in agent.startTurn(request) {
            events.append(e)
            if case .accepted(let runID, _) = e {
                var steer = request
                steer.text = "mais curto"
                try await agent.steer(runID: runID, request: steer)
            }
        }
        #expect(events.contains { if case .textDelta(let t) = $0 { t.contains("mais curto") } else { false } })
        #expect(events.contains { if case .sessionInfo(let i) = $0 { i.permissionDescription == "Simulado · Automático" } else { false } })
    }
}
