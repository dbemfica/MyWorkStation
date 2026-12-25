import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// Amostras sintéticas nos formatos gravados de cada CLI.
@Suite("Ações, diffs, plano e raciocínio via ACP")
struct ACPActivityTests {
    private func events(_ updates: [JSONValue], onApproval: ApprovalDecision? = nil) async throws -> [AgentEvent] {
        let transport = FakeLineTransport()
        transport.on("initialize", result: ["protocolVersion": 1])
        transport.on("session/new", result: ["sessionId": "s1"])
        transport.on("session/prompt") { _, _ in
            for update in updates {
                if update["options"] != nil {
                    transport.serverRequest(id: 7, "session/request_permission", update)
                    return nil
                }
                transport.notify("session/update", ["sessionId": "s1", "update": update])
            }
            return ["stopReason": "end_turn"]
        }
        let agent = ACPAgentConnector(
            .openCode, locator: ExecutableLocator(isExecutable: { $0 == "/mock/opencode" }, loginShellPath: { nil }, processPath: "/mock", home: "/mock"),
            runner: RecordingCommandRunner(), transportFactory: { _, _, _ in transport }, openTerminal: { _ in })
        let request = AgentTurnRequest(sessionID: SessionID(), providerSessionRef: nil, text: "Oi",
                                       selection: AgentSelection(providerID: agent.providerID, modelID: "opencode/default"),
                                       context: [], workingDirectory: "/synthetic")
        var events: [AgentEvent] = []
        for try await event in agent.startTurn(request) {
            events.append(event)
            if case .approvalRequested(let approval) = event, let onApproval {
                await agent.respond(to: approval, decision: onApproval)
                transport.notify("session/update", ["sessionId": "s1", "update": [
                    "sessionUpdate": "tool_call_update", "toolCallId": "t1", "status": "failed"]])
                let id = try #require(transport.sent("session/prompt").last?["id"])
                transport.emit(["jsonrpc": "2.0", "id": id, "result": ["stopReason": "end_turn"]])
            }
        }
        return Array(events.dropFirst())
    }

    /// Estado final das ações, como a sessão do app as monta.
    private func activities(_ events: [AgentEvent]) -> [ActivityItem] {
        var items: [ActivityItem] = []
        for event in events {
            switch event {
            case .activityStarted(let item):
                if let i = items.firstIndex(where: { $0.id == item.id }) { items[i] = item } else { items.append(item) }
            case .activityUpdated(let update), .activityCompleted(let update):
                if let i = items.firstIndex(where: { $0.id == update.id }) { items[i].apply(update) }
            default: break
            }
        }
        return items
    }

    private func text(_ text: String) -> JSONValue { ["type": "content", "content": ["type": "text", "text": .string(text)]] }

