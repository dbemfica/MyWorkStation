import Domain
import Application

/// Uma opção do filtro da tela Uso.
struct UsageFilterOption: Hashable, Identifiable {
    var id: UsageReport.Filter { filter }
    var filter: UsageReport.Filter
    var label: String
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
    func usageAccountName(_ ref: AgentAccountRef) -> String? {
        guard hasAccountHistory(ref.providerID) else { return nil }
        return accounts.name(of: ref) + (accounts.isRemoved(ref) ? " (removida)" : "")
    }

    /// Agente e conta de um consumo; conta `nil` é o que foi gravado antes de haver contas.
    func usageLabel(_ provider: ConnectorID, account: AccountID?) -> String {
        guard hasAccountHistory(provider) else { return agentShortName(provider) }
        let name = account.flatMap { usageAccountName(AgentAccountRef(provider, $0)) } ?? "Sem conta identificada"
        return "\(agentShortName(provider)) · \(name)"
    }

    /// Opções do filtro; vazio quando todo agente tem uma conta só.
    func usageFilters(_ report: UsageReport) -> [UsageFilterOption] {
        guard agentDescriptors.contains(where: { hasAccountHistory($0.id) }) else { return [] }
        let refs = agentDescriptors.flatMap { accounts.book.accountsWithHistory(of: $0.id) }.map(\.ref)
            .filter { report.hasUsage(of: $0) || (!accounts.isRemoved($0) && isUsageConnected($0)) }
        return [UsageFilterOption(filter: .all, label: "Todas as contas")]
            + refs.map { UsageFilterOption(filter: .account($0), label: usageLabel($0.providerID, account: $0.accountID)) }
            + (report.hasUnidentified ? [UsageFilterOption(filter: .unidentified, label: "Sem conta identificada")] : [])
    }

    // MARK: Linhas da conta

    /// Por que a conta não é consultada.
    func usageConnectionNote(_ ref: AgentAccountRef) -> String? {
        if case .identityChanged = accounts.block(ref) { return "O login desta conta mudou. Confirme em Configurações para ver a cota." }
        return isUsageConnected(ref) ? nil : "Conta sem conexão. Reconecte em Configurações para ver a cota."
    }

    func accountTokensNote(_ ref: AgentAccountRef) -> String? {
        guard let totals = sessions.usage(of: ref).tokens else { return nil }
        let source = sessions.runtimeCapabilities(ref).accountTokensAreLocal ? "No histórico local da CLI" : "Na conta"
        return "\(source): " + totals.map { "\($0.label.lowercased()) \(TokenFormat.short($0.tokens))" }.joined(separator: " · ") + " tokens"
    }

    /// Consumo das conversas deste app, separado do total que a conta informa.
    func localUsageNote(_ ref: AgentAccountRef, report: UsageReport) -> String {
        guard sessions.runtimeCapabilities(ref).tokenUsage else { return "Os tokens usados neste app ainda não são contados para este agente." }
        guard hasAccountHistory(ref.providerID) else { return "Neste app: \(TokenFormat.short(report.usage(of: ref.providerID).totalTokens)) tokens" }
        guard report.hasUsage(of: ref) else { return "Neste app: sem atividade" }
        return "Neste app: \(TokenFormat.short(report.usage(of: ref.providerID, account: ref.accountID).totalTokens)) tokens"
    }

    /// Consumo antigo do agente, de antes de haver contas.
    func unidentifiedUsageNote(_ provider: ConnectorID, report: UsageReport) -> String? {
        let tokens = report.usage(of: provider, account: nil).totalTokens
        guard hasAccountHistory(provider), tokens > 0 else { return nil }
        return "Sem conta identificada: \(TokenFormat.short(tokens)) tokens de antes da separação por conta"
    }
}
