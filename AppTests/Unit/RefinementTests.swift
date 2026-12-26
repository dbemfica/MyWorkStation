import Application
import Domain
import Foundation
import Testing

@MainActor
@Suite("Refinamento no app")
struct RefinementTests {
    /// Sessão com pasta e a issue simulada 102 escolhida no menu `#`.
    private func model() async throws -> (AppModel, SessionID) {
        let model = await TestModel.make(connecting: TestModel.agent, AppModel.gitHubID)
        let id = try #require(model.sessions.selectedSessionID)
        model.sessions.setProject(id, project: "Exemplo", workingDirectory: "/projeto-sintetico")
        model.sessions.setSelection(id, AgentSelection(providerID: TestModel.agent, modelID: "sim-rapido"))
        model.addReference(RepositoryReference(kind: .issue, number: 102, title: "Renovar token expirado", repository: "exemplo/simulado", state: .open,
                                               url: URL(string: "https://github.com/exemplo/simulado/issues/102")), to: id)
        model.sessions.updateDraft(id, "Implemente #102")
        return (model, id)
    }

    @Test("o conector ligado lê o card e o agente entrega a especificação")
    func refinesWithTheConnectedService() async throws {
        let (model, id) = try await model()
        let offer = try #require(model.sessions.refinementOffer(id))
        #expect(offer.block == nil)
        #expect(model.sessions.startRefinement(id, card: offer.cards[0]))
        try await TestModel.waitUntil("especificação") { model.sessions.projection(id)?.refinement?.phase == .reviewing }
        await model.sessions.waitUntilIdle(id)
        #expect(model.sessions.projection(id)?.refinement?.snapshot?.text == "O refresh deve ocorrer **uma vez**.")
        #expect(model.sessions.canApproveRefinement(id))
        model.sessions.approveRefinement(id)
        try await TestModel.waitUntil("implementação") { model.sessions.projection(id)?.refinement?.phase == .finished }
    }

    @Test("desconectar o serviço bloqueia a oferta e a aprovação até a mesma conta voltar")
    func disconnectingBlocks() async throws {
        let (model, id) = try await model()
        await model.connectors.run(.disconnect, on: AppModel.gitHubID)
        #expect(model.sessions.refinementOffer(id)?.block == .cardDisconnected("GitHub"))
        await model.connectors.run(.connect, on: AppModel.gitHubID)
        #expect(model.sessions.startRefinement(id, card: try #require(model.sessions.refinementOffer(id)).cards[0]))
        try await TestModel.waitUntil("especificação") { model.sessions.projection(id)?.refinement?.phase == .reviewing }
        await model.sessions.waitUntilIdle(id)
        await model.connectors.run(.disconnect, on: AppModel.gitHubID)
        #expect(!model.sessions.canApproveRefinement(id))
        await model.connectors.run(.connect, on: AppModel.gitHubID)
        #expect(model.sessions.canApproveRefinement(id))
    }

    @Test("sair do planejamento pede confirmação, e só ela cancela")
    func leavingAsksFirst() async throws {
        let (model, id) = try await model()
        #expect(model.sessions.startRefinement(id, card: try #require(model.sessions.refinementOffer(id)).cards[0]))
        try await TestModel.waitUntil("especificação") { model.sessions.projection(id)?.refinement?.phase == .reviewing }
        await model.sessions.waitUntilIdle(id)
        model.sessions.updateDraft(id, "/plan off")
        model.send()
        #expect(model.refinementToCancel == id)
        #expect(model.sessions.info(id)?.isPlanning == true)
        model.cancelConfirmedRefinement()
        #expect(model.refinementToCancel == nil)
        #expect(model.sessions.info(id)?.isPlanning == false)
        #expect(model.sessions.projection(id)?.refinement?.phase == .cancelled)
    }

    @Test("continuar refinando leva ao compositor, e a aba só existe em sessões com refinamento")
    func panelTabAndFocus() async throws {
        let (model, id) = try await model()
        #expect(!model.panelTools(for: id).contains(.refinement))
        #expect(model.sessions.startRefinement(id, card: try #require(model.sessions.refinementOffer(id)).cards[0]))
        #expect(model.panelTools(for: id).contains(.refinement))
        let token = model.focusComposerToken
        model.continueRefining(id)
        #expect(model.focusComposerToken == token + 1)
        model.showRefinement(id)
        #expect(model.panels.state(for: id).selected == .refinement)
        #expect(!model.panelTools(for: id).contains(.refinement))
        await model.sessions.waitUntilIdle(id)
    }

    @Test("toda fase tem um texto para a tela e para o leitor de tela")
    func phasesAreDescribed() {
        for phase in RequirementRefinement.Phase.allCases { #expect(!RefinementText.title(phase, replyIsQuestion: false).isEmpty) }
        #expect(RefinementText.title(.awaitingReply, replyIsQuestion: true) == "Aguardando sua resposta")
    }
}