    @Test func copilotCommandStreamsOutputAndExitCode() async throws {
        let all = try await events([
            ["sessionUpdate": "tool_call", "toolCallId": "t1", "title": "ls", "kind": "execute", "status": "pending", "rawInput": ["command": "ls -a"]],
            ["sessionUpdate": "tool_call_update", "toolCallId": "t1", "content": [text("a\n")]],
            ["sessionUpdate": "tool_call_update", "toolCallId": "t1", "content": [text("a\nb\n")]],
            ["sessionUpdate": "tool_call_update", "toolCallId": "t1", "status": "completed",
             "content": [text("a\nb\n<shellId: 0 completed with exit code 0>")],
             "rawOutput": ["contents": [["type": "shell_exit", "exitCode": 0]]]],
        ])
        // Saída em trechos: só o que é novo, para entrar no lote da sessão.
        #expect(all.filter { if case .activityUpdated = $0 { true } else { false } }
            == [.activityUpdated(ActivityUpdate(id: "t1", outputDelta: "a\n")), .activityUpdated(ActivityUpdate(id: "t1", outputDelta: "b\n"))])
        let item = try #require(activities(all).first)
        #expect((item.kind, item.title, item.output, item.exitCode, item.state) == (.command, "ls -a", "a\nb\n", 0, .completed))
    }

    @Test func antigravityRepeatedUpdatesAreNotRepublished() async throws {
        func update(_ status: String, _ kind: String = "tool_call_update", extra: [String: JSONValue] = [:]) -> JSONValue {
            .object(["sessionUpdate": .string(kind), "toolCallId": "t1", "status": .string(status), "kind": "execute", "title": "false",
                     "rawInput": ["CommandLine": "false", "WaitMsBeforeAsync": 5000]].merging(extra) { $1 })
        }
        let output = "Command exited with code 1.\n\nCommand output:\nfalhou\r\n"
        let all = try await events([
            update("in_progress", "tool_call"), update("pending"), update("in_progress"),
            update("completed", extra: ["rawOutput": ["output": .string(output), "exit_code": 1], "content": [text(output)]]),
        ])
        #expect(all.count == 3) // início, fim e turno concluído
        let item = try #require(activities(all).first)
        #expect((item.title, item.output, item.exitCode, item.state) == ("false", "falhou\r\n", 1, .failed))
    }

    @Test func openCodeCommandGetsItsTitleLater() async throws {
        let all = try await events([
            ["sessionUpdate": "tool_call", "toolCallId": "t1", "title": "shell", "kind": "execute", "status": "pending", "rawInput": ["cwd": "/synthetic"]],
            ["sessionUpdate": "tool_call_update", "toolCallId": "t1", "title": "touch a", "kind": "execute", "status": "in_progress",
             "rawInput": ["command": "touch a", "cwd": "/synthetic"]],
            ["sessionUpdate": "tool_call_update", "toolCallId": "t1", "status": "completed", "content": [text("ok\n")],
             "rawOutput": ["metadata": ["exit": 0]]],
        ])
        let item = try #require(activities(all).first)
        #expect((item.title, item.input, item.output, item.exitCode) == ("touch a", "/synthetic", "ok\n", 0))
    }

    @Test func editsBecomeReadableDiffs() async throws {
        let all = try await events([
            ["sessionUpdate": "tool_call", "toolCallId": "t1", "title": "edit", "kind": "edit", "status": "pending", "rawInput": [:]],
            ["sessionUpdate": "tool_call_update", "toolCallId": "t1", "status": "in_progress", "locations": [["path": "/synthetic/src/nota.txt"]]],
            ["sessionUpdate": "tool_call_update", "toolCallId": "t1", "status": "completed", "content": [
                text("Edited nota.txt"),
                ["type": "diff", "path": "/synthetic/src/nota.txt", "oldText": "um\ndois\n", "newText": "um\n2\n"],
                ["type": "diff", "path": "/synthetic/novo.txt", "oldText": .null, "newText": "x\n"],
            ]],
        ])
        let item = try #require(activities(all).first)
        #expect((item.kind, item.title, item.state) == (.fileChange, "nota.txt e mais 1 arquivo", .completed))
        #expect(item.input == "src/nota.txt\nnovo.txt")
        let files = PatchFile.split(item.output)
        #expect(files.map(\.path) == ["src/nota.txt", "novo.txt"])
        #expect(files.map(\.status) == [.modified, .added])
        #expect(files.map(\.additions) == [1, 1])
    }

    @Test func declinedActionIsMarkedAsDeclined() async throws {
        let all = try await events([
            ["sessionUpdate": "tool_call", "toolCallId": "t1", "title": "rm", "kind": "execute", "status": "pending", "rawInput": ["command": "rm a"]],
            ["sessionId": "s1", "toolCall": ["toolCallId": "t1", "title": "rm a"],
             "options": [["optionId": "allow", "kind": "allow_once"], ["optionId": "deny", "kind": "reject_once"]]],
        ], onApproval: .decline)
        #expect(activities(all).first?.state == .declined)
    }

    @Test func thoughtsBecomeReasoningThatClosesBeforeTheAnswer() async throws {
        func chunk(_ kind: String, _ text: String) -> JSONValue { ["sessionUpdate": .string(kind), "content": ["type": "text", "text": .string(text)]] }
        let all = try await events([chunk("agent_thought_chunk", "Vou "), chunk("agent_thought_chunk", "ler."), chunk("agent_message_chunk", "Olá"),
                                    chunk("agent_thought_chunk", "Fim")])
        let items = activities(all)
        #expect(items.map(\.kind) == [.reasoning, .reasoning])
        #expect(items.map(\.output) == ["Vou ler.", "Fim"])
        #expect(items.allSatisfy { $0.state == .completed })
        #expect(Set(items.map(\.id)).count == 2)
        let closed = try #require(all.firstIndex { if case .activityCompleted = $0 { true } else { false } })
        #expect(closed < all.firstIndex(of: .textDelta("Olá"))!)
        #expect(all.last == .completed)
    }

    /// A ação já separa as mensagens na conversa: o texto seguinte não começa com linhas em branco.
    @Test func textAfterAnActionStartsClean() async throws {
        func message(_ text: String) -> JSONValue { ["sessionUpdate": "agent_message_chunk", "content": ["type": "text", "text": .string(text)]] }
        let all = try await events([message("Antes"), ["sessionUpdate": "tool_call", "toolCallId": "t1", "title": "x", "kind": "other", "status": "completed"],
                                    message("Depois")])
        #expect(all.compactMap { if case .textDelta(let t) = $0 { t } else { nil } } == ["Antes", "Depois"])
    }

    @Test func planUpdatesReachTheApp() async throws {
        let all = try await events([["sessionUpdate": "plan", "entries": [
            ["content": "Ler", "status": "completed"], ["content": "Mudar", "status": "in_progress"], ["content": "Testar", "status": "pending"],
        ]]])
        let plan = try #require(all.compactMap { if case .planUpdated(let p) = $0 { p } else { nil } }.first)
        #expect(plan.steps.map(\.text) == ["Ler", "Mudar", "Testar"])
        #expect(plan.steps.map(\.status) == [.completed, .inProgress, .pending])
    }

    @Test func otherToolsKeepTheirKind() async throws {
        let all = try await events([
            ["sessionUpdate": "tool_call", "toolCallId": "r", "title": "Viewing nota", "kind": "read", "status": "completed",
             "locations": [["path": "/synthetic/nota.txt"]], "rawOutput": ["content": "um\n"]],
            ["sessionUpdate": "tool_call", "toolCallId": "s", "title": "grep", "kind": "search", "status": "completed", "rawInput": ["pattern": "func a"]],
            ["sessionUpdate": "tool_call", "toolCallId": "f", "title": "https://exemplo.test", "kind": "fetch", "status": "completed"],
        ])
        let items = activities(all)
        #expect(items.map(\.kind) == [.toolCall, .search, .webSearch])
        #expect(items.map(\.title) == ["Ler nota.txt", "func a", "https://exemplo.test"])
        #expect(items.first?.output == "um\n")
    }

    @Test func agentsDeclareActivityAndPlan() {
        #expect([AgentCLI.antigravity, .openCode].map { ACPAgentConnector($0, openTerminal: { _ in }).runtimeCapabilities }.allSatisfy { $0.activity && $0.plan })
        let copilot = GitHubCopilotConnector(openTerminal: { _ in }).runtimeCapabilities
        #expect(copilot.activity && copilot.plan)
    }
}
