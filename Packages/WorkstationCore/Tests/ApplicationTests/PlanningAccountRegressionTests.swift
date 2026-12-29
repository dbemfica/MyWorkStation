import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite
struct PlanningAccountRegressionTests {
    @Test func planningRegression() async throws {
        let f = await AccountsFixture()
        let s = f.sessions
        let (ref, _) = try await f.add()
        f.main.runtime.capabilities.planMode = true
        let id = f.session(f.mainRef)
        #expect(s.setPlanning(id, true))
        s.pickReference(id, ContextItem(kind: .issue, source: RepositoryReference.gitHub, title: "#42 Filtro",
                                        externalID: "https://exemplo.test/42", scope: "exemplo/app"))
        let next = try #require(s.newConversation(from: id, with: ref))
        #expect(s.session(next)?.isPlanning == true)
        #expect(s.session(next)?.refinableCards.count == 1)
        #expect(s.session(id)?.referencePicks.isEmpty == true)
    }
}
