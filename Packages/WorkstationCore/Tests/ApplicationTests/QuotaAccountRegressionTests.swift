import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite
struct QuotaAccountRegressionTests {
    @Test func quotaRegression() async throws {
        let f = await AccountsFixture()
        let s = f.sessions
        f.main.runtime.capabilities.accountTokens = true
        let gate = AsyncStream<Void>.makeStream()
        f.main.holdUsage { for await _ in gate.stream { break } }
        f.main.setUsage(windows: [], tokens: [AccountTokenTotal(label: "Total", tokens: 123)])
        let read = Task { await s.refreshUsage(accounts: [f.mainRef]) }
        await f.settle { s.usage(of: f.mainRef).isLoading }
        s.noteUsageLimits([UsageLimitWindow(id: "h", label: "Hora", usedFraction: 0.4, resetsAt: nil)], for: f.mainRef)
        gate.continuation.finish()
        await read.value
        #expect(s.usage(of: f.mainRef).tokens?.first?.tokens == 123)
        #expect(s.usage(of: f.mainRef).windows?.first?.usedFraction == 0.4)
    }
}
