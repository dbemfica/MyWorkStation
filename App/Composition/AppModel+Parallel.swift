import Domain
import Application

struct ParallelConfirmation: Identifiable, Equatable {
    let id: SessionID
    let providers: [ConnectorID]
    let selections: [AgentSelection]
    let message: UIText
}

extension AppModel {
    func parallelLabel(_ provider: ConnectorID, in id: SessionID) -> UIText {
        agentLabel(AgentAccountRef(provider, sessions.preferredAccount(for: provider, in: id)))
    }

    /// "Em todos os agentes conectados" pode ser usado nesta conversa.
    func canRunInAllAgents(_ id: SessionID) -> Bool { parallelTargets(id).count > 1 }

    /// Agentes conectados e os que a conversa já usa, mesmo com a conta indisponível.
    private func parallelTargets(_ id: SessionID) -> [ConnectorID] {
        agentDescriptors.map(\.id).filter { provider in
            sessions.parallelAccount(provider, in: id) != nil ||
                accounts.accounts(of: provider).contains { sessions.isRuntimeAvailable($0.ref) }
        }
    }

    func requestParallel(_ id: SessionID, providers: [ConnectorID]? = nil) {
        let targets = providers ?? parallelTargets(id)
        guard targets.count > 1, let request = parallelRequest(id, providers: targets) else { return }
        if request.selections.count < targets.count {
            pendingParallel = request
        } else {
            runParallel(request)
        }
    }

    func confirmParallel(_ request: ParallelConfirmation) {
        pendingParallel = nil
        guard parallelRequest(request.id, providers: request.providers) == request else {
            showToast(UIText(.appTheDestinationsChangedCheckTheAccounts), tone: .warning)
            return
        }
        runParallel(request)
    }

    private func parallelRequest(_ id: SessionID, providers: [ConnectorID]) -> ParallelConfirmation? {
        guard let session = sessions.info(id) else { return nil }
        var available: [UIText] = []
        var missing: [UIText] = []
        var selections: [AgentSelection] = []
        for provider in providers {
            let ref = AgentAccountRef(provider, sessions.preferredAccount(for: provider, in: id))
            let models = sessions.catalog.filter { $0.isAvailable && $0.providerID == provider && ($0.accountID ?? .main) == ref.accountID }
            guard sessions.isRuntimeAvailable(ref), accounts.block(ref) == nil,
                  let model = models.first(where: \.isDefault) ?? models.first else {
                missing.append(agentLabel(ref))
                continue
            }
            available.append(agentLabel(ref))
            // A conversa segue com o agente e o modelo que o usuário escolheu.
            selections.append(ref == session.selection.account ? session.selection :
                AgentSelection(providerID: provider, accountID: ref.accountID, modelID: model.id, effort: model.defaultEffort))
        }
        guard !selections.isEmpty else {
            showToast(UIText(.appNoAccountIsAvailableForSending), tone: .warning)
            return nil
        }
        var message = UIText { [available, missing] text in
            .appParallelSend(available: text(.joined(available, separator: ", ")), missing: text(.joined(missing, separator: ", ")))
        }
        if !selections.contains(where: { $0.account == session.selection.account }) {
            message = .joined([message, UIText(.appParallelLinked)], separator: "\n")
        }
        return ParallelConfirmation(id: id, providers: providers, selections: selections, message: message)
    }

    private func runParallel(_ request: ParallelConfirmation) {
        let ids = sessions.startParallel(request.id, selections: request.selections)
        showToast(ids.count == 1 ? UIText(.appOneRunStarted) : UIText(.appIdsCountRunsStartedInLinkedSessions(idsCount: ids.count)))
    }
}
