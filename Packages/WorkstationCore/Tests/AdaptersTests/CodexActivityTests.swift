import Foundation
import Testing
import Domain
import Application
@testable import Adapters

@Suite("Codex: atividade, uso, plano e limites")
struct CodexActivityTests {
    typealias Harness = CodexConnectorTests.Harness

    func request(ref: String? = nil) -> AgentTurnRequest {
        AgentTurnRequest(sessionID: SessionID(), providerSessionRef: ref, text: "Corrija o login",
                         selection: AgentSelection(providerID: ConnectorID("codex"), modelID: "gpt-5.5", effort: "high"),
                         context: [], workingDirectory: "/tmp/projeto")
    }

    func run(_ h: Harness, notifications: [JSONValue]) async throws -> [AgentEvent] {
        h.transport.on("turn/start", result: ["turn": ["id": "U1", "status": "inProgress", "items": []]])
        // Conta os turnos anteriores: as notificações só valem depois do `turn/start` deste turno.
        let previousTurns = h.transport.sent("turn/start").count
        let stream = h.connector.startTurn(request())
        let collector = Task { var e: [AgentEvent] = []; for try await x in stream { e.append(x) }; return e }
        await h.transport.waitFor("turn/start", count: previousTurns + 1)
        h.transport.notify("turn/started", ["threadId": "T1", "turn": ["id": "U1", "status": "inProgress", "items": []]])
        for n in notifications { h.transport.notify(n["method"]!.string!, n["params"]!) }
        return try await collector.value
    }

    @Test func threadResponseBecomesSessionInfo() async throws {
        let h = Harness()
        h.transport.on("thread/start", result: ["thread": ["id": "T1"], "model": "gpt-5.5", "modelProvider": "openai", "serviceTier": nil,
                                                "cwd": "/tmp/projeto", "approvalPolicy": "on-request", "approvalsReviewer": "user",
                                                "sandbox": ["type": "workspaceWrite", "writableRoots": [], "networkAccess": false,
                                                            "excludeTmpdirEnvVar": false, "excludeSlashTmp": false],
                                                "reasoningEffort": "high", "disabledPluginIds": [], "instructionSources": []])
        let events = try await run(h, notifications: [["method": "turn/completed", "params": ["threadId": "T1", "turn": ["id": "U1", "status": "completed", "items": []]]]])
        let info = events.compactMap { if case .sessionInfo(let i) = $0 { i } else { nil } }.first
        #expect(info?.model == "gpt-5.5")
        #expect(info?.workingDirectory == "/tmp/projeto")
        #expect(info?.effort == "high")
        #expect(info?.permissionDescription == "on-request · workspace-write")
        #expect(info?.cliVersion == "0.179.0")
    }

