import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// O cabeçalho do turno mostra o modelo, o esforço e a conta do envio, não os do seletor.
@Suite("Seleção do turno")
struct TurnSelectionTests {
    private let provider = ConnectorID("agente-sintetico")

    private func turn(_ session: AgentSession) throws -> ConversationTurn {
        try #require(ConversationTurn.blocks(in: session, hideActivity: false)
            .compactMap { if case .turn(let turn) = $0 { turn } else { nil } }.first)
    }

    @MainActor
    @Test("o turno em andamento guarda a seleção do pedido, mesmo se a da conversa mudar")
    func keepsTheRequestSelection() async throws {
        let runtime = FakeAgentRuntime(providerID: provider)
        let sessions = SessionsController(runtimeResolver: { _ in runtime })
        let id = sessions.createSession(project: "Teste")
        let sent = AgentSelection(providerID: provider, modelID: "modelo-a", effort: "low")
        sessions.setSelection(id, sent)
        sessions.updateDraft(id, "Verifique o exemplo")
        #expect(sessions.send(id))
        await runtime.waitForRequests(1)
        sessions.setSelection(id, AgentSelection(providerID: provider, modelID: "modelo-b", effort: "high"))
        let session = try #require(sessions.session(id))
        #expect(session.selection.modelID == "modelo-b")
        let turn = try turn(session)
        #expect(turn.status == .working)
        #expect(turn.selection == sent)
        #expect(turn.providerID == provider)
        runtime.emit(.completed)
        await sessions.waitUntilIdle(id)
    }

    @Test("sem seleção no pedido, vale a da primeira resposta")
    func fallsBackToTheAnswer() throws {
        let used = AgentSelection(providerID: provider, accountID: AccountID("b"), modelID: "modelo-a", effort: "low")
        var session = AgentSession(title: "Histórico", project: "Teste", selection: AgentSelection(providerID: ConnectorID("outro"), modelID: "novo"))
        session.messages = [Message(role: .user, text: "Pergunta"), Message(role: .agent, text: "Resposta", selection: used)]
        #expect(try turn(session).selection == used)
        session.messages[1].selection = nil
        #expect(try turn(session).selection == nil)
        #expect(try turn(session).providerID == nil)
    }
}
