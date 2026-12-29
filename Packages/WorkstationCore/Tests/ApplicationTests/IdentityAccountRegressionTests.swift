import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite
struct IdentityAccountRegressionTests {
    @Test func identityRegression() async throws {
        let f = await AccountsFixture()
        let (ref, child) = try await f.add()
        for (agent, account) in [(f.main, f.mainRef), (child, ref)] {
            agent.signIn("nova@exemplo.test")
            await f.accounts.recheck()
            f.accounts.confirmIdentity(account)
            #expect(f.accounts.state(account).details?.identity == "nova@exemplo.test")
            #expect(f.accounts.block(account) == nil)
        }
    }
}