    @Test func itemsBecomeActivityUsagePlanAndLimits() async throws {
        let h = Harness()
        h.transport.on("thread/start", result: ["thread": ["id": "T1"]])
        let events = try await run(h, notifications: Fixture.json("turn-activity").array!)

        let started = events.compactMap { if case .activityStarted(let a) = $0 { a } else { nil } }
        #expect(started.map(\.id) == ["C1", "F1", "M1", "W1", "R1"])
        #expect(started.map(\.kind) == [.command, .fileChange, .mcpToolCall, .webSearch, .reasoning])
        #expect(started[0].title == "swift test")
        #expect(started[0].input == "/tmp/projeto")
        #expect(started[0].runID == RunID("U1"))
        #expect(started[1].title == "Login.swift e mais 1 arquivo")
        #expect(started[1].input == "/tmp/projeto/Sources/Login.swift\n/tmp/projeto/README.md")
        #expect(started[2].title == "github · search_issues")
        #expect(started[2].input == #"{"q":"login"}"#)
        #expect(started[3].title == "swift testing parameterized")

        #expect(events.contains(.activityUpdated(ActivityUpdate(id: "C1", outputDelta: "Building...\n"))))
        let completed = events.compactMap { if case .activityCompleted(let u) = $0 { u } else { nil } }
        #expect(completed.map(\.id) == ["C1", "F1", "M1", "W1", "R1"])
        #expect(completed[0] == ActivityUpdate(id: "C1", output: "Building...\n1 test failed\n", exitCode: 1, state: .failed))
        #expect(completed[1].state == .completed)
        #expect(completed[1].output?.contains("+new") == true)
        #expect(completed[2].output == "2 issues")
        #expect(completed[4].output == "Comparando as duas abordagens.")

        let plan = events.compactMap { if case .planUpdated(let p) = $0 { p } else { nil } }.first
        #expect(plan?.explanation == "Corrigir o login")
        #expect(plan?.steps.map(\.status) == [.completed, .inProgress, .pending])
        #expect(plan?.runID == RunID("U1"))

        let usage = events.compactMap { if case .usageUpdated(let u) = $0 { u } else { nil } }.first
        #expect(usage?.inputTokens == 3000)
        #expect(usage?.cachedInputTokens == 8000)
        #expect(usage?.outputTokens == 1000)
        #expect(usage?.reasoningTokens == 400)
        #expect(usage?.contextTokens == 9000)
        #expect(usage?.contextWindow == 400000)

        #expect(events.contains { if case .providerNotice(let n) = $0 { n.text.contains("gpt-5.5-mini") } else { false } })
        let limits = events.compactMap { if case .usageLimitsUpdated(let l) = $0 { l } else { nil } }.first
        #expect(limits?.map(\.label) == ["5 horas", "7 dias"])
        #expect(limits?.first?.usedFraction == 0.42)
        #expect(events.last == .completed)
    }

    @Test func turnUsageIsTheDifferenceFromThePreviousTurn() async throws {
        let h = Harness()
        h.transport.on("thread/start", result: ["thread": ["id": "T1"]])
        func usage(_ input: Int) -> JSONValue {
            ["method": "thread/tokenUsage/updated", "params": ["threadId": "T1", "turnId": "U1", "tokenUsage": [
                "total": ["totalTokens": .number(Double(input + 10)), "inputTokens": .number(Double(input)), "cachedInputTokens": 0,
                          "cacheWriteInputTokens": 0, "outputTokens": 10, "reasoningOutputTokens": 0],
                "last": ["totalTokens": 50, "inputTokens": 40, "cachedInputTokens": 0, "cacheWriteInputTokens": 0, "outputTokens": 10, "reasoningOutputTokens": 0],
                "modelContextWindow": nil]]]
        }
        let done: JSONValue = ["method": "turn/completed", "params": ["threadId": "T1", "turn": ["id": "U1", "status": "completed", "items": []]]]
        _ = try await run(h, notifications: [usage(100), done])
        let second = try await run(h, notifications: [usage(160), done])
        let turn = second.compactMap { if case .usageUpdated(let u) = $0 { u } else { nil } }.first
        #expect(turn?.inputTokens == 60)
        #expect(turn?.outputTokens == 0)
    }

    @Test func readsSubscriptionLimitsWithoutCallingTheModel() async throws {
        let h = Harness()
        h.transport.on("account/rateLimits/read", result: Fixture.json("rate-limits"))
        #expect(h.connector.runtimeCapabilities.usageLimits)
        let windows = try #require(await h.connector.usageLimits())
        #expect(windows.map(\.id) == ["codex.primary", "codex.secondary"])
        #expect(windows[0].usedFraction == 0.425)
        #expect(windows[0].resetsAt == Date(timeIntervalSince1970: 1797760000))
        #expect(h.transport.sent("turn/start").isEmpty)
    }

    @Test func declaresActivityCapabilities() {
        let caps = Harness().connector.runtimeCapabilities
        #expect(caps.activity && caps.tokenUsage && caps.plan)
    }
}
