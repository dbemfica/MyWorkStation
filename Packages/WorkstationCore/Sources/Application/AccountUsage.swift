import Foundation
import Domain

/// Última leitura de cota e tokens de uma conta. Fica só em memória.
public struct AccountUsage: Hashable, Sendable {
    public var windows: [UsageLimitWindow]?
    /// Quando a cota foi lida.
    public var windowsReadAt: Date?
    public var tokens: [AccountTokenTotal]?
    public var isLoading = false
    /// A última tentativa falhou: o que estiver guardado pode estar desatualizado.
    public var quotaFailed = false
    public var tokensFailed = false

    public init() {}
}

extension SessionsController {
    /// Cota do perfil padrão de cada agente.
    public var usageLimits: [ConnectorID: (windows: [UsageLimitWindow], updatedAt: Date)] {
        accountUsage.reduce(into: [:]) { result, entry in
            guard entry.key.isMain, let windows = entry.value.windows, let date = entry.value.windowsReadAt else { return }
            result[entry.key.providerID] = (windows, date)
        }
    }

    public var accountTokens: [ConnectorID: [AccountTokenTotal]] {
        accountUsage.reduce(into: [:]) { if $1.key.isMain { $0[$1.key.providerID] = $1.value.tokens } }
    }

    public func usage(of ref: AgentAccountRef) -> AccountUsage { accountUsage[ref] ?? AccountUsage() }

    /// Lê a cota e os tokens da conta dos provedores que informam sem chamar o modelo.
    public func refreshUsageLimits(providers: [ConnectorID]) async {
        await refreshUsage(accounts: providers.map { AgentAccountRef($0, .main) })
    }

    /// Consulta todas ao mesmo tempo: uma CLI lenta não segura as outras.
    public func refreshUsage(accounts refs: [AgentAccountRef]) async {
        await withTaskGroup(of: (AgentAccountRef, Int, [UsageLimitWindow]?, [AccountTokenTotal]?).self) { group in
            for ref in refs {
                guard let runtime = runtime(for: ref) else { continue }
                let capabilities = runtime.runtimeCapabilities
                let reading = nextUsageReading(ref)
                accountUsage[ref, default: AccountUsage()].isLoading = true
                group.addTask {
                    async let windows = capabilities.usageLimits ? runtime.usageLimits() : nil
                    async let tokens = capabilities.accountTokens ? runtime.accountTokens() : nil
                    return await (ref, reading, windows, tokens)
                }
            }
            for await (ref, reading, windows, tokens) in group {
                // Chegou depois de uma leitura mais nova ou da troca de login.
                guard usageReadings[ref] == reading else { continue }
                let capabilities = runtimeCapabilities(ref)
                var usage = usage(of: ref)
                usage.isLoading = false
                // Um evento do turno já atualizou a cota, mas os tokens ainda são válidos.
                if accountUsage[ref]?.isLoading == true {
                    usage.quotaFailed = capabilities.usageLimits && windows == nil
                    if let windows { usage.windows = windows; usage.windowsReadAt = Date() }
                }
                usage.tokensFailed = capabilities.accountTokens && tokens == nil
                // Falha na leitura mantém o último valor lido, com o horário dele.
                if let tokens { usage.tokens = tokens }
                accountUsage[ref] = usage
            }
        }
    }

    /// Cota que o agente avisou durante um turno.
    func noteUsageLimits(_ windows: [UsageLimitWindow], for ref: AgentAccountRef) {
        if case .identityChanged = accounts?.block(ref) { return }
        var usage = usage(of: ref)
        // Mais nova que qualquer leitura em andamento.
        usage.isLoading = false
        usage.windows = windows
        usage.windowsReadAt = Date()
        usage.quotaFailed = false
        accountUsage[ref] = usage
    }

    /// O login da conta mudou: a cota lida é de outra pessoa.
    public func forgetUsage(_ ref: AgentAccountRef) {
        _ = nextUsageReading(ref)
        accountUsage[ref] = nil
    }

    private func nextUsageReading(_ ref: AgentAccountRef) -> Int {
        usageReadings[ref, default: 0] += 1
        return usageReadings[ref]!
    }

    /// Por que não há cota para mostrar, ou por que ela pode estar desatualizada; `nil` quando está em dia ou antes da primeira leitura.
    public func quotaNotice(_ ref: AgentAccountRef) -> AppText? {
        let usage = usage(of: ref)
        if let windows = usage.windows {
            if usage.quotaFailed { return AppText("core.couldntUpdateTheQuotaTheValue", "Não foi possível atualizar a cota: o valor pode estar desatualizado.") }
            return windows.isEmpty ? AppText("core.theAgentDidntReportLimitsFor", "O agente não informou limites para esta conta.") : nil
        }
        guard runtimeCapabilities(ref).usageLimits else { return AppText("core.thisAgentDoesntReportItsQuota", "Este agente não informa a cota.") }
        return usage.quotaFailed ? AppText("core.couldntReadTheQuotaRightNow", "Não foi possível ler a cota agora.") : nil
    }

    public func tokensNotice(_ ref: AgentAccountRef) -> AppText? {
        let usage = usage(of: ref)
        if usage.tokens != nil {
            return usage.tokensFailed ? AppText("core.couldntUpdateTheTokenTotalThe", "Não foi possível atualizar o total de tokens: o valor pode estar desatualizado.") : nil
        }
        guard runtimeCapabilities(ref).accountTokens else { return AppText("core.thisAgentDoesntReportTheAccounts", "Este agente não informa o total de tokens da conta.") }
        guard usage.tokensFailed else { return nil }
        return runtimeCapabilities(ref).accountTokensAreLocal ? AppText("core.couldntReadTheClisLocalHistory", "Não foi possível ler o histórico local da CLI agora.")
            : AppText("core.couldntReadTheAccountsTokensRight", "Não foi possível ler os tokens da conta agora.")
    }

    public func quotaNotice(_ provider: ConnectorID) -> AppText? { quotaNotice(AgentAccountRef(provider, .main)) }
    public func tokensNotice(_ provider: ConnectorID) -> AppText? { tokensNotice(AgentAccountRef(provider, .main)) }
}
