import AppKit
import Foundation
import Testing
import Domain
import Application
import TestSupport

/// O idioma da interface não chega ao agente nem provoca trabalho novo.
@MainActor
@Suite("Idioma da interface e agentes")
struct InterfaceLanguageAgentTests {
    private func make(_ language: InterfaceLanguage) async -> (AppModel, FakeAccountAgent, FakeAccountAgent) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let agents = [FakeAccountAgent(id: "claude-code", displayName: "Claude Code"), FakeAccountAgent(id: "codex", displayName: "Codex")]
        for (agent, model) in zip(agents, ["opus", "gpt"]) {
            agent.runtime.models = [ModelDescriptor(id: model, providerID: agent.providerID, displayName: model.capitalized, vendor: "V",
                                                    efforts: [], defaultEffort: nil, speeds: [], isDefault: model == "opus")]
            agent.signIn("pessoa@exemplo.test")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mw-idioma-\(UUID().uuidString)")
        let model = AppModel(options: LaunchOptions(uiTesting: true, storeDirectory: folder, agents: agents))
        model.setInterfaceLanguage(language)
        await model.start()
        for agent in agents { await model.connectors.run(.connect, on: agent.providerID) }
        await model.reloadCatalog()
        return (model, agents[0], agents[1])
    }

    /// Um turno que falha, a troca de agente e o histórico repassado: é onde há mais texto escrito pelo app.
    private func conversation(_ language: InterfaceLanguage) async throws -> (texts: [String], titles: [String]) {
        let (model, claude, codex) = await make(language)
        let id = try #require(model.sessions.selectedSessionID)
        model.sessions.updateDraft(id, "Revise o relatório fictício")
        #expect(model.sessions.send(id))
        try await TestModel.waitUntil("primeiro turno") { !claude.runtime.requests.isEmpty }
        claude.runtime.emit(.failed(NormalizedError(code: "sintetico", message: AppText("common.noConnectionToTheService", "Sem conexão com o serviço."))))
        await model.sessions.waitUntilIdle(id)

        model.sessions.setSelection(id, AgentSelection(providerID: codex.providerID, modelID: "gpt"))
        model.sessions.updateDraft(id, "Continue")
        #expect(model.sessions.send(id))
        try await TestModel.waitUntil("segundo turno") { !codex.runtime.requests.isEmpty }
        codex.runtime.emit(.completed)
        await model.sessions.waitUntilIdle(id)
        let requests = claude.runtime.requests + codex.runtime.requests
        return (requests.map(\.text), requests.flatMap(\.context).map(\.title))
    }

    @Test("o agente recebe o mesmo texto nos dois idiomas, inclusive o histórico da troca")
    func agentsReceiveTheSameText() async throws {
        let portuguese = try await conversation(.portuguese), english = try await conversation(.english)
        #expect(portuguese.texts.count == 2)
        #expect(portuguese.texts == english.texts)
        #expect(portuguese.titles == english.titles)
    }

    @Test("trocar o idioma não consulta conectores nem inicia turno, e o aviso visível acompanha")
    func switchingDoesNoWork() async throws {
        let (model, claude, codex) = await make(.portuguese)
        let sessions = model.sessions.sessions
        let calls = [claude, codex].map(\.calls)
        model.showToast(AppText("common.noConnectionToTheService", "Sem conexão com o serviço."))
        #expect(model.toast == "Sem conexão com o serviço.")
        model.setInterfaceLanguage(.english)
        #expect(model.toast == "No connection to the service.")
        for _ in 0..<20 { await Task.yield() }
        #expect([claude, codex].map(\.calls) == calls)
        #expect(claude.runtime.requests.isEmpty && codex.runtime.requests.isEmpty)
        #expect(model.sessions.sessions == sessions)
    }

    @Test("o título padrão acompanha o idioma, e o digitado não muda")
    func defaultTitleFollows() throws {
        let english = Locale(identifier: "en_US")
        let selection = AgentSelection(providerID: ConnectorID("agente"), modelID: "m")
        var session = AgentSession(title: AgentSession.defaultTitle, project: "", selection: selection)
        session.setTitle(AgentSession.defaultTitle, origin: .provisional)
        #expect(UIText(session.titleText).resolved(in: english) == "New session")
        session.setTitle(AgentSession.defaultTitle, origin: .explicit)
        #expect(UIText(session.titleText).resolved(in: english) == "Nova sessão")
    }
}
