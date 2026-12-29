import Foundation
import Domain

/// Bloco exibido na conversa: uma mensagem ou um grupo de ações consecutivas do agente.
public enum TimelineBlock: Hashable, Sendable, Identifiable {
    case message(Message)
    case activities(id: String, [ActivityItem])

    public var id: String {
        switch self {
        case .message(let m): "m-\(m.id.uuidString)"
        case .activities(let id, _): id
        }
    }
}

public enum TimelineBlocks {
    /// Agrupa ações consecutivas entre mensagens. Com `hideActivity`, mostra só as mensagens.
    public static func make(_ timeline: [TimelineEntry], hideActivity: Bool) -> [TimelineBlock] {
        var blocks: [TimelineBlock] = []
        var pending: [ActivityItem] = []
        func flush() {
            guard let first = pending.first else { return }
            if !hideActivity { blocks.append(.activities(id: "g-\(first.id)", pending)) }
            pending = []
        }
        for entry in timeline {
            switch entry {
            case .message(let m):
                flush()
                blocks.append(.message(m))
            case .activity(let a):
                pending.append(a)
            }
        }
        flush()
        return blocks
    }

    /// Resumo do grupo, por tipo, na ordem em que os tipos aparecem.
    public static func summary(_ items: [ActivityItem]) -> String {
        var order: [ActivityItem.Kind] = []
        var counts: [ActivityItem.Kind: Int] = [:]
        for item in items {
            if counts[item.kind] == nil { order.append(item.kind) }
            counts[item.kind, default: 0] += 1
        }
        return order.map { kind in
            let n = counts[kind]!
            return "\(n) \(n == 1 ? kind.singular : kind.plural)"
        }.joined(separator: ", ")
    }
}

extension ActivityItem.Kind {
    public var singular: String {
        switch self {
        case .command: "comando"
        case .fileChange: "arquivo"
        case .search: "busca"
        case .toolCall: "ferramenta"
        case .mcpToolCall: "ferramenta MCP"
        case .webSearch: "busca na web"
        case .imageGeneration: "geração de imagem"
        case .reasoning: "raciocínio"
        case .plan: "plano"
        }
    }
    public var plural: String {
        switch self {
        case .command: "comandos"
        case .fileChange: "arquivos"
        case .search: "buscas"
        case .toolCall: "ferramentas"
        case .mcpToolCall: "ferramentas MCP"
        case .webSearch: "buscas na web"
        case .imageGeneration: "gerações de imagem"
        case .reasoning: "raciocínios"
        case .plan: "planos"
        }
    }
}

/// Uso agregado das sessões: total, por sessão, por modelo e por dia.
public struct UsageReport: Sendable {
    /// Recorte do relatório, sempre pelos registros de consumo, e não pela conta atual da conversa.
    public enum Filter: Hashable, Sendable {
        case all
        case account(AgentAccountRef)
        /// Consumo de antes de haver contas.
        case unidentified

        func includes(_ record: UsageRecord) -> Bool {
            switch self {
            case .all: true
            case .account(let ref): record.providerID == ref.providerID && record.accountID == ref.accountID
            case .unidentified: record.accountID == nil
            }
        }
    }

    /// Parte de uma conversa feita por uma conta: a que trocou de agente tem uma linha para cada.
    public struct SessionRow: Hashable, Sendable, Identifiable {
        public var id: String { "\(sessionID)/\(providerID.rawValue)/\(accountID?.rawValue ?? "-")" }
        public var sessionID: SessionID
        public var title: String
        public var providerID: ConnectorID
        /// `nil` no consumo de antes de haver contas.
        public var accountID: AccountID?
        public var usage: TokenUsage
    }
    public struct ModelRow: Hashable, Sendable, Identifiable {
        public var id: String { "\(providerID.rawValue)/\(modelID)" }
        public var providerID: ConnectorID
        public var modelID: String
        public var usage: TokenUsage
    }
    public struct DayRow: Hashable, Sendable, Identifiable {
        public var id: Date { day }
        public var day: Date
        public var usage: TokenUsage
    }

    /// O que o relatório lê de uma sessão.
    public struct Source: Hashable, Sendable {
        public var id: SessionID
        public var title: String
        public var providerID: ConnectorID
        public var records: [UsageRecord]
    }

    public let total: TokenUsage
    private let byProvider: [ConnectorID: TokenUsage]
    private let byAccount: [AccountKey: TokenUsage]

    private struct AccountKey: Hashable {
        var providerID: ConnectorID
        var accountID: AccountID?
    }

    /// Consumo das sessões deste app com um agente.
    public func usage(of provider: ConnectorID) -> TokenUsage { byProvider[provider] ?? TokenUsage() }

    /// Consumo de uma conta; `nil` é o que foi gravado sem conta identificada.
    public func usage(of provider: ConnectorID, account: AccountID?) -> TokenUsage {
        byAccount[AccountKey(providerID: provider, accountID: account)] ?? TokenUsage()
    }
    /// Há consumo da conta, mesmo que zero em algum turno. Separa "nenhum uso" de uma soma vazia.
    public func hasUsage(of ref: AgentAccountRef) -> Bool { byAccount[AccountKey(providerID: ref.providerID, accountID: ref.accountID)] != nil }
    public var hasUnidentified: Bool { byAccount.keys.contains { $0.accountID == nil } }
    public let bySession: [SessionRow]
    public let byModel: [ModelRow]
    public let byDay: [DayRow]
    /// Algum turno não informou custo: o custo total é só do que foi informado.
    public let costIsPartial: Bool

