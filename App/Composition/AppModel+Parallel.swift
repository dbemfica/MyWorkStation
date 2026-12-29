import Domain
import Application

struct ParallelConfirmation: Identifiable, Equatable {
    let id: SessionID
    let providers: [ConnectorID]
    let keepFirst: Bool
    let selections: [AgentSelection]
    let message: String
}

extension AppModel {
    func parallelLabel(_ provider: ConnectorID, in id: SessionID) -> String {
        agentLabel(AgentAccountRef(provider, sessions.preferredAccount(for: provider, in: id)))
    }

    func requestParallel(_ id: SessionID, providers: [ConnectorID]? = nil, keepFirst: Bool = false) {
        let targets = providers ?? agentDescriptors.map(\.id).filter { provider in
            sessions.parallelAccount(provider, in: id) != nil ||
                accounts.accounts(of: provider).contains { sessions.isRuntimeAvailable($0.ref) }
        }
        guard let request = parallelRequest(id, providers: targets, keepFirst: keepFirst) else { return }
        if request.selections.count < targets.count {
            pendingParallel = request
        } else {
            runParallel(request)
        }
    }

    func confirmParallel(_ request: ParallelConfirmation) {
        pendingParallel = nil
        guard parallelRequest(request.id, providers: request.providers, keepFirst: request.keepFirst) == request else {
            showToast("Os destinos mudaram. Confira as contas e tente novamente.", tone: .warning)
            return
        }
        runParallel(request)
    }

    private func parallelRequest(_ id: SessionID, providers: [ConnectorID], keepFirst: Bool) -> ParallelConfirmation? {
        guard let session = sessions.info(id) else { return nil }
        var available: [String] = []
        var missing: [String] = []
        var selections: [AgentSelection] = []
        for (index, provider) in providers.enumerated() {
            let ref = AgentAccountRef(provider, sessions.preferredAccount(for: provider, in: id))
            let models = sessions.catalog.filter { $0.isAvailable && $0.providerID == provider && ($0.accountID ?? .main) == ref.accountID }
            guard sessions.isRuntimeAvailable(ref), accounts.block(ref) == nil,
                  let model = models.first(where: \.isDefault) ?? models.first else {
                missing.append(agentLabel(ref))
                continue
            }
            available.append(agentLabel(ref))
            selections.append(keepFirst && index == 0 ? session.selection :
                AgentSelection(providerID: provider, accountID: ref.accountID, modelID: model.id, effort: model.defaultEffort))
        }
        guard !selections.isEmpty else {
            showToast("Nenhuma conta disponível para o envio.", tone: .warning)
            return nil
        }
        let message = "Enviar para \(available.joined(separator: ", ")).\nFicam de fora: \(missing.joined(separator: ", "))."
        return ParallelConfirmation(id: id, providers: providers, keepFirst: keepFirst, selections: selections, message: message)
    }

    private func runParallel(_ request: ParallelConfirmation) {
        let ids = sessions.startParallel(request.id, selections: request.selections)
        showToast(ids.count == 1 ? "Uma execução iniciada." : "\(ids.count) execuções iniciadas em sessões ligadas.")
    }
}
