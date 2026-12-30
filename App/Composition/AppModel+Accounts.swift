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
    func agentLabel(_ ref: AgentAccountRef) -> String {
        [agentShortName(ref.providerID), sessions.accountLabel(ref)].compactMap { $0 }.joined(separator: " · ")
    }

    /// Agente de uma mensagem da fila presa a outro agente ou conta; `nil` quando ela vai para o selecionado.
    func queuedAgentLabel(_ queued: QueuedMessage, in session: AgentSession) -> String? {
        guard let account = queued.selection?.account, account != session.selection.account else { return nil }
        return agentLabel(account)
    }

    /// Autor de uma resposta: agente, conta e modelo com que ela foi feita.
    func authorLabel(_ selection: AgentSelection) -> String {
        let name = modelName(selection)
        return name.isEmpty ? agentLabel(selection.account) : "\(agentLabel(selection.account)) · \(name)"
    }

    /// Cabeçalho do turno, ao lado do ícone do agente: "Opus 5.6 · Baixo" ou, com mais de uma conta, "Opus 5.6 · Baixo · Empresa".
    func turnLabel(_ selection: AgentSelection) -> String? {
        let name = modelName(selection)
        let parts = [name.isEmpty ? nil : name, selection.effort.map(EffortLabel.text), sessions.accountLabel(selection.account)]
        let label = parts.compactMap { $0 }.joined(separator: " · ")
        return label.isEmpty ? nil : label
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
            let offline = sessions.isRuntimeAvailable(account.ref) ? nil : named ? "Não conectada" : "Não conectado"
            let detail = descriptor.isSimulated ? "Simulado" : [named ? account.name : nil, offline].compactMap { $0 }.joined(separator: " · ")
            return PickerAgent(ref: account.ref, name: agentShortName(descriptor.id), detail: detail.isEmpty ? nil : detail)
        }
    }

    // MARK: Configurações

    /// Adiciona a conta e abre o login oficial. Devolve o motivo quando não foi possível adicionar.
    func addAccount(to provider: ConnectorID, name: String, existingFolder: String?) async -> String? {
        do {
            let ref = try await accounts.add(to: provider, name: name, existingFolder: existingFolder)
            // O login espera a pessoa no navegador ou no Terminal: a folha não fica aberta até lá.
            Task { await runAccount(.connect, on: ref) }
            return nil
        } catch let failure as AgentAccountBook.Failure {
            return failure.message
        } catch {
            return "Não foi possível criar a pasta da conta."
        }
    }

    /// Resumo da linha do agente com várias contas.
    func accountsSummary(of provider: ConnectorID) -> (text: String, allConnected: Bool) {
        let all = accounts.accounts(of: provider)
        let connected = all.filter { accounts.state($0.ref).isEstablished && accounts.block($0.ref) == nil }.count
        return connected == all.count ? ("\(all.count) contas prontas", true) : ("\(connected) de \(all.count) contas prontas", false)
    }

    func runAccount(_ action: ConnectorAction, on ref: AgentAccountRef) async {
        await accounts.run(action, on: ref)
        await refreshTools()
    }

    func renameAccount(_ ref: AgentAccountRef, to name: String) {
        do { try accounts.rename(ref, to: name) } catch {
            showToast((error as? AgentAccountBook.Failure)?.message ?? "Não foi possível renomear a conta.", tone: .error)
        }
    }

    func removeAccount(_ ref: AgentAccountRef) async {
        let name = accounts.name(of: ref)
        await accounts.remove(ref)
        await refreshTools()
        showToast("Conta “\(name)” removida do app. O login na CLI e a pasta continuam como estavam.")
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
    var auxiliaryNotice: String? {
        guard let fixed = preferences.auxiliarySelection else { return nil }
        let ref = AgentAccountRef(fixed.providerID, accounts.defaultAccount(of: fixed.providerID))
        return "Nas conversas de outro agente, a mensagem e as mudanças do código são enviadas a \(agentLabel(ref))."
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
    func helperAgents(for session: AgentSession) -> [(name: String, selection: AgentSelection)] {
        agentDescriptors.compactMap { descriptor in
            let ref = sessions.helperSelection(AgentSelection(providerID: descriptor.id, modelID: ""), from: session.id).account
            guard sessions.isRuntimeAvailable(ref), accounts.block(ref) == nil else { return nil }
            let models = sessions.catalog.filter { $0.providerID == descriptor.id && ($0.accountID ?? .main) == ref.accountID && $0.isAvailable }
            guard let model = models.first(where: \.isDefault) ?? models.first else { return nil }
            let account = sessions.accountLabel(ref).map { " · \($0)" } ?? ""
            return (descriptor.displayName + account,
                    AgentSelection(providerID: descriptor.id, accountID: ref.accountID, modelID: model.id, effort: model.defaultEffort))
        }
    }

    // MARK: Conversa

    /// Aviso no lugar do envio quando a conta da conversa não pode receber turnos.
    func accountNotice(for session: AgentSession) -> AccountNotice? {
        let ref = session.selection.account
        guard let block = accounts.block(ref) else { return nil }
        return AccountNotice(block: block, agent: agentShortName(ref.providerID), account: accounts.name(of: ref))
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
        showToast("Conversa nova na conta “\(accounts.name(of: ref))”, sem o histórico da anterior.")
    }
}

/// Texto e ação principal do bloqueio de uma conta.
struct AccountNotice: Equatable {
    enum Action: Equatable { case relink, reconnect, confirmIdentity }
    var title: String
    var detail: String
    var action: Action
    var actionLabel: String

    init(block: AgentAccountBlock, agent: String, account: String) {
        switch block {
        case .removed:
            title = "A conta “\(account)” foi removida"
            detail = "O histórico continua aqui. Para enviar, vincule a conta de novo ou abra uma conversa nova com outra conta."
            action = .relink
            actionLabel = "Vincular de novo"
        case .needsConnection:
            title = "A conta “\(account)” precisa de conexão"
            detail = "Nada foi enviado a outra conta. Reconecte ou abra uma conversa nova com outra conta."
            action = .reconnect
            actionLabel = "Reconectar"
        case .identityChanged(let from, let to):
            title = "O login de “\(account)” mudou"
            detail = "Era \(from) e agora é \(to). Confirme para o \(agent) usar o login novo nesta conta."
            action = .confirmIdentity
            actionLabel = "Usar o login novo"
        }
    }
}

/// Linha da coluna de agentes no seletor: uma por conta.
struct PickerAgent: Hashable, Identifiable {
    var id: AgentAccountRef { ref }
    var ref: AgentAccountRef
    var name: String
    /// Nome da conta, só quando algum agente tem mais de uma, e o que impede o uso.
    var detail: String?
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

/// Escolhas abertas no seletor: a linha marcada, a conta que a conversa não pode usar e a que vale para a lista.
struct ModelPickerState {
    var query = ""
    var filter = ModelPickerCatalog.Filter.favorites
    /// Conta da linha escolhida; `nil` é a que a conversa usaria.
    var chosen: AgentAccountRef?
    /// Conta que a conversa usaria com o agente.
    var account: (ConnectorID) -> AccountID
    var canSelect: (AgentAccountRef) -> Bool

    /// A busca procura em todos os agentes, não só no que está aberto.
    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Conta aberta na lista, quando um agente está escolhido.
    var openAccount: AgentAccountRef? {
        guard case .agent(let id) = filter else { return nil }
        return AgentAccountRef(id, chosen?.accountID ?? account(id))
    }

    /// Linha marcada na coluna de agentes.
    var selectedRow: AgentAccountRef? { isSearching ? nil : openAccount }

    /// Conta que a conversa não pode usar: a lista dá lugar à oferta de uma conversa nova.
    var blockedAccount: AgentAccountRef? { isSearching ? nil : (openAccount ?? chosen).flatMap { canSelect($0) ? nil : $0 } }

    /// Conta escolhida que vale para os modelos: uma que a conversa não pode usar dá lugar à da conversa.
    var modelAccount: AgentAccountRef? { chosen.flatMap { canSelect($0) ? $0 : nil } }
}
