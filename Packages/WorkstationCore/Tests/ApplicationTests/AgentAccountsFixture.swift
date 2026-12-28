import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// Duas contas sintéticas do mesmo agente, mais um segundo agente.
@MainActor
final class AccountsFixture {
    let agent = ConnectorID("agente"), other = ConnectorID("outro")
    let main: FakeAccountAgent
    let second: FakeAccountAgent
    let connectors: ConnectorsController
    let accounts: AgentAccountsController
    let sessions: SessionsController
    var mainRef: AgentAccountRef { AgentAccountRef(agent, .main) }

    init(book: AgentAccountBook = AgentAccountBook()) async {
        main = FakeAccountAgent(id: "agente", displayName: "Agente")
        second = FakeAccountAgent(id: "outro", displayName: "Outro")
        for (runtime, model) in [(main.runtime, "m"), (second.runtime, "o")] {
            runtime.models = [ModelDescriptor(id: model, providerID: runtime.providerID, displayName: model.uppercased(), vendor: "V",
                                              efforts: [], defaultEffort: nil, speeds: [], isDefault: model == "m")]
        }
        main.signIn("principal@exemplo.test")
        second.signIn("outro@exemplo.test")
        connectors = ConnectorsController(registry: try! ConnectorRegistry([main, second]), enabled: [agent, other])
        accounts = AgentAccountsController(connectors: connectors, book: book, root: "/simulado/contas",
                                           folders: AccountFolders(create: { _ in }, exists: { $0.hasPrefix("/simulado") }))
        sessions = SessionsController(runtimeResolver: { _ in nil })
        sessions.accounts = accounts
        accounts.onRuntime = { [weak sessions] runtime, ref in sessions?.observe(runtime, account: ref) }
        connectors.onStateChange = { [weak accounts] id, state in accounts?.noteMainState(id, state) }
        await connectors.refreshAll()
        for agent in [main, second] { sessions.observe(agent, account: AgentAccountRef(agent.providerID, .main)) }
        await accounts.refreshAll()
        await loadCatalog()
    }

    /// Conta nova já conectada.
    @discardableResult
    func add(_ name: String = "Empresa", identity: String = "empresa@exemplo.test", to provider: ConnectorID? = nil) async throws
        -> (ref: AgentAccountRef, agent: FakeAccountAgent) {
        let ref = try await accounts.add(to: provider ?? agent, name: name)
        let child = try #require(accounts.connector(ref) as? FakeAccountAgent)
        child.signIn(identity)
        await accounts.run(.connect, on: ref)
        await loadCatalog()
        return (ref, child)
    }

    func loadCatalog() async {
        sessions.catalog = await AgentCatalog().load(accounts: accounts.runtimes(), unavailable: [:]).models
    }

    func session(_ ref: AgentAccountRef, model: String = "m", text: String = "Oi") -> SessionID {
        let id = sessions.createSession()
        sessions.setSelection(id, AgentSelection(providerID: ref.providerID, accountID: ref.accountID, modelID: model))
        sessions.updateDraft(id, text)
        return id
    }

    func finish(_ id: SessionID, _ runtime: FakeAgentRuntime, run: String, text: String = "Pronto") async {
        runtime.emit(.accepted(runID: RunID(run), providerSessionRef: "ref-\(run)"))
        runtime.emit(.textDelta(text))
        runtime.emit(.completed)
        await sessions.waitUntilIdle(id)
    }

    func settle(_ condition: () -> Bool, _ line: SourceLocation = #_sourceLocation) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(3)) }
        #expect(condition(), sourceLocation: line)
    }
}