    /// Maior consumo de cada lista inteira, referência das barras mesmo quando a tela mostra só parte dela.
    public let maxDayTokens: Int
    public let maxModelTokens: Int
    public let maxSessionTokens: Int

    public var isEmpty: Bool { bySession.isEmpty }

    public init(sessions: [AgentSession], calendar: Calendar = .current, filter: Filter = .all) {
        self.init(sources: sessions.map { Source(id: $0.id, title: $0.title, providerID: $0.selection.providerID, records: $0.usageRecords) },
                  calendar: calendar, filter: filter)
    }

    public init(sources: [Source], calendar: Calendar = .current, filter: Filter = .all, single: Set<ConnectorID> = []) {
        var total = TokenUsage()
        var sessionsRows: [SessionRow] = []
        var models: [String: ModelRow] = [:]
        var modelOrder: [String] = []
        var days: [Date: TokenUsage] = [:]
        var accounts: [AccountKey: TokenUsage] = [:]
        var withCost = 0
        var withoutCost = 0
        for s in sources {
            // Um agente pode informar só o contexto, sem os tokens do turno.
            let records = s.records.filter { filter.includes($0) && ($0.usage.totalTokens > 0 || $0.usage.costUSD != nil) }
            if records.isEmpty { continue }
            var parts: [SessionRow] = []
            for r in records {
                // Agrupa só as linhas visíveis. Os registros antigos continuam sem identificação.
                let account: AccountID? = filter == .all && single.contains(r.providerID) ? .main : r.accountID
                if let i = parts.firstIndex(where: { $0.providerID == r.providerID && $0.accountID == account }) {
                    parts[i].usage = parts[i].usage + r.usage
                } else {
                    parts.append(SessionRow(sessionID: s.id, title: s.title, providerID: r.providerID, accountID: account, usage: TokenUsage() + r.usage))
                }
            }
            sessionsRows += parts
            for r in records {
                total = total + r.usage
                accounts[AccountKey(providerID: r.providerID, accountID: r.accountID), default: TokenUsage()] =
                    accounts[AccountKey(providerID: r.providerID, accountID: r.accountID), default: TokenUsage()] + r.usage
                let key = "\(r.providerID.rawValue)/\(r.modelID)"
                if models[key] == nil { modelOrder.append(key); models[key] = ModelRow(providerID: r.providerID, modelID: r.modelID, usage: TokenUsage()) }
                models[key]!.usage = models[key]!.usage + r.usage
                days[calendar.startOfDay(for: r.date), default: TokenUsage()] = days[calendar.startOfDay(for: r.date), default: TokenUsage()] + r.usage
                if r.usage.costUSD == nil { withoutCost += 1 } else { withCost += 1 }
            }
        }
        // Somas de contexto não fazem sentido no agregado.
        total.contextTokens = nil
        total.contextWindow = nil
        self.total = total
        self.bySession = sessionsRows.sorted { $0.usage.totalTokens > $1.usage.totalTokens }
        self.byModel = modelOrder.compactMap { models[$0] }.sorted { $0.usage.totalTokens > $1.usage.totalTokens }
        self.byDay = days.map { DayRow(day: $0.key, usage: $0.value) }.sorted { $0.day < $1.day }
        self.byAccount = accounts
        self.byProvider = byModel.reduce(into: [:]) { $0[$1.providerID] = ($0[$1.providerID] ?? TokenUsage()) + $1.usage }
        self.maxDayTokens = byDay.map(\.usage.totalTokens).max() ?? 0
        self.maxModelTokens = byModel.map(\.usage.totalTokens).max() ?? 0
        self.maxSessionTokens = bySession.map(\.usage.totalTokens).max() ?? 0
        self.costIsPartial = withCost > 0 && withoutCost > 0
    }
}

/// Formatação curta de tokens em português ("35,5 mil", "1,25 mi").
public enum TokenFormat {
    public static func short(_ value: Int) -> String {
        func fmt(_ x: Double, _ maxDigits: Int) -> String {
            let f = NumberFormatter()
            f.locale = Locale(identifier: "pt_BR")
            f.maximumFractionDigits = maxDigits
            f.minimumFractionDigits = 0
            return f.string(from: NSNumber(value: x)) ?? "\(x)"
        }
        if value >= 1_000_000 { return "\(fmt(Double(value) / 1_000_000, 2)) mi" }
        if value >= 1_000 { return "\(fmt(Double(value) / 1_000, 1)) mil" }
        return "\(value)"
    }

    /// "35,5 mil de 1 mi tokens (4%)", ou `nil` sem dados de contexto.
    public static func context(_ usage: TokenUsage) -> String? {
        guard let used = usage.contextTokens, let window = usage.contextWindow, let fraction = usage.contextFraction else { return nil }
        return "\(short(used)) de \(short(window)) tokens (\(Int((fraction * 100).rounded()))%)"
    }

    public static func cost(_ usd: Double) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.numberStyle = .currency
        f.currencyCode = "USD"
        f.maximumFractionDigits = usd < 1 ? 4 : 2
        return f.string(from: NSNumber(value: usd)) ?? String(format: "US$ %.4f", usd)
    }
}
