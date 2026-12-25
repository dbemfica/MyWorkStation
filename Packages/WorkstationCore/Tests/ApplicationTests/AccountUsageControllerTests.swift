import Foundation
import Testing
import Domain
@testable import Application

@Suite("Cota e consumo por agente")
@MainActor
struct AccountUsageControllerTests {
    private struct Runtime: AgentRuntimePort {
        var providerID: ConnectorID
        var runtimeCapabilities: AgentRuntimeCapabilities
        var windows: [UsageLimitWindow]?
        var tokens: [AccountTokenTotal]?

        func usageLimits() async -> [UsageLimitWindow]? { windows }
        func accountTokens() async -> [AccountTokenTotal]? { tokens }
        func availableModels() async throws -> [ModelDescriptor] { [] }
        func startTurn(_ request: AgentTurnRequest) -> AsyncThrowingStream<AgentEvent, Error> { AsyncThrowingStream { $0.finish() } }
        func cancelTurn(runID: RunID) async {}
        func respond(to approval: ApprovalRequest, decision: ApprovalDecision) async {}
        func steer(runID: RunID, request: AgentTurnRequest) async throws {}
    }

    private func controller(_ runtimes: [Runtime]) -> SessionsController {
        SessionsController(runtimeResolver: { id in runtimes.first { $0.providerID == id } })
    }

    @Test func refreshKeepsQuotaAndTokensOfEachAgent() async {
        let full = ConnectorID("completo"), none = ConnectorID("mudo"), broken = ConnectorID("quebrado")
        let window = UsageLimitWindow(id: "w", label: "7 dias", usedFraction: 0.5, resetsAt: nil)
        var both = AgentRuntimeCapabilities.none
        both.usageLimits = true
        both.accountTokens = true
        let sessions = controller([
            Runtime(providerID: full, runtimeCapabilities: both, windows: [window],
                    tokens: [AccountTokenTotal(label: "Total", tokens: 42)]),
            Runtime(providerID: none, runtimeCapabilities: .none),
            Runtime(providerID: broken, runtimeCapabilities: both),
        ])
        await sessions.refreshUsageLimits(providers: [full, none, broken])

        #expect(sessions.usageLimits[full]?.windows == [window])
        #expect(sessions.accountTokens[full]?.map(\.tokens) == [42])
        #expect(sessions.quotaNotice(full) == nil)
        #expect(sessions.tokensNotice(full) == nil)
        #expect(sessions.quotaNotice(none) == "Este agente não informa a cota.")
        #expect(sessions.tokensNotice(none) == "Este agente não informa o total de tokens da conta.")
        #expect(sessions.quotaNotice(broken) == "Não foi possível ler a cota agora.")
        #expect(sessions.tokensNotice(broken) == "Não foi possível ler os tokens da conta agora.")
    }

    @Test func reportSumsAppTokensByAgent() {
        var session = AgentSession(title: "Sintética", project: "P", selection: AgentSelection(providerID: ConnectorID("a"), modelID: "m"))
        session.recordUsage(UsageRecord(runID: RunID("1"), providerID: ConnectorID("a"), modelID: "m", date: Date(),
                                        usage: TokenUsage(inputTokens: 10, outputTokens: 5)))
        session.recordUsage(UsageRecord(runID: RunID("2"), providerID: ConnectorID("a"), modelID: "n", date: Date(),
                                        usage: TokenUsage(inputTokens: 1, outputTokens: 1)))
        let report = UsageReport(sessions: [session])
        #expect(report.usage(of: ConnectorID("a")).totalTokens == 17)
        #expect(report.usage(of: ConnectorID("b")).totalTokens == 0)
    }
}
