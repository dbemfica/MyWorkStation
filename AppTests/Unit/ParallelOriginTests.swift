import AppKit
import Foundation
import Testing
import Domain
import Application
import TestSupport

@MainActor
@Suite("Envio em paralelo e a conversa de origem")
struct ParallelOriginTests {
    private let claude = ConnectorID("claude-code"), codex = ConnectorID("codex")

    private func make(_ ids: [String]) async -> (AppModel, [FakeAccountAgent]) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let agents = ids.map { FakeAccountAgent(id: $0, displayName: $0) }
        for agent in agents {
            agent.runtime.models = ["padrao", "escolhido"].map {
                ModelDescriptor(id: "\(agent.providerID.rawValue)-\($0)", providerID: agent.providerID, displayName: $0, vendor: "V",
                                efforts: [], defaultEffort: nil, speeds: [], isDefault: $0 == "padrao")
            }
            agent.signIn("pessoa@exemplo.test")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mw-paralelo-\(UUID().uuidString)")
        let model = AppModel(options: LaunchOptions(uiTesting: true, storeDirectory: folder, agents: agents))
        await model.start()
        for agent in agents { await model.connectors.run(.connect, on: agent.providerID) }
        await model.reloadCatalog()
        return (model, agents)
    }

    private func draft(in model: AppModel) throws -> SessionID {
        let id = try #require(model.sessions.selectedSessionID)
        model.sessions.setSelection(id, AgentSelection(providerID: claude, modelID: "claude-code-escolhido"))
        model.sessions.updateDraft(id, "Comparar")
        return id
    }

    @Test("com um agente só não há o que comparar: nada é enviado e o modelo escolhido fica")
    func singleAgent() async throws {
        let (model, agents) = await make(["claude-code"])
        let id = try draft(in: model)
        #expect(!model.canRunInAllAgents(id))
        model.requestParallel(id)
        #expect(model.pendingParallel == nil)
        #expect(model.sessions.session(id)?.draft == "Comparar")
        #expect(model.sessions.session(id)?.selection.modelID == "claude-code-escolhido")
        #expect(agents[0].runtime.requests.isEmpty)
    }

    @Test("com dois agentes, os dois recebem, um deles na própria conversa")
    func twoAgents() async throws {
        let (model, agents) = await make(["claude-code", "codex"])
        let id = try draft(in: model)
        #expect(model.canRunInAllAgents(id))
        model.requestParallel(id)
        #expect(model.pendingParallel == nil)
        for agent in agents { await agent.runtime.waitForRequests(1) }
        #expect(agents[0].runtime.requests.map(\.sessionID) == [id])
        #expect(agents[1].runtime.requests.first?.sessionID != id)
        for agent in agents { agent.runtime.emit(.completed) }
    }

    @Test("a conversa do segundo agente da lista continua nele, com o modelo escolhido")
    func secondAgentKeepsTheConversation() async throws {
        let (model, agents) = await make(["claude-code", "codex"])
        let id = try draft(in: model)
        let chosen = AgentSelection(providerID: codex, modelID: "codex-escolhido")
        model.sessions.setSelection(id, chosen)
        model.requestParallel(id)
        for agent in agents { await agent.runtime.waitForRequests(1) }
        #expect(model.sessions.session(id)?.selection.account == chosen.account)
        #expect(model.sessions.session(id)?.selection.modelID == chosen.modelID)
        #expect(agents[1].runtime.requests.map(\.sessionID) == [id])
        #expect(agents[0].runtime.requests.first?.sessionID != id)
        for agent in agents { agent.runtime.emit(.completed) }
    }

    @Test("o agente que desconecta não passa a conversa aberta para outro")
    func disconnectedAgentKeepsTheConversation() async throws {
        let (model, agents) = await make(["claude-code", "codex"])
        let id = try draft(in: model)
        await model.connectors.run(.disconnect, on: claude)
        await model.reloadCatalog()
        #expect(model.sessions.session(id)?.selection.providerID == claude)
        #expect(model.sessions.session(id)?.selection.modelID == "claude-code-escolhido")
        model.send()
        #expect(model.sessions.session(id)?.draft == "Comparar")
        #expect(agents[1].runtime.requests.isEmpty)
    }

    @Test("login trocado no Terminal: enviar pelo app não entrega nada à outra conta e pede confirmação")
    func changedLoginStopsTheSend() async throws {
        let (model, agents) = await make(["claude-code", "codex"])
        let id = try draft(in: model)
        agents[0].signIn("intruso@exemplo.test")
        model.send()
        try await TestModel.waitUntil("o envio deveria parar sozinho") { !model.sessions.isRunning(id) }
        #expect(agents.allSatisfy { $0.runtime.requests.isEmpty })
        #expect(model.sessions.session(id)?.draft == "Comparar")
        #expect(model.accountNotice(for: try #require(model.sessions.info(id)))?.action == .confirmIdentity)
    }

    @Test("sem a conta da conversa, o outro agente trabalha numa sessão ligada, e o aviso diz isso", arguments: [true, false])
    func unavailableOrigin(alsoIn: Bool) async throws {
        let (model, agents) = await make(["claude-code", "codex"])
        let id = try draft(in: model)
        await model.connectors.run(.disconnect, on: claude)
        if alsoIn { model.requestParallel(id, providers: [claude, codex]) } else { model.requestParallel(id) }
        let request = try #require(model.pendingParallel)
        #expect(request.message.contains("sessão ligada"))
        model.confirmParallel(request)
        await agents[1].runtime.waitForRequests(1)
        let origin = try #require(model.sessions.session(id))
        #expect(origin.selection.providerID == claude)
        #expect(origin.draft == "Comparar")
        #expect(origin.messages.isEmpty)
        let sibling = try #require(agents[1].runtime.requests.first?.sessionID)
        #expect(sibling != id)
        #expect(model.sessions.parallelSiblings(of: id).map(\.id) == [sibling])
        #expect(model.sessions.selectedSessionID == id)
        agents[1].runtime.emit(.completed)
    }
}
