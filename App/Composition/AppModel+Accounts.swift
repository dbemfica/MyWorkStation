import AppKit
import Domain
import Application
import Adapters

/// Contas dos agentes: cadastro em Configurações, escolha no seletor e avisos no compositor.
extension AppModel {
    /// Liga o cadastro às conversas, às preferências e ao catálogo.
    func connectAccounts(uiTesting: Bool) {
        accounts.configuration = { [weak self] id in self?.preferences.connectorSettings[id.rawValue] ?? [:] }
        accounts.onBookChange = { [weak self] book in
            self?.preferences.agentAccounts = book
            self?.scheduleSave()
        }
        accounts.onRuntime = { [weak self] runtime, ref in self?.sessions.observe(runtime, account: ref) }
        accounts.onStateChange = { [weak self] _, _ in
            guard let self else { return }
            Task { await self.reloadCatalog() }
        }
        accounts.onIdentityChange = { [weak self] ref in self?.sessions.forgetUsage(ref) }
        guard !uiTesting else { return }
        // O login pode ter mudado no Terminal enquanto o app estava em segundo plano.
        accountWatch = Task { [weak self] in
            let activations = NotificationCenter.default.notifications(named: NSApplication.didBecomeActiveNotification).map { _ in }
            await self?.accounts.recheck(on: activations) { try? await Task.sleep(for: .seconds(10)) }
        }
    }

    // MARK: Nomes

    /// "Claude Code" ou, com mais de uma conta, "Claude Code · Empresa".
    func agentLabel(_ ref: AgentAccountRef) -> UIText {
        .joined([.verbatim(agentShortName(ref.providerID)), sessions.accountLabel(ref).map { UIText($0) }])
    }

    /// Agente de uma mensagem da fila presa a outro agente ou conta; `nil` quando ela vai para o selecionado.
    func queuedAgentLabel(_ queued: QueuedMessage, in session: AgentSession) -> UIText? {
        guard let account = queued.selection?.account, account != session.selection.account else { return nil }
        return agentLabel(account)
    }

    /// Autor de uma resposta: agente, conta e modelo com que ela foi feita.
    func authorLabel(_ selection: AgentSelection) -> UIText {
        let name = modelName(selection)
        return .joined([agentLabel(selection.account), name.isEmpty ? nil : KnownName.model(name)])
    }

    /// Cabeçalho do turno, ao lado do ícone do agente: "Opus 5.6 · Baixo" ou, com mais de uma conta, "Opus 5.6 · Baixo · Empresa".
    func turnLabel(_ selection: AgentSelection) -> UIText? {
        let name = modelName(selection)
        let parts = [name.isEmpty ? nil : KnownName.model(name), selection.effort.map(EffortLabel.text), sessions.accountLabel(selection.account).map { UIText($0) }]
            .compactMap { $0 }
        return parts.isEmpty ? nil : .joined(parts)
    }

    /// Nome do modelo no catálogo, com a versão; fora dele, o ID.
    private func modelName(_ selection: AgentSelection) -> String {
        sessions.catalog.first { $0.id == selection.modelID && $0.providerID == selection.providerID }?.displayName
            ?? sessions.catalog.first { $0.id == selection.modelID }?.displayName ?? selection.modelID
    }

    /// Linhas de um agente no seletor, uma por conta. Se algum agente tem mais de uma, todos mostram o nome da conta no subtítulo.
    func pickerAgents(of descriptor: ConnectorDescriptor) -> [PickerAgent] {
        let named = agentDescriptors.contains { accounts.hasSeveral($0.id) }
        return accounts.accounts(of: descriptor.id).map { account in
            let offline = sessions.isRuntimeAvailable(account.ref) ? nil : named ? UIText(.appNotConnected) : UIText(.appNotConnected1)
            let detail = descriptor.isSimulated ? UIText(.appSimulated) : .joined([named ? UIText(accounts.nameText(of: account.ref)) : nil, offline])
            return PickerAgent(ref: account.ref, name: agentShortName(descriptor.id), detail: named || offline != nil || descriptor.isSimulated ? detail : nil)
        }
    }

    // MARK: Configurações

    /// Adiciona a conta e abre o login oficial. Devolve o motivo quando não foi possível adicionar.
    func addAccount(to provider: ConnectorID, name: String, existingFolder: String?) async -> UIText? {
        do {
            let ref = try await accounts.add(to: provider, name: name, existingFolder: existingFolder)
            // O login espera a pessoa no navegador ou no Terminal: a folha não fica aberta até lá.
            Task { await runAccount(.connect, on: ref) }
            return nil
        } catch let failure as AgentAccountBook.Failure {
            return UIText(failure.message)
        } catch {
            return UIText(.appCouldntCreateTheAccountFolder)
        }
    }

