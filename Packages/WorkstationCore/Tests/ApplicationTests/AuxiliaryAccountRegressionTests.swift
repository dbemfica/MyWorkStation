import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite
struct AuxiliaryAccountRegressionTests {
    @Test func auxiliaryRegression() async throws {
        let f = await AccountsFixture()
        let s = f.sessions
        let id = f.session(f.mainRef)
        let fixed = AgentSelection(providerID: f.agent, modelID: "fixo")
        let session = try #require(s.session(id))
        #expect(s.auxiliarySelection(fixed, for: session) == fixed)
    }
}
