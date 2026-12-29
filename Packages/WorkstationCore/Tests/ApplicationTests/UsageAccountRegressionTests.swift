import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite
struct UsageAccountRegressionTests {
    @Test func usageRegression() async throws {
        let f = await AccountsFixture()
        let s = f.sessions
        var session = AgentSession(title: "S", project: "P", selection: AgentSelection(providerID: f.agent, modelID: "m"))
        for i in 1...2 {
            session.recordUsage(UsageRecord(runID: RunID(String(i)), providerID: f.agent, accountID: i == 1 ? nil : .main,
                                            modelID: "m", date: Date(), usage: TokenUsage(inputTokens: i)))
        }
        s.restore(sessions: [session], selected: session.id, favorites: [])
        #expect(s.usageReport().bySession.map(\.usage.totalTokens) == [3])
        try await f.add()
        #expect(s.usageReport().bySession.count == 2)
    }
}
