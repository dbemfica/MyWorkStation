import Foundation
import Testing
import Domain
import Application
@testable import Adapters

@Suite("Claude Code: atividade, uso, plano e limites")
struct ClaudeActivityTests {
    typealias Harness = ClaudeCodeConnectorTests.Harness

    func events() async throws -> [AgentEvent] {
        let lines = Fixture.json("claude-turn-activity").array!
        let h = Harness(script: { message, t in
            guard message["type"]?.string == "user" else { return }
            for line in lines { t.emit(line) }
        })
        var events: [AgentEvent] = []
        for try await e in h.connector.startTurn(ClaudeCodeConnectorTests.request()) { events.append(e) }
        return events
    }

    @Test func initBecomesSessionInfo() async throws {
        let info = try await events().compactMap { if case .sessionInfo(let i) = $0 { i } else { nil } }.first
        #expect(info == RuntimeSessionInfo(model: "claude-sonnet-5-5", workingDirectory: "/tmp/projeto",
                                           permissionDescription: "default", cliVersion: "2.1.352"))
    }

    @Test func toolUseAndResultsBecomeActivity() async throws {
        let all = try await events()
        let started = all.compactMap { if case .activityStarted(let a) = $0 { a } else { nil } }
        #expect(started.map(\.id) == ["msg_1-thinking-0", "toolu_bash", "toolu_edit", "toolu_grep", "toolu_mcp", "toolu_web"])
        #expect(started.map(\.kind) == [.reasoning, .command, .fileChange, .search, .mcpToolCall, .webSearch])
        #expect(started[1].title == "swift test")
        #expect(started[1].input == "Rodar os testes")
        #expect(started[2].title == "Login.swift")
        #expect(started[2].input == "/tmp/projeto/Sources/Login.swift")
        #expect(started[3].title == "func login")
        #expect(started[4].title == "github · search_issues")
        #expect(started[5].title == "swift testing")
        // Ferramentas de subagentes ficam no subagente, não na sessão principal.
        #expect(!started.contains { $0.id == "toolu_sub_bash" })

        let completed = all.compactMap { if case .activityCompleted(let u) = $0 { u } else { nil } }
        #expect(completed.first { $0.id == "msg_1-thinking-0" }?.output == "Preciso rodar os testes primeiro.")
        #expect(completed.first { $0.id == "toolu_bash" } == ActivityUpdate(id: "toolu_bash", output: "Exit code 1\n1 test failed", exitCode: 1, state: .failed))
        #expect(completed.first { $0.id == "toolu_grep" }?.output == "Sources/Login.swift:3")
        #expect(completed.first { $0.id == "toolu_mcp" }?.state == .completed)
        #expect(!completed.contains { $0.id == "toolu_todo" })
        #expect(all.last == .completed)
    }

    @Test func subagentToolsAreReportedUnderTheSubagent() async throws {
        let sub = try await events().compactMap { e -> (String, ActivityItem)? in
            if case .subagentEvent(let id, .activityStarted(let a)) = e { (id, a) } else { nil }
        }
        #expect(sub.map(\.0) == ["toolu_task"])
        #expect(sub.first?.1.id == "toolu_sub_bash")
        #expect(sub.first?.1.title == "ls")
    }

    @Test func todoWriteBecomesPlan() async throws {
        let plan = try await events().compactMap { if case .planUpdated(let p) = $0 { p } else { nil } }.first
        #expect(plan?.steps.map(\.text) == ["Ler o código", "Corrigindo o teste", "Abrir PR"])
        #expect(plan?.steps.map(\.status) == [.completed, .inProgress, .pending])
    }

    @Test func resultBecomesTurnUsageWithCostAndContext() async throws {
        let usage = try await events().compactMap { if case .usageUpdated(let u) = $0 { u } else { nil } }.first
        #expect(usage == TokenUsage(inputTokens: 1224, cachedInputTokens: 46658, cacheWriteTokens: 22430, outputTokens: 95,
                                    reasoningTokens: 12, contextTokens: 35545, contextWindow: 1000000, costUSD: 0.0051))
    }

    @Test func rateLimitEventBecomesSubscriptionLimits() async throws {
        let limits = try await events().compactMap { if case .usageLimitsUpdated(let l) = $0 { l } else { nil } }.first
        #expect(limits?.map(\.label) == ["5 horas", "7 dias"])
        #expect(limits?.map(\.usedFraction) == [0.04, 0.61])
        #expect(limits?.first?.resetsAt == Date(timeIntervalSince1970: 1797775200))
    }

    @Test func declaresActivityCapabilities() {
        let caps = Harness().connector.runtimeCapabilities
        #expect(caps.activity && caps.tokenUsage && caps.plan)
    }
}
