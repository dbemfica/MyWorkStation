import Foundation
import Domain

/// Conta de cada conversa: qual vale para um agente e o que a impede de enviar.
extension SessionsController {
    /// Conta com que a conversa já trabalhou neste agente: a do último envio. O que falhou ou foi cancelado não chegou a ela.
    /// `sinceClear` olha só o que um histórico levaria.
    private func lastAccount(of provider: ConnectorID, in s: AgentSession, sinceClear: Bool = false) -> AccountID? {
        let start = sinceClear ? s.messages.lastIndex { $0.marker == .newProviderSession } ?? 0 : 0
        let messages = s.messages[start...].filter { $0.role != .user || ($0.state != .failed && $0.state != .cancelled) }
        if let used = messages.last(where: { $0.selection?.providerID == provider })?.selection { return used.account.accountID }
        // Estado antigo, sem a seleção em cada mensagem.
        guard s.selection.providerID == provider, !s.pendingHandoff,
              messages.contains(where: { $0.role != .system && $0.selection == nil }) else { return nil }
        return s.selection.account.accountID
    }

    /// Conta do agente nesta conversa: a selecionada, que só o usuário muda, ou a última usada.
    private func account(of provider: ConnectorID, in s: AgentSession) -> AccountID? {
        s.selection.providerID == provider ? s.selection.account.accountID : lastAccount(of: provider, in: s)
    }

    /// Escolher esta conta leva a conversa, com o histórico, para uma conta diferente da que o agente usou por último nela.
    public func movesAccount(_ id: SessionID, to ref: AgentAccountRef) -> Bool {
        guard let last = session(id).flatMap({ lastAccount(of: ref.providerID, in: $0, sinceClear: true) }) else { return false }
        return last != ref.accountID
    }

    /// Inclui agentes já usados mesmo quando a conta vinculada está desconectada.
    public func parallelAccount(_ provider: ConnectorID, in id: SessionID) -> AgentAccountRef? {
        session(id).flatMap { account(of: provider, in: $0) }.map { AgentAccountRef(provider, $0) }
    }

    /// Conta que entra ao escolher o agente no seletor: a da conversa, se ela já o usa, ou a padrão dele.
    public func preferredAccount(for provider: ConnectorID, in id: SessionID?) -> AccountID {
        id.flatMap(session).flatMap { account(of: provider, in: $0) } ?? accounts?.defaultAccount(of: provider) ?? .main
    }

    /// Por que a conta da conversa não recebe turnos; `nil` quando recebe.
    public func accountBlock(_ id: SessionID) -> AgentAccountBlock? {
        info(id).flatMap { accounts?.block($0.selection.account) }
    }

    /// Nome da conta, só quando o agente tem mais de uma (ou a conta não existe mais).
    public func accountLabel(_ ref: AgentAccountRef) -> AppText? {
        guard let accounts, accounts.hasSeveral(ref.providerID) || !ref.isMain else { return nil }
        return accounts.nameText(of: ref)
    }

    /// ", na conta “Empresa”", ou nada com uma conta só.
    func accountSuffix(_ ref: AgentAccountRef) -> AppText {
        accountLabel(ref).map { AppText("account.suffix", ", na conta “\($0)”", $0) } ?? .verbatim("")
    }

    /// **Nova conversa com a conta B**: mesmo agente, projeto, pasta e permissão, com o rascunho e sem o histórico.
    @discardableResult
    public func newConversation(from id: SessionID, with ref: AgentAccountRef) -> SessionID? {
        guard let origin = session(id), accounts?.isRemoved(ref) != true else { return nil }
        let new = sibling(of: origin)
        var selection = origin.selection
        selection.providerID = ref.providerID
        selection.accountID = ref.accountID
        if model(for: selection) == nil, let model = defaultModel(of: ref) {
            selection = AgentSelection(providerID: ref.providerID, accountID: ref.accountID, modelID: model.id, effort: model.defaultEffort)
        }
        setSelection(new, selection)
        // Só a escolha de cards do rascunho acompanha o planejamento, sem revisões ou aprovações.
        mutate(new) { $0.referencePicks = origin.referencePicks }
        mutate(id) { s in
            s.draft = ""
            s.context = []
            s.draftAttachments = []
            s.referencePicks = []
        }
        return new
    }

    /// Seleção de uma sessão auxiliar (paralela ou delegada): a conta da conversa no mesmo agente, a padrão no outro.
    public func helperSelection(_ selection: AgentSelection, from id: SessionID) -> AgentSelection {
        guard let accounts, let origin = info(id)?.selection else { return selection }
        var result = selection
        result.accountID = origin.providerID == selection.providerID ? origin.accountID : accounts.defaultAccount(of: selection.providerID)
        return result
    }

    /// Seleção dos textos auxiliares: o agente fixo das Configurações na conta da conversa ou, em outro agente, na padrão dele.
    func auxiliarySelection(_ fixed: AgentSelection?, for s: AgentSession) -> AgentSelection {
        guard let fixed else { return s.selection }
        let selection = helperSelection(fixed, from: s.id)
        // Só outra conta oferece o modelo fixo: vale o da conversa. Se nenhuma lista o traz, ela pode estar incompleta, e ele fica.
        if selection.providerID == s.selection.providerID, defaultModel(of: selection.account) != nil, model(for: selection) == nil,
           catalog.contains(where: { $0.providerID == selection.providerID && $0.id == selection.modelID }) { return s.selection }
        return selection
    }

    func defaultModel(of ref: AgentAccountRef) -> ModelDescriptor? {
        let models = catalog.filter { $0.providerID == ref.providerID && ($0.accountID ?? .main) == ref.accountID }
        return models.first(where: \.isDefault) ?? models.first
    }

    /// Sessões cujo modelo saiu do catálogo recebem o padrão da mesma conta, sem mudar execuções em andamento.
    /// A conversa nunca muda de agente nem de conta por isso: só a que ainda não tem modelo nenhum recebe o primeiro disponível.
    public func replaceMissingModels() {
        for session in sessions where !session.status.isActive && model(for: session.selection) == nil {
            let ref = session.selection.account
            var model = defaultModel(of: ref)
            if model == nil, session.messages.isEmpty, session.selection.modelID.isEmpty {
                model = catalog.first(where: \.isDefault) ?? catalog.first
            }
            guard let model else { continue }
            setSelection(session.id, AgentSelection(providerID: model.providerID, accountID: model.accountID, modelID: model.id, effort: model.defaultEffort))
        }
    }
}
