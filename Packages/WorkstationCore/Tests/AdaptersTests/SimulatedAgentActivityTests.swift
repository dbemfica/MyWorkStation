import Foundation
import Testing
import Domain
import Application
@testable import Adapters

@Suite("Agente simulado: atividade e uso")
struct SimulatedAgentActivityTests {
    func run(_ text: String) async throws -> [AgentEvent] {
        let agent = SimulatedAgentConnector()
        let request = AgentTurnRequest(sessionID: SessionID(), providerSessionRef: nil, text: text,
                                       selection: AgentSelection(providerID: agent.providerID, modelID: "sim-rapido"),
                                       context: [], workingDirectory: "/tmp/sim")
        var events: [AgentEvent] = []
        for try await e in agent.startTurn(request) { events.append(e) }
        return events
    }

    @Test func everyTurnReportsSessionInfoAndUsage() async throws {
        let events = try await run("Olá")
        #expect(events.contains(.sessionInfo(RuntimeSessionInfo(model: "sim-rapido", workingDirectory: "/tmp/sim",
                                                                permissionDescription: "Simulado", cliVersion: "1.0"))))
        let usage = events.compactMap { if case .usageUpdated(let u) = $0 { u } else { nil } }.first
        #expect(usage?.contextWindow == 200_000)
        #expect((usage?.totalTokens ?? 0) > 0)
        #expect(!events.contains { if case .activityStarted = $0 { true } else { false } })
        #expect(events.last == .completed)
    }

    @Test func mentioningACommandRunsASimulatedCommandWithPlan() async throws {
        let events = try await run("rode um comando")
        let started = events.compactMap { if case .activityStarted(let a) = $0 { a } else { nil } }
        #expect(started.map(\.title) == ["echo ok"])
        #expect(started.first?.kind == .command)
        #expect(events.contains(.activityCompleted(ActivityUpdate(id: started[0].id, output: "ok\n", exitCode: 0, state: .completed))))
        let plan = events.compactMap { if case .planUpdated(let p) = $0 { p } else { nil } }.last
        #expect(plan?.steps.allSatisfy { $0.status == .completed } == true)
    }

    @Test func rodarAlsoRunsTheSimulatedCommand() async throws {
        let events = try await run("rodar testes")
        #expect(events.contains { if case .activityStarted(let a) = $0 { a.title == "echo ok" } else { false } })
    }

    @Test func devagarMakesALongerTurn() async throws {
        let clock = ContinuousClock()
        let start = clock.now
        _ = try await run("devagar")
        #expect(clock.now - start > .seconds(2))
    }

    @Test func declaresActivityCapabilities() {
        let caps = SimulatedAgentConnector().runtimeCapabilities
        #expect(caps.activity && caps.tokenUsage && caps.plan)
    }
}