    /// Resumo da linha do agente com várias contas.
    func accountsSummary(of provider: ConnectorID) -> (text: UIText, allConnected: Bool) {
        let all = accounts.accounts(of: provider)
        let connected = all.filter { accounts.state($0.ref).isEstablished && accounts.block($0.ref) == nil }.count
        return connected == all.count ? (UIText(.appAccountsReady(count: all.count)), true) : (UIText(.appAccountsReadyOf(total: all.count, connected: "\(connected)")), false)
    }

    func runAccount(_ action: ConnectorAction, on ref: AgentAccountRef) async {
        await accounts.run(action, on: ref)
        await refreshTools()
    }

    func renameAccount(_ ref: AgentAccountRef, to name: String) {
        do { try accounts.rename(ref, to: name) } catch {
            showToast((error as? AgentAccountBook.Failure).map { UIText($0.message) } ?? UIText(.appCouldntRenameTheAccount), tone: .error)
        }
    }

    func removeAccount(_ ref: AgentAccountRef) async {
        let name = accounts.nameText(of: ref)
        await accounts.remove(ref)
        await refreshTools()
        showToast(UIText { text in .appAccountRemoved(name: text(UIText(name))) })
    }

    func relinkAccount(_ ref: AgentAccountRef) async {
        await accounts.relink(ref)
        await refreshTools()
    }

    /// Conversas presas a uma conta, para o aviso antes de remover.
    func conversations(using ref: AgentAccountRef) -> Int {
        sessions.infos.filter { $0.selection.account == ref }.count
    }

    /// Para onde vão os textos auxiliares quando há um agente fixo.
    var auxiliaryNotice: UIText? {
        guard let fixed = preferences.auxiliarySelection else { return nil }
        let ref = AgentAccountRef(fixed.providerID, accounts.defaultAccount(of: fixed.providerID))
        return UIText { [name = agentLabel(ref)] text in .appAuxiliaryNotice(agent: text(name)) }
    }

    /// Um item por agente e modelo: a conta dos textos auxiliares segue a conversa.
    var auxiliaryModels: [ModelDescriptor] {
        var seen: Set<String> = []
        return sessions.catalog.filter { model in
            sessions.runtimeCapabilities(AgentAccountRef(model.providerID, model.accountID ?? .main)).textGeneration
                && seen.insert("\(model.providerID.rawValue)/\(model.id)").inserted
        }
    }

    // MARK: Paralelo e delegação

    /// Modelo de cada agente conectado, já na conta que a sessão auxiliar vai usar, com o nome dela.
    func helperAgents(for session: AgentSession) -> [(name: UIText, selection: AgentSelection)] {
        agentDescriptors.compactMap { descriptor in
            let ref = sessions.helperSelection(AgentSelection(providerID: descriptor.id, modelID: ""), from: session.id).account
            guard sessions.isRuntimeAvailable(ref), accounts.block(ref) == nil else { return nil }
            let models = sessions.catalog.filter { $0.providerID == descriptor.id && ($0.accountID ?? .main) == ref.accountID && $0.isAvailable }
            guard let model = models.first(where: \.isDefault) ?? models.first else { return nil }
            return (.joined([.verbatim(descriptor.displayName), sessions.accountLabel(ref).map { UIText($0) }]),
                    AgentSelection(providerID: descriptor.id, accountID: ref.accountID, modelID: model.id, effort: model.defaultEffort))
        }
    }

    // MARK: Conversa

    /// Aviso no lugar do envio quando a conta da conversa não pode receber turnos.
    func accountNotice(for session: AgentSession) -> AccountNotice? {
        let ref = session.selection.account
        guard let block = accounts.block(ref) else { return nil }
        return AccountNotice(block: block, agent: agentShortName(ref.providerID), account: UIText(accounts.nameText(of: ref)))
    }

    /// Contas conectadas para onde uma conversa nova pode ir.
    func otherAccounts(for session: AgentSession) -> [AgentAccount] {
        accounts.accounts(of: session.selection.providerID).filter {
            $0.id != session.selection.account.accountID && accounts.runtime(for: $0.ref) != nil && accounts.block($0.ref) == nil
        }
    }

    func startConversation(from id: SessionID, with ref: AgentAccountRef) {
        guard sessions.newConversation(from: id, with: ref) != nil else { return }
        isModelPickerPresented = false
        focusComposerToken += 1
        showToast(UIText { [name = accounts.nameText(of: ref)] text in .appNewConversationInAccount(name: text(UIText(name))) })
    }
}

/// Texto e ação principal do bloqueio de uma conta.
struct AccountNotice: Equatable {
    enum Action: Equatable { case relink, reconnect, confirmIdentity }
    var title: UIText
    var detail: UIText
    var action: Action
    var actionLabel: UIText

