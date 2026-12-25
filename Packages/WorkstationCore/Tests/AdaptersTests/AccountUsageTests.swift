import Foundation
import Testing
import Domain
import Application
@testable import Adapters

@Suite("Cota e consumo da conta por conector (CLIs simuladas)")
struct AccountUsageTests {
    @Test func claudeReadsQuotaWithoutSendingAPrompt() async throws {
        let h = ClaudeCodeConnectorTests.Harness(script: { message, t in
            guard message["type"]?.string == "control_request", message["request"]?["subtype"]?.string == "get_usage" else { return }
            let usage = try! JSONValue.parse(Data(#"""
            {"rate_limits_available":true,"rate_limits":{
              "five_hour":{"utilization":15,"utilization_precise":14.5,"resets_at":"2030-01-01T00:30:00+00:00"},
              "seven_day":{"utilization":94,"resets_at":"2030-01-02T17:00:00.123456+00:00"},
              "seven_day_opus":null}}
            """#.utf8))
            t.emit(["type": "control_response", "response": [
                "request_id": message["request_id"] ?? .null, "subtype": "success", "response": usage,
            ]])
        })
        #expect(h.connector.runtimeCapabilities.usageLimits)
        let windows = try #require(await h.connector.usageLimits())
        #expect(windows.map(\.label) == ["5 horas", "7 dias"])
        #expect(windows.map(\.usedFraction) == [0.145, 0.94])
        #expect(windows.allSatisfy { $0.resetsAt != nil })
        let spawn = try #require(h.spawns.first)
        #expect(spawn.args.contains("--no-session-persistence"))
        #expect(!spawn.transport.sent.contains { $0["type"]?.string == "user" })
    }

    @Test func copilotReadsMeteredQuota() async throws {
        let quota = try JSONValue.parse(Data(#"""
        {"quotaSnapshots":{"chat":{"isUnlimitedEntitlement":true,"remainingPercentage":100},
          "premium_interactions":{"isUnlimitedEntitlement":false,"entitlementRequests":1000,"usedRequests":250,
            "remainingPercentage":75,"resetDate":"2030-02-01T00:00:00.000Z"}}}
        """#.utf8))
        let connector = GitHubCopilotConnector(
            locator: locator("/opt/homebrew/bin/copilot"),
            quotaReader: { path in
                #expect(path == "/opt/homebrew/bin/copilot")
                return quota
            },
            openTerminal: { _ in })
        #expect(connector.runtimeCapabilities.usageLimits)
        let windows = try #require(await connector.usageLimits())
        #expect(windows.map(\.label) == ["Premium"])
        #expect(windows.first?.usedFraction == 0.25)
        #expect(windows.first?.detail == "250 de 1000")
        #expect(windows.first?.resetsAt != nil)
    }

    @Test func copilotFramedResponseIsFoundAmongOtherMessages() throws {
        func frame(_ body: String) -> String { "Content-Length: \(body.utf8.count)\r\n\r\n\(body)" }
        let stream = frame(#"{"jsonrpc":"2.0","method":"aviso","params":{"texto":"á"}}"#)
            + frame(#"{"jsonrpc":"2.0","id":1,"result":{"ok":true}}"#)
        #expect(CopilotQuota.result(id: 1, in: Data(stream.utf8))?["ok"]?.bool == true)
        #expect(CopilotQuota.result(id: 1, in: Data(stream.utf8.dropLast(3))) == nil)
    }

    @Test func antigravityReadsQuotaGroups() async throws {
        let stdout = #"""
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[
          {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.75,"reset_time":"2030-01-05T18:00:00Z"}]}]}}}
        """#
        let runner = RecordingCommandRunner()
        runner.on(["usage", "--output-format", "json"], stdout: stdout)
        let connector = HeadlessAgentConnector(.antigravity, locator: locator("/mock/agy"), runner: runner, openTerminal: { _ in })
        #expect(connector.runtimeCapabilities.usageLimits)
        let windows = try #require(await connector.usageLimits())
        #expect(windows.map(\.label) == ["Gemini · 7 dias"])
        #expect(windows.first?.usedFraction == 0.25)
        #expect(windows.first?.resetsAt != nil)
        #expect(await connector.accountTokens() == nil)
    }

    @Test func openCodeReadsAccountTokens() async throws {
        let runner = RecordingCommandRunner()
        runner.on(["stats", "--json", "--days", "30"], stdout: #"{"tokens":{"input":100,"output":20,"reasoning":5,"cache":{"read":50,"write":10}}}"#)
        runner.on(["stats", "--json", "--all"], stdout: #"{"tokens":{"input":1000,"output":200,"reasoning":0,"cache":{"read":0,"write":0}}}"#)
        let connector = HeadlessAgentConnector(.openCode, locator: locator("/mock/opencode"), runner: runner, openTerminal: { _ in })
        #expect(connector.runtimeCapabilities.accountTokens)
        #expect(!connector.runtimeCapabilities.usageLimits)
        #expect(await connector.accountTokens() == [AccountTokenTotal(label: "Últimos 30 dias", tokens: 185),
                                                    AccountTokenTotal(label: "Total", tokens: 1200)])
    }

    @Test func codexReadsAccountTokens() async throws {
        let h = CodexConnectorTests.Harness()
        h.transport.on("account/usage/read", result: ["summary": ["lifetimeTokens": 5000], "dailyUsageBuckets": [
            ["startDate": "2000-01-01", "tokens": 4000],
        ]])
        #expect(h.connector.runtimeCapabilities.accountTokens)
        #expect(await h.connector.accountTokens() == [AccountTokenTotal(label: "Últimos 30 dias", tokens: 0),
                                                      AccountTokenTotal(label: "Total", tokens: 5000)])
    }

    @Test func codexSumsOnlyTheLastThirtyDays() throws {
        let response: JSONValue = ["summary": ["lifetimeTokens": nil], "dailyUsageBuckets": [
            ["startDate": "2030-01-31", "tokens": 7], ["startDate": "2030-01-02", "tokens": 3], ["startDate": "2030-01-01", "tokens": 1000],
        ]]
        let now = try #require(ISO8601DateFormatter().date(from: "2030-01-31T12:00:00Z"))
        #expect(CodexMapping.accountTokens(response, now: now) == [AccountTokenTotal(label: "Últimos 30 dias", tokens: 10)])
    }

    private func locator(_ path: String) -> ExecutableLocator {
        ExecutableLocator(isExecutable: { $0 == path }, loginShellPath: { nil }, processPath: "/mock", home: "/mock")
    }
}
