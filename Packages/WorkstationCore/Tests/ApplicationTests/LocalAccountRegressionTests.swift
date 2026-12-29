import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite
struct LocalAccountRegressionTests {
    @Test func localRegression() async throws {
        let f = await AccountsFixture()
        let s = f.sessions
        let id = f.session(f.mainRef, text: "/context")
        f.main.signIn("nova@exemplo.test")
        await f.accounts.recheck()
        #expect(s.send(id))
        s.updateDraft(id, "/externo")
        #expect(!s.send(id))
        s.updateDraft(id, "Mensagem")
        #expect(!s.send(id))
        #expect(f.main.runtime.requests.isEmpty)
    }
}
