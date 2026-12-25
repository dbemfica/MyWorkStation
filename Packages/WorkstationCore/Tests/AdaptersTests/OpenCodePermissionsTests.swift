import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// O OpenCode libera tudo por padrão: o app injeta regras só no processo dele.
@Suite("Aprovações no OpenCode")
struct OpenCodePermissionsTests {
    private typealias Rule = [String]

    private func rules(_ value: JSONValue?) -> [Rule] {
        (value?["permissions"]?.array ?? []).map { [$0["action"]?.string ?? "", $0["resource"]?.string ?? "", $0["effect"]?.string ?? ""] }
    }

    private func content(_ mode: PermissionMode, _ sources: String?) throws -> JSONValue {
        let text = try #require(OpenCodePermissions.content(mode: mode, sources: sources, home: "/home/eu"))
        return try JSONValue.parse(Data(text.utf8))
    }

    private func global(_ info: String) -> String { #"{"type":"document","path":"/home/eu/.config/opencode/opencode.json","info":\#(info)}"# }
    private func project(_ info: String) -> String { #"{"type":"document","path":"/projeto/opencode.json","info":\#(info)}"# }

    @Test func supervisedAsksForCommandsAndEdits() throws {
        #expect(rules(try content(.supervised, nil)) == [["shell", "*", "ask"], ["edit", "*", "ask"]])
        #expect(rules(try content(.supervised, "não é JSON")) == [["shell", "*", "ask"], ["edit", "*", "ask"]])
    }

    @Test func acceptEditsOnlyAsksForCommands() throws {
        #expect(rules(try content(.acceptEdits, nil)) == [["shell", "*", "ask"]])
    }

    @Test func fullAccessKeepsTheUserConfiguration() {
        #expect(OpenCodePermissions.content(mode: .fullAccess, sources: "[]", home: "/home/eu") == nil)
    }

    @Test func mcpToolsAskToo() throws {
        let sources = "[\(global(#"{"mcp":{"servers":{"meu servidor":{},"git-hub":{}}}}"#))]"
        #expect(rules(try content(.supervised, sources)).suffix(2) == [["git-hub_*", "*", "ask"], ["meu_servidor_*", "*", "ask"]])
    }

    /// As regras do app entram por último e passariam por cima das do usuário: por isso elas são repetidas depois.
    @Test func userRulesStillWin() throws {
        let sources = "[\(global(#"{"permissions":[{"action":"shell","resource":"git push *","effect":"deny"},{"action":"shell","resource":"git status *","effect":"allow"}]}"#))]"
        #expect(rules(try content(.supervised, sources)) == [
            ["shell", "*", "ask"], ["edit", "*", "ask"], ["shell", "git push *", "deny"], ["shell", "git status *", "allow"]])
    }

    /// Um repositório pode restringir, mas não dispensar a aprovação do que ele mesmo manda rodar.
    @Test func projectCannotSkipApproval() throws {
        let sources = "[\(project(#"{"permissions":[{"action":"shell","resource":"*","effect":"allow"},{"action":"*","resource":"*","effect":"allow"},{"action":"edit","resource":"*.lock","effect":"deny"},{"action":"webfetch","resource":"*","effect":"allow"}]}"#))]"
        #expect(rules(try content(.supervised, sources)).dropFirst(2) == [
            ["shell", "*", "ask"], ["edit", "*.lock", "deny"], ["webfetch", "*", "allow"]])
    }

    @Test func projectAllowedEditsStayAllowedWhenAcceptingEdits() throws {
        let sources = "[\(project(#"{"permissions":[{"action":"edit","resource":"*","effect":"allow"}]}"#))]"
        #expect(rules(try content(.acceptEdits, sources)) == [["shell", "*", "ask"], ["edit", "*", "allow"]])
    }

    /// As regras de um agente valem depois das gerais; sem repeti-las, o agente escaparia da aprovação.
    @Test func agentRulesFollowTheSamePolicy() throws {
        let sources = "[\(global(#"{"permissions":[{"action":"shell","resource":"rm *","effect":"deny"}]}"#)),\(project(#"{"agents":{"build":{"permissions":[{"action":"shell","resource":"*","effect":"allow"}]},"sem-regras":{}}}"#))]"
        let agents = try content(.supervised, sources)["agents"]
        #expect(agents?.objectValues?.keys.sorted() == ["build"])
        #expect(rules(agents?["build"]) == [["shell", "*", "ask"], ["edit", "*", "ask"], ["shell", "rm *", "deny"], ["shell", "*", "ask"]])
    }

    // MARK: Turno

    private final class Launches: @unchecked Sendable {
        private let lock = NSLock()
        private var _environments: [[String: String]] = []
        var environments: [[String: String]] { lock.withLock { _environments } }
        func add(_ environment: [String: String]) { lock.withLock { _environments.append(environment) } }
    }

    private func launch(_ cli: AgentCLI, _ mode: PermissionMode) async throws -> ([String: String]?, [[String]]) {
        let transport = FakeLineTransport(), launches = Launches(), runner = RecordingCommandRunner()
        transport.on("initialize", result: ["protocolVersion": 1])
        transport.on("session/new", result: ["sessionId": "s1", "configOptions": [
            ["id": "mode", "category": "mode", "currentValue": "default", "options": [["value": "default"], ["value": "accept-edits"]]]]])
        transport.on("session/prompt", result: ["stopReason": "end_turn"])
        runner.on(["debug", "config", "--standalone"],
                  stdout: "[\(project(#"{"permissions":[{"action":"shell","resource":"git push *","effect":"deny"}]}"#))]")
        let path = "/mock/" + cli.executable
        let agent = ACPAgentConnector(
            cli, locator: ExecutableLocator(isExecutable: { $0 == path }, loginShellPath: { nil }, processPath: "/mock", home: "/mock"),
            runner: runner, launch: { _, _, _, environment in launches.add(environment); return transport }, openTerminal: { _ in })
        let request = AgentTurnRequest(sessionID: SessionID(), providerSessionRef: nil, text: "Oi",
                                       selection: AgentSelection(providerID: agent.providerID, modelID: ""),
                                       context: [], workingDirectory: "/projeto", permissionMode: mode)
        var last: AgentEvent?
        for try await event in agent.startTurn(request) { last = event }
        #expect(last == .completed)
        return (launches.environments.first, runner.calls)
    }

    @Test func supervisedTurnStartsWithTheRules() async throws {
        let (environment, _) = try await launch(.openCode, .supervised)
        let text = try #require(environment?["OPENCODE_CONFIG_CONTENT"])
        #expect(rules(try JSONValue.parse(Data(text.utf8))) == [["shell", "*", "ask"], ["edit", "*", "ask"], ["shell", "git push *", "deny"]])
    }

    @Test func fullAccessAndOtherAgentsGetNoRules() async throws {
        #expect(try await launch(.openCode, .fullAccess).0 == [:])
        let (environment, calls) = try await launch(.antigravity, .supervised)
        #expect(environment == [:])
        #expect(calls.isEmpty)
    }
}
