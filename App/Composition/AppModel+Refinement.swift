import Application
import Domain

/// Refinamento de requisitos: liga o controlador aos serviços conectados.
extension AppModel {
    func connectRefinement() {
        sessions.refinementCards = { [weak self] id in
            guard let self, self.isConnected(id) else { return nil }
            return self.composition.port(id, (any RefinementCardPort).self)
        }
        sessions.refinementAccount = { [weak self] id in
            guard let self, self.isConnected(id) else { return nil }
            return self.account(id) ?? ""
        }
    }

    private func isConnected(_ id: ConnectorID) -> Bool {
        connectors.isEnabled(id) && connectors.states[id]?.isEstablished == true
    }
}
