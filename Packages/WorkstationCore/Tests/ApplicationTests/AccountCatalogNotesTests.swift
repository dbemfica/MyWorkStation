import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Por que a lista de modelos de uma conta está vazia")
struct AccountCatalogNotesTests {
    private let agent = ConnectorID("agente")
    private var main: AgentAccountRef { AgentAccountRef(agent, .main) }
    private var second: AgentAccountRef { AgentAccountRef(agent, AccountID("b")) }

    private func sessions(_ result: AgentCatalog.Result) -> SessionsController {
        let sessions = SessionsController(runtimeResolver: { _ in nil })
        sessions.publish(result)
        return sessions
    }

    @Test("a falha de uma conta não aparece na outra")
    func failureStaysInItsAccount() async {
        let result = await AgentCatalog().load(accounts: [(main, FakeAgentRuntime(providerID: agent)), (second, FailingRuntime(providerID: agent))], unavailable: [:])
        let sessions = sessions(result)
        #expect(sessions.catalogNote(main) == nil)
        #expect(sessions.catalogNote(second)?.contains("Não foi possível carregar") == true)
    }

    @Test("a principal desconectada não esconde a falha da outra conta")
    func disconnectedMainDoesNotHideTheFailure() async {
        let result = await AgentCatalog().load(accounts: [(second, FailingRuntime(providerID: agent))], unavailable: [agent: "Conecte o Agente."])
        let sessions = sessions(result)
        #expect(sessions.catalogNote(main) == "Conecte o Agente.")
        #expect(sessions.catalogNote(second)?.contains("Não foi possível carregar") == true)
    }
}
