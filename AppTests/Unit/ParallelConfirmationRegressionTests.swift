import Testing
import Domain
import Application
import TestSupport

@MainActor
@Suite
struct ParallelConfirmationRegressionTests {
    @Test func confirmOnlyAvailable() async throws {
        let model = await TestModel.make(connecting: TestModel.agent)
        let id = model.sessions.createSession()
        model.sessions.updateDraft(id, "Exemplo")
        model.requestParallel(id, providers: [TestModel.agent, ConnectorID("ausente")])
        let request = try #require(model.pendingParallel)
        #expect(model.sessions.session(id)?.messages.isEmpty == true)
        model.confirmParallel(request)
        await model.sessions.waitUntilIdle(id)
        #expect(model.sessions.session(id)?.messages.filter { $0.role == .user }.count == 1)
        #expect(model.sessions.session(id)?.selection.providerID == TestModel.agent)
    }

    @Test func unavailableAccount() async throws {
        let model = await TestModel.make(connecting: TestModel.agent)
        let id = model.sessions.createSession()
        model.sessions.updateDraft(id, "Exemplo")
        model.requestParallel(id, providers: [TestModel.agent, ConnectorID("ausente")])
        #expect(model.sessions.session(id)?.draft == "Exemplo")
        let request = try #require(model.pendingParallel)
        #expect(request.selections.count == 1)
        model.pendingParallel = nil
        #expect(model.sessions.session(id)?.draft == "Exemplo")
        model.requestParallel(id, providers: request.providers)
        await model.connectors.disconnect(TestModel.agent)
        model.confirmParallel(request)
        #expect(model.sessions.session(id)?.draft == "Exemplo")
        #expect(model.sessions.session(id)?.messages.isEmpty == true)
    }
}
