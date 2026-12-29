import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Modelo dos textos auxiliares em cada conta")
struct AuxiliaryModelTests {
    private func model(_ id: String, _ provider: ConnectorID) -> ModelDescriptor {
        ModelDescriptor(id: id, providerID: provider, displayName: id, vendor: "V", efforts: [], defaultEffort: nil, speeds: [], isDefault: id == "m")
    }

    @Test("o modelo que só outra conta oferece dá lugar ao da conversa; sem a lista da conta, ele fica")
    func modelMissingInTheAccount() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        f.main.runtime.models = [model("m", f.agent), model("extra", f.agent)]
        await f.loadCatalog()
        let id = f.session(b)
        let session = try #require(f.sessions.session(id))
        let fixed = AgentSelection(providerID: f.agent, modelID: "extra")
        // A conta respondeu e não tem o modelo.
        #expect(f.sessions.auxiliarySelection(fixed, for: session) == session.selection)
        // A conta tem o modelo.
        child.runtime.models = [model("m", f.agent), model("extra", f.agent)]
        await f.loadCatalog()
        #expect(f.sessions.auxiliarySelection(fixed, for: session) == AgentSelection(providerID: f.agent, accountID: b.accountID, modelID: "extra"))
        // A lista da conta ainda não chegou: não dá para dizer que falta.
        f.sessions.catalog.removeAll { $0.accountID == b.accountID }
        #expect(f.sessions.auxiliarySelection(fixed, for: session) == AgentSelection(providerID: f.agent, accountID: b.accountID, modelID: "extra"))
    }
}
