import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite
struct ParallelAccountRegressionTests {
    @Test func parallelRegression() async throws {
        let f = await AccountsFixture()
        let s = f.sessions
        let (ref, child) = try await f.add()
        let id = f.session(ref)
        let other = AgentSelection(providerID: f.other, modelID: "o")
        let first = AgentSelection(providerID: f.agent, modelID: "m")
        #expect(s.send(id))
        await child.runtime.waitForRequests(1)
        await f.finish(id, child.runtime, run: "a")
        s.setSelection(id, other)
        s.updateDraft(id, "Comparar")
        let ids = s.startParallel(id, selections: [first, other])
        await f.settle { child.runtime.requests.count + f.second.runtime.requests.count >= 3 }
        #expect(ids.count == 2)
        #expect(child.runtime.requests.count == 2)
        #expect(f.second.runtime.requests.count == 1)
        #expect(f.main.runtime.requests.isEmpty)
        child.runtime.emit(.completed)
        f.second.runtime.emit(.completed)
    }
}
