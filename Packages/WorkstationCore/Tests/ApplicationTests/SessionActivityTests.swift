import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Atividade, uso e plano na sessão")
struct SessionActivityTests {
    let codex = ConnectorID("codex")

    func start(_ text: String = "Rode os testes") async -> (SessionsController, FakeAgentRuntime, SessionID) {
        let runtime = FakeAgentRuntime(providerID: codex)
        let controller = SessionsController(runtimeResolver: { $0 == runtime.providerID ? runtime : nil })
        let id = controller.createSession(project: "P")
        controller.setSelection(id, AgentSelection(providerID: codex, modelID: "gpt"))
        controller.updateDraft(id, text)
        #expect(controller.send(id))
        await runtime.waitForRequests(1)
        runtime.emit(.accepted(runID: RunID("r1"), providerSessionRef: "t1"))
        return (controller, runtime, id)
    }

    func settle() async { try? await Task.sleep(for: .milliseconds(30)) }

    @Test func activitySplitsAgentTextAndKeepsOrder() async {
        let (controller, runtime, id) = await start()
        runtime.emit(.textDelta("Vou rodar."))
        runtime.emit(.activityStarted(ActivityItem(id: "c1", kind: .command, title: "swift test", input: "/p")))
        runtime.emit(.activityUpdated(ActivityUpdate(id: "c1", outputDelta: "ok\n")))
        runtime.emit(.activityCompleted(ActivityUpdate(id: "c1", exitCode: 0)))
        runtime.emit(.textDelta("Passaram."))
        runtime.emit(.completed)
        await controller.waitUntilIdle(id)
        let s = controller.session(id)!
        let kinds = s.timeline.map { entry -> String in
            switch entry {
            case .message(let m): "\(m.role.rawValue):\(m.text)"
            case .activity(let a): "act:\(a.title):\(a.state.rawValue):\(a.output)"
            }
        }
        #expect(kinds == ["user:Rode os testes", "agent:Vou rodar.", "act:swift test:completed:ok\n", "agent:Passaram."])
        #expect(s.activities[0].runID == RunID("r1"))
        #expect(s.activities[0].exitCode == 0)
    }

    @Test func unfinishedActivityIsClosedWhenTheTurnFails() async {
        let (controller, runtime, id) = await start()
        runtime.emit(.activityStarted(ActivityItem(id: "c1", kind: .command, title: "sleep 60")))
        runtime.emit(.failed(NormalizedError(code: "x", message: "caiu")))
        await controller.waitUntilIdle(id)
        #expect(controller.session(id)?.activities.first?.state == .failed)
    }

    @Test func interruptedActivityIsMarkedDeclined() async {
        let (controller, runtime, id) = await start()
        runtime.emit(.activityStarted(ActivityItem(id: "c1", kind: .command, title: "sleep 60")))
        runtime.emit(.cancelled)
        await controller.waitUntilIdle(id)
        #expect(controller.session(id)?.activities.first?.state == .declined)
    }

    @Test func usagePlanAndSessionInfoAreStored() async {
        let (controller, runtime, id) = await start()
        runtime.emit(.sessionInfo(RuntimeSessionInfo(model: "gpt-efetivo", workingDirectory: "/p", cliVersion: "0.179.0")))
        runtime.emit(.planUpdated(AgentPlan(steps: [.init(text: "Ler", status: .completed), .init(text: "Testar", status: .inProgress)])))
        runtime.emit(.usageUpdated(TokenUsage(inputTokens: 100, cachedInputTokens: 50, outputTokens: 20, contextTokens: 170, contextWindow: 1000)))
        runtime.emit(.usageUpdated(TokenUsage(inputTokens: 200, cachedInputTokens: 50, outputTokens: 40, contextTokens: 290, contextWindow: 1000)))
        runtime.emit(.usageLimitsUpdated([UsageLimitWindow(id: "5h", label: "5 horas", usedFraction: 0.2, resetsAt: nil)]))
        runtime.emit(.completed)
        await controller.waitUntilIdle(id)
        let s = controller.session(id)!
        #expect(s.runtimeInfo?.model == "gpt-efetivo")
        #expect(s.plan?.runID == RunID("r1"))
        #expect(s.plan?.completedCount == 1)
        #expect(s.usageRecords.count == 1)
        #expect(s.usageRecords[0].usage.inputTokens == 200)
        #expect(s.usageRecords[0].modelID == "gpt-efetivo")
        #expect(s.contextUsage?.contextTokens == 290)
        #expect(controller.usageLimits[codex]?.windows.first?.usedFraction == 0.2)
    }

    @Test func providerNoticeBecomesSystemMessage() async {
        let (controller, runtime, id) = await start()
        runtime.emit(.providerNotice(ProviderNotice(level: .warning, text: "Modelo redirecionado para gpt-mini.")))
        runtime.emit(.completed)
        await controller.waitUntilIdle(id)
        #expect(controller.session(id)?.messages.contains { $0.role == .system && $0.text.contains("redirecionado") } == true)
    }

    @Test func restoreClosesActivityLeftRunning() {
        var s = AgentSession(title: "A", project: "P", selection: AgentSelection(providerID: codex, modelID: "m"))
        s.status = .running
        s.startActivity(ActivityItem(id: "c1", kind: .command, title: "sleep 60"))
        s.startActivity(ActivityItem(id: "c2", kind: .command, title: "ls", state: .completed))
        let restored = PersistedState(sessions: [s], selectedSessionID: nil, preferences: .init()).preparedForRestore()
        #expect(restored.sessions[0].activities.map(\.state) == [.declined, .completed])
    }

    @Test func persistedSchemaIsVersionTwo() {
        #expect(PersistedState.currentSchemaVersion == 2)
    }
}