    init(block: AgentAccountBlock, agent: String, account: UIText) {
        switch block {
        case .removed:
            title = UIText { [account] text in .appAccountWasRemoved(account: text(account)) }
            detail = UIText(.appTheHistoryStaysHereToSend)
            action = .relink
            actionLabel = UIText(.appLinkAgain)
        case .needsConnection:
            title = UIText { [account] text in .appAccountNeedsToConnect(account: text(account)) }
            detail = UIText(.appNothingWasSentToAnotherAccount)
            action = .reconnect
            actionLabel = UIText(.commonReconnect)
        case .identityChanged(let from, let to):
            title = UIText { [account] text in .appTheSignInForAccountChanged(account: text(account)) }
            detail = UIText(.appItWasFromAndIsNow(from: from, to: to, agent: agent))
            action = .confirmIdentity
            actionLabel = UIText(.appUseTheNewSignIn)
        }
    }
}

/// Linha da coluna de agentes no seletor: uma por conta.
struct PickerAgent: Hashable, Identifiable {
    var id: AgentAccountRef { ref }
    var ref: AgentAccountRef
    var name: String
    /// Nome da conta, só quando algum agente tem mais de uma, e o que impede o uso.
    var detail: UIText?
}

/// O que o seletor mostra: agente e conta → modelo.
struct ModelPickerCatalog {
    enum Filter: Hashable { case favorites, agent(ConnectorID) }

    var catalog: [ModelDescriptor]
    var favorites: [String]
    /// Conta de cada agente nesta conversa.
    var account: (ConnectorID) -> AccountID

    /// Na busca e nos favoritos, cada agente entra só com a conta que a conversa usaria. O mesmo modelo não se repete.
    func models(query: String, filter: Filter, selectedAccount: AccountID?, selectedProvider: ConnectorID? = nil) -> [ModelDescriptor] {
        var resolved: [ConnectorID: AccountID] = [:]
        func belongs(_ model: ModelDescriptor) -> Bool {
            let provider = model.providerID
            if let known = resolved[provider] { return (model.accountID ?? .main) == known }
            let selected: Bool
            switch filter {
            case .agent(let id): selected = id == provider
            case .favorites: selected = selectedProvider == provider
            }
            let preferred = (selected ? selectedAccount : nil) ?? account(provider)
            resolved[provider] = preferred
            return (model.accountID ?? .main) == preferred
        }
        if !query.trimmingCharacters(in: .whitespaces).isEmpty { return ModelSearch.filter(catalog.filter(belongs), query: query) }
        switch filter {
        case .favorites:
            let available = catalog.filter(belongs)
            return favorites.compactMap { id in available.first { $0.id == id } }
        case .agent(let id):
            let account = selectedAccount ?? account(id)
            return catalog.filter { $0.providerID == id && ($0.accountID ?? .main) == account }
        }
    }
}

/// Escolhas abertas no seletor: a linha marcada, a conta que vale para a lista e se ela muda a conversa de conta.
struct ModelPickerState {
    var query = ""
    var filter = ModelPickerCatalog.Filter.favorites
    /// Conta da linha escolhida; `nil` é a que a conversa usaria.
    var chosen: AgentAccountRef?
    /// Conta que a conversa usaria com o agente.
    var account: (ConnectorID) -> AccountID
    /// Escolher a conta leva a conversa para outra conta do mesmo agente.
    var movesAccount: (AgentAccountRef) -> Bool

    /// A busca procura em todos os agentes, não só no que está aberto.
    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Conta escolhida que vale para a lista: ir para Favoritos desiste da linha aberta, e cada agente volta à conta da conversa.
    private var effectiveChoice: AgentAccountRef? { filter == .favorites ? nil : chosen }

    /// Modelos da lista.
    func results(in catalog: ModelPickerCatalog) -> [ModelDescriptor] {
        catalog.models(query: query, filter: filter, selectedAccount: effectiveChoice?.accountID, selectedProvider: effectiveChoice?.providerID)
    }

    /// Conta aberta na lista, quando um agente está escolhido.
    var openAccount: AgentAccountRef? {
        guard case .agent(let id) = filter else { return nil }
        return AgentAccountRef(id, chosen?.accountID ?? account(id))
    }

    /// Linha marcada na coluna de agentes.
    var selectedRow: AgentAccountRef? { isSearching ? nil : openAccount }

    /// Outra conta do agente aberta na lista: a tela avisa que o histórico vai para ela e oferece uma conversa nova.
    var otherAccount: AgentAccountRef? { isSearching ? nil : openAccount.flatMap { movesAccount($0) ? $0 : nil } }

    /// Contas que pedem o aviso da troca: a aberta ou, na busca e nos favoritos, as dos modelos listados que mudariam a conversa de conta.
    func movingAccounts(in results: [ModelDescriptor]) -> [AgentAccountRef] {
        if let openAccount, !isSearching { return movesAccount(openAccount) ? [openAccount] : [] }
        var seen: Set<AgentAccountRef> = []
        return results.map { AgentAccountRef($0.providerID, $0.accountID ?? .main) }.filter { seen.insert($0).inserted && movesAccount($0) }
    }
}
