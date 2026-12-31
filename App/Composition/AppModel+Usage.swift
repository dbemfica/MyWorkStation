import Domain
import Application

/// Uma opção do filtro da tela Uso.
struct UsageFilterOption: Hashable, Identifiable {
    var id: UsageReport.Filter { filter }
    var filter: UsageReport.Filter
    var label: UIText
}

/// Cota e consumo por conta na tela Uso.
extension AppModel {
    /// Agentes da tela Uso: basta uma conta conectada. Consultar um desconectado abriria a CLI que o usuário desligou.
    var usageAgents: [ConnectorDescriptor] {
        agentDescriptors.filter { descriptor in accounts.accounts(of: descriptor.id).contains { isUsageConnected($0.ref) } }
    }

    private func isUsageConnected(_ ref: AgentAccountRef) -> Bool {
        ref.isMain ? connectors.states[ref.providerID]?.isEstablished == true : accounts.state(ref).isEstablished
    }

    /// Contas com linha própria no agente.
    func usageAccounts(of provider: ConnectorID) -> [AgentAccount] { accounts.accounts(of: provider) }

    /// Contas que podem ser consultadas agora. Um login trocado espera a confirmação.
    var usageRefs: [AgentAccountRef] {
        usageAgents.flatMap { usageAccounts(of: $0.id) }.map(\.ref).filter { isUsageConnected($0) && accounts.block($0) == nil }
    }

    func refreshUsage() async { await sessions.refreshUsage(accounts: usageRefs) }

    // MARK: Nomes

    private func hasAccountHistory(_ provider: ConnectorID) -> Bool { accounts.book.accountsWithHistory(of: provider).count > 1 }

    /// Nome da conta, inclusive removida; `nil` para o agente que sempre teve uma só.
    func usageAccountName(_ ref: AgentAccountRef) -> UIText? {
        guard hasAccountHistory(ref.providerID) else { return nil }
        let name = UIText(accounts.nameText(of: ref))
        return accounts.isRemoved(ref) ? UIText { text in .appAccountNameRemoved(name: text(name)) } : name
    }

    /// Agente e conta de um consumo; conta `nil` é o que foi gravado antes de haver contas.
    func usageLabel(_ provider: ConnectorID, account: AccountID?) -> UIText {
        guard hasAccountHistory(provider) else { return .verbatim(agentShortName(provider)) }
        let name = account.flatMap { usageAccountName(AgentAccountRef(provider, $0)) } ?? UIText(.appNoIdentifiedAccount)
        return .joined([.verbatim(agentShortName(provider)), name])
    }

    /// Opções do filtro; vazio quando todo agente tem uma conta só.
    func usageFilters(_ report: UsageReport) -> [UsageFilterOption] {
        guard agentDescriptors.contains(where: { hasAccountHistory($0.id) }) else { return [] }
        let refs = agentDescriptors.flatMap { accounts.book.accountsWithHistory(of: $0.id) }.map(\.ref)
            .filter { report.hasUsage(of: $0) || (!accounts.isRemoved($0) && isUsageConnected($0)) }
        return [UsageFilterOption(filter: .all, label: UIText(.appAllAccounts))]
            + refs.map { UsageFilterOption(filter: .account($0), label: usageLabel($0.providerID, account: $0.accountID)) }
            + (report.hasUnidentified ? [UsageFilterOption(filter: .unidentified, label: UIText(.appNoIdentifiedAccount))] : [])
    }

    // MARK: Linhas da conta

    /// Por que a conta não é consultada.
    func usageConnectionNote(_ ref: AgentAccountRef) -> UIText? {
        if case .identityChanged = accounts.block(ref) { return UIText(.appThisAccountsSignInChangedConfirm) }
        return isUsageConnected(ref) ? nil : UIText(.appAccountNotConnectedReconnectItIn)
    }

    func accountTokensNote(_ ref: AgentAccountRef) -> UIText? {
        guard let totals = sessions.usage(of: ref).tokens else { return nil }
        let source = sessions.runtimeCapabilities(ref).accountTokensAreLocal ? UIText(.appInTheClisLocalHistory) : UIText(.appInTheAccount)
        let parts = totals.map { total in
            UIText.formatted { UIText(total.label).resolved(in: $0).lowercased(with: $0) + " " + TokenFormat.short(total.tokens, locale: $0) }
        }
        return UIText { text in .appAccountTokens(source: text(source), totals: text(.joined(parts))) }
    }

    /// Consumo das conversas deste app, separado do total que a conta informa.
    func localUsageNote(_ ref: AgentAccountRef, report: UsageReport) -> UIText {
        guard sessions.runtimeCapabilities(ref).tokenUsage else { return UIText(.appTokensUsedInThisAppArent) }
        guard hasAccountHistory(ref.providerID) else { return Self.inThisApp(report.usage(of: ref.providerID).totalTokens) }
        guard report.hasUsage(of: ref) else { return UIText(.appInThisAppNoActivity) }
        return Self.inThisApp(report.usage(of: ref.providerID, account: ref.accountID).totalTokens)
    }

    private static func inThisApp(_ tokens: Int) -> UIText { UIText { text in .appInThisApp(tokens: text(.tokens(tokens))) } }

    /// Consumo antigo do agente, de antes de haver contas.
    func unidentifiedUsageNote(_ provider: ConnectorID, report: UsageReport) -> UIText? {
        let tokens = report.usage(of: provider, account: nil).totalTokens
        guard hasAccountHistory(provider), tokens > 0 else { return nil }
        return UIText { text in .appUnidentifiedTokens(tokens: text(.tokens(tokens))) }
    }
}
