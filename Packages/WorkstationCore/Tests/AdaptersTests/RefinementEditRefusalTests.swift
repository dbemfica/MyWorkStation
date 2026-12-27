import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// Durante o refinamento, o app recusa sozinho os pedidos de edição. Amostras sintéticas, como em `PlanModeAdaptersTests`.
@Suite("Refinamento: recusa de edições", .timeLimit(.minutes(1)))
struct RefinementEditRefusalTests {
    let base = PlanModeAdaptersTests()

    func isApproval(_ event: AgentEvent) -> Bool {
        switch event {
        case .approvalRequested, .subagentEvent(_, .approvalRequested): true
        default: false
        }
    }

    // MARK: Claude Code

    /// Pede a ferramenta e termina o turno depois da resposta do app. Com `parent`, o pedido é de um subagente.
    static func script(tool: String, parent: String? = nil) -> FakeClaudeTransport.Script {
        { message, t in
            if message["type"]?.string == "user" {
                t.emit(["type": "system", "subtype": "init", "session_id": "sess-1", "permissionMode": "plan"])
                if let parent {
                    t.emit(["type": "assistant", "uuid": "a0", "parent_tool_use_id": .null, "session_id": "sess-1",
                            "message": ["id": "m0", "content": [["type": "tool_use", "id": .string(parent), "name": "Task",
                                                                  "input": ["description": "Ajudante", "prompt": "x"]]]]])
                }
                t.emit(["type": "assistant", "uuid": "a1", "parent_tool_use_id": parent.map(JSONValue.string) ?? .null, "session_id": "sess-1",
                        "message": ["id": "m1", "content": [["type": "tool_use", "id": "tool-1", "name": .string(tool), "input": ["file_path": "/synthetic/a.swift"]]]]])
                t.emit(["type": "control_request", "request_id": "req-1",
                        "request": ["subtype": "can_use_tool", "tool_name": .string(tool), "tool_use_id": "tool-1", "input": ["file_path": "/synthetic/a.swift"]]])
            }
            if message["type"]?.string == "control_response", message["response"]?["request_id"]?.string == "req-1" {
                t.emit(["type": "result", "subtype": "success", "session_id": "sess-1"])
            }
        }
    }

    func claude(_ h: ClaudeCodeConnectorTests.Harness, refuses: Bool, ref: String? = nil) async throws -> [AgentEvent] {
        var request = base.claude(planning: true, ref: ref)
        request.refusesEdits = refuses
        var events: [AgentEvent] = []
        for try await event in h.connector.startTurn(request) {
            events.append(event)
            switch event {
            case .approvalRequested(let approval), .subagentEvent(_, .approvalRequested(let approval)):
                await h.connector.respond(to: approval, decision: .decline)
            default: break
            }
        }
        return events
    }

    @Test(arguments: ["Edit", "Write", "MultiEdit", "NotebookEdit"], [nil, "task-1"])
    func claudeRefusesEditsWithoutAsking(_ tool: String, _ parent: String?) async throws {
        let h = ClaudeCodeConnectorTests.Harness(script: Self.script(tool: tool, parent: parent))
        #expect(!(try await claude(h, refuses: true)).contains(where: isApproval))
        let reply = try #require(h.spawns[0].transport.sent.first { $0["type"]?.string == "control_response" })
        #expect(reply["response"]?["response"]?["behavior"]?.string == "deny")
    }

    @Test func claudeStillAsksForCommands() async throws {
        let h = ClaudeCodeConnectorTests.Harness(script: Self.script(tool: "Bash"))
        #expect(try await claude(h, refuses: true).contains(where: isApproval))
    }

    /// O `/plan` comum não muda, e uma autorização dada nele não vale no refinamento: o processo é outro.
    @Test func claudeOrdinaryPlanningStillAsks() async throws {
        let h = ClaudeCodeConnectorTests.Harness(script: Self.script(tool: "Edit"))
        #expect(try await claude(h, refuses: false).contains(where: isApproval))
        #expect(!(try await claude(h, refuses: true, ref: "sess-1")).contains(where: isApproval))
        #expect(try await claude(h, refuses: false, ref: "sess-1").contains(where: isApproval))
        #expect(h.spawns.count == 3)
    }

    // MARK: Codex

    func codex(_ h: CodexConnectorTests.Harness, _ method: String, refuses: Bool, thread: String = PlanModeAdaptersTests.thread,
               ref: String? = nil) async throws -> (events: [AgentEvent], decision: String?) {
        var request = base.codex(planning: true, ref: ref)
        request.refusesEdits = refuses
        let started = h.transport.sent("turn/start").count
        let answered = h.transport.sent.filter { $0["id"]?.number == 9 }.count
        let stream = h.connector.startTurn(request)
        let collector = Task {
            var all: [AgentEvent] = []
            for try await event in stream {
                all.append(event)
                if case .approvalRequested(let approval) = event { await h.connector.respond(to: approval, decision: .approve) }
            }
            return all
        }
        for _ in 0..<400 where h.transport.sent("turn/start").count == started { try await Task.sleep(for: .milliseconds(5)) }
        h.transport.serverRequest(id: 9, method, ["threadId": .string(thread), "turnId": "U1", "itemId": "i1", "command": "ls"])
        func answers() -> [JSONValue] { h.transport.sent.filter { $0["id"]?.number == 9 } }
        for _ in 0..<400 where answers().count == answered { try await Task.sleep(for: .milliseconds(5)) }
        h.transport.notify("turn/completed", ["threadId": .string(PlanModeAdaptersTests.thread), "turn": ["id": "U1", "status": "completed", "items": []]])
        return (try await collector.value, answers().last?["result"]?["decision"]?.string)
    }

    @Test func codexRefusesFileChangesOnlyWhileRefining() async throws {
        let h = base.codexHarness()
        let refused = try await codex(h, "item/fileChange/requestApproval", refuses: true)
        #expect(refused.decision == "decline")
        #expect(!refused.events.contains(where: isApproval))
        // O mesmo agente, já fora do refinamento, volta a perguntar.
        let asked = try await codex(h, "item/fileChange/requestApproval", refuses: false, ref: PlanModeAdaptersTests.thread)
        #expect(asked.decision == "accept")
        #expect(asked.events.contains(where: isApproval))
    }

    @Test func codexStillAsksForCommands() async throws {
        let result = try await codex(base.codexHarness(), "item/commandExecution/requestApproval", refuses: true)
        #expect(result.events.contains(where: isApproval))
    }

    /// Subagentes usam outra thread, que o app não conhece.
    @Test func codexRefusesTheSubagentsEdits() async throws {
        let result = try await codex(base.codexHarness(), "item/fileChange/requestApproval", refuses: true, thread: "outra")
        #expect(result.decision == "decline")
        #expect(!result.events.contains(where: isApproval))
    }
}
