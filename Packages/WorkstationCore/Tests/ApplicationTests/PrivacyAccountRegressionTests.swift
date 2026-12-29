import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite
struct PrivacyAccountRegressionTests {
    @Test func privacyRegression() async throws {
        let f = await AccountsFixture()
        let s = f.sessions
        let (ref, child) = try await f.add()
        let id = f.session(ref)
        let folder = try #require(f.accounts.book.account(ref)?.folder)
        #expect(s.send(id))
        await child.runtime.waitForRequests(1)
        s.setSelection(id, AgentSelection(providerID: f.other, modelID: "o"))
        var body = ""
        s.onNotice = { body = $0.body }
        child.runtime.emit(.failed(NormalizedError(code: "x", message: folder, recovery: folder)))
        await s.waitUntilIdle(id)
        #expect(s.session(id)?.lastError?.message == "[pasta da conta]")
        #expect(s.session(id)?.lastError?.recovery == "[pasta da conta]")
        #expect(body == "[pasta da conta]")
    }
}
