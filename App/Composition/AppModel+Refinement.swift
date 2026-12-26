import Application
import Domain

/// Refinamento de requisitos: liga o controlador aos serviços conectados e à navegação da tela.
extension AppModel {
    func connectRefinement() {
        sessions.refinementCards = { [weak self] id in
            guard let self, self.isEstablished(id) else { return nil }
            return self.composition.port(id, (any RefinementCardPort).self)
        }
        sessions.refinementAccount = { [weak self] id in
            guard let self, self.isEstablished(id) else { return nil }
            return self.account(id) ?? ""
        }
    }

    private func isEstablished(_ id: ConnectorID) -> Bool {
        connectors.isEnabled(id) && connectors.states[id]?.isEstablished == true
    }

    func cancelConfirmedRefinement() {
        guard let id = refinementToCancel else { return }
        refinementToCancel = nil
        sessions.cancelRefinement(id)
    }

    /// Leva ao compositor; a sessão continua em planejamento.
    func continueRefining(_ id: SessionID) {
        sessions.clearRefinementCheck(id)
        focusComposerToken += 1
    }

    func showRefinement(_ id: SessionID) { panels.open(.refinement, in: id) }

    /// Copia o texto da especificação como o agente o escreveu.
    func copySpecification(_ revision: RequirementRefinement.Revision, in id: SessionID) {
        guard let message = sessions.session(id)?.messages.last(where: { $0.id == revision.messageID }) else { return }
        copyMessage(message, in: id)
    }

    /// Ferramentas do botão + do painel. A do refinamento só aparece na sessão que tem um.
    func panelTools(for id: SessionID) -> [SidePanelTab] {
        let state = panels.state(for: id)
        guard sessions.info(id)?.refinement != nil, !state.tabs.contains(.refinement) else { return state.addableTools }
        return [.refinement] + state.addableTools
    }
}
