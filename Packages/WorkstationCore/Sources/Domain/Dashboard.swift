import Foundation

/// Semana de segunda a domingo no fuso de quem usa o app. `end` já é a segunda seguinte.
public struct DashboardWeek: Hashable, Sendable, Codable {
    public let start: Date
    public let end: Date

    static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = timeZone
        return calendar
    }

    public static func containing(_ date: Date, timeZone: TimeZone) -> DashboardWeek {
        let calendar = calendar(timeZone)
        let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
        return DashboardWeek(start: start, end: calendar.date(byAdding: .day, value: 7, to: start) ?? start)
    }

    public func previous(timeZone: TimeZone) -> DashboardWeek {
        let calendar = Self.calendar(timeZone)
        return DashboardWeek(start: calendar.date(byAdding: .day, value: -7, to: start) ?? start, end: start)
    }

    /// Início de cada dia, de segunda a domingo.
    public func days(timeZone: TimeZone) -> [Date] {
        let calendar = Self.calendar(timeZone)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    public func contains(_ date: Date) -> Bool { date >= start && date < end }
}

/// Item de trabalho ou pull request no Dashboard, no mesmo formato para todas as origens.
public struct DashboardItem: Identifiable, Hashable, Sendable, Codable {
    public enum Kind: String, Hashable, Sendable, Codable { case issue, task, pullRequest }
    public enum Phase: String, Hashable, Sendable, Codable { case todo, active }
    public enum DueState: Hashable, Sendable { case overdue, today, later }

    public var id: String { "\(source.rawValue):\(kind.rawValue):\(project)\(reference)" }
    public var source: ConnectorID
    /// Serviço mostrado no card, como "Azure Boards".
    public var service: String
    public var kind: Kind
    /// Tipo com o nome usado pelo serviço, como "Bug".
    public var kindLabel: String
    /// Número com o prefixo do serviço: `#12` ou `!12`.
    public var reference: String
    public var project: String
    public var title: String
    /// Começo da descrição, em texto simples.
    public var summary: String?
    public var phase: Phase
    /// Situação do pull request, como "Rascunho"; `nil` quando não há nada a destacar.
    public var status: String?
    public var due: Date?
    /// Data da última mudança ou, no histórico, da conclusão ou revisão.
    public var date: Date?
    public var url: URL?
    /// Tags do item no serviço, na ordem em que vieram.
    public var tags: [String]

    public init(source: ConnectorID, service: String, kind: Kind, kindLabel: String, reference: String, project: String, title: String,
                summary: String? = nil, phase: Phase = .todo, status: String? = nil, due: Date? = nil, date: Date? = nil, url: URL? = nil,
                tags: [String] = []) {
        self.source = source
        self.service = service
        self.kind = kind
        self.kindLabel = kindLabel
        self.reference = reference
        self.project = project
        self.title = title
        self.summary = summary
        self.phase = phase
        self.status = status
        self.due = due
        self.date = date
        self.url = url
        self.tags = tags
    }

    /// Início do dia do prazo. Meia-noite em UTC é uma data sem hora: vale o dia escrito, e não o do fuso local.
    public func dueDay(timeZone: TimeZone) -> Date? {
        guard let due else { return nil }
        let local = DashboardWeek.calendar(timeZone), utc = DashboardWeek.calendar(.gmt)
        guard utc.startOfDay(for: due) == due else { return local.startOfDay(for: due) }
        return local.date(from: utc.dateComponents([.year, .month, .day], from: due))
    }

    public func dueState(now: Date, timeZone: TimeZone) -> DueState? {
        guard let day = dueDay(timeZone: timeZone) else { return nil }
        let today = DashboardWeek.calendar(timeZone).startOfDay(for: now)
        return day < today ? .overdue : day == today ? .today : .later
    }
}

public struct DashboardCommit: Identifiable, Hashable, Sendable, Codable {
    public var id: String
    public var source: ConnectorID
    public var service: String
    public var project: String
    public var title: String
    public var date: Date
    public var url: URL?
    /// Título dado pelo app a um commit sem mensagem. `title` guarda o texto fonte.
    public private(set) var appTitle: AppText?

    public init(id: String, source: ConnectorID, service: String, project: String, title: AppText, date: Date, url: URL? = nil) {
        self.init(id: id, source: source, service: service, project: project, title: title.source, date: date, url: url)
        appTitle = title.ownText
    }

    public init(id: String, source: ConnectorID, service: String, project: String, title: String, date: Date, url: URL? = nil) {
        self.id = id
        self.source = source
        self.service = service
        self.project = project
        self.title = title
        self.date = date
        self.url = url
    }
}

/// O que está em aberto para a pessoa numa origem.
public struct DashboardPlan: Hashable, Sendable, Codable {
    public var assigned: [DashboardItem]
    public var authored: [DashboardItem]
    public var reviews: [DashboardItem]
    /// Havia mais itens do que os lidos.
    public var isTruncated: Bool
    public init(assigned: [DashboardItem] = [], authored: [DashboardItem] = [], reviews: [DashboardItem] = [], isTruncated: Bool = false) {
        self.assigned = assigned
        self.authored = authored
        self.reviews = reviews
        self.isTruncated = isTruncated
    }
}

/// O que a pessoa fez numa semana já encerrada, numa origem.
public struct DashboardHistory: Hashable, Sendable, Codable {
    public var week: DashboardWeek
    public var commits: [DashboardCommit]
    public var merged: [DashboardItem]
    public var completed: [DashboardItem]
    public var reviewed: [DashboardItem]
    public var isTruncated: Bool
    public init(week: DashboardWeek, commits: [DashboardCommit] = [], merged: [DashboardItem] = [], completed: [DashboardItem] = [],
                reviewed: [DashboardItem] = [], isTruncated: Bool = false) {
        self.week = week
        self.commits = commits
        self.merged = merged
        self.completed = completed
        self.reviewed = reviewed
        self.isTruncated = isTruncated
    }
}

/// Cópia guardada de uma origem. As duas partes vencem em ritmos diferentes.
public struct DashboardSnapshot: Hashable, Sendable, Codable {
    /// Conta que fez a leitura: os dados de uma nunca aparecem em outra.
    public var account: String
    public var plan: DashboardPlan?
    public var planReadAt: Date?
    public var history: DashboardHistory?
    public var historyReadAt: Date?
    public init(account: String, plan: DashboardPlan? = nil, planReadAt: Date? = nil, history: DashboardHistory? = nil, historyReadAt: Date? = nil) {
        self.account = account
        self.plan = plan
        self.planReadAt = planReadAt
        self.history = history
        self.historyReadAt = historyReadAt
    }
}

/// Tudo o que a tela mostra, já filtrado, contado e ordenado.
public struct DashboardSummary: Hashable, Sendable {
    public struct SourceCount: Hashable, Sendable {
        public let source: ConnectorID
        public let count: Int
    }

    public struct Bar: Hashable, Sendable, Identifiable {
        public var id: Date { day }
        public let day: Date
        public let counts: [SourceCount]
        public var total: Int { counts.reduce(0) { $0 + $1.count } }
    }

    /// Início do dia do cálculo. Os prazos dos cards são comparados com ele.
    public let today: Date
    public let week: DashboardWeek
    public let previousWeek: DashboardWeek
    /// Origens com dados, na ordem do trilho, sem considerar o filtro.
    public let sources: [ConnectorID]
    public let planned: [DashboardItem]
    public let active: [DashboardItem]
    public let authored: [DashboardItem]
    public let reviews: [DashboardItem]
    public let dueToday: Int
    public let commits: [DashboardCommit]
    public let merged: [DashboardItem]
    public let completed: [DashboardItem]
    public let reviewed: [DashboardItem]
    public let delivered: [DashboardItem]
    public let bars: [Bar]
    /// Maior total diário entre todas as origens.
    public let barScale: Int
    public let hasPlan: Bool
    public let hasHistory: Bool
    public let isTruncated: Bool

    public var workload: Int { planned.count + active.count + authored.count }

    /// - Parameter issuesInSession: issues com sessão ligada, como `dono/repo#12` em minúsculas.
    public init(snapshots: [ConnectorID: DashboardSnapshot], order: [ConnectorID], filter: ConnectorID?, now: Date, timeZone: TimeZone,
                issuesInSession: Set<String> = []) {
        let week = DashboardWeek.containing(now, timeZone: timeZone)
        let previousWeek = week.previous(timeZone: timeZone)
        let sources = order.filter { snapshots[$0] != nil }
        let shown = sources.filter { filter == nil || $0 == filter }
        let plans = shown.compactMap { snapshots[$0]?.plan }
        func history(_ source: ConnectorID) -> DashboardHistory? {
            snapshots[source]?.history.flatMap { $0.week == previousWeek ? $0 : nil }
        }
        let histories = shown.compactMap(history)

        func byDue(_ items: [DashboardItem]) -> [DashboardItem] {
            items.map { ($0, $0.dueDay(timeZone: timeZone) ?? .distantFuture) }
                .sorted { ($0.1, $1.0.date ?? .distantPast) < ($1.1, $0.0.date ?? .distantPast) }.map(\.0)
        }
        func recent(_ items: [DashboardItem]) -> [DashboardItem] {
            items.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        }
        func isActive(_ item: DashboardItem) -> Bool {
            item.phase == .active || (item.kind == .issue && issuesInSession.contains("\(item.project)\(item.reference)".lowercased()))
        }

        let assigned = byDue(plans.flatMap(\.assigned))
        today = DashboardWeek.calendar(timeZone).startOfDay(for: now)
        self.week = week
        self.previousWeek = previousWeek
        self.sources = sources
        planned = assigned.filter { !isActive($0) }
        active = assigned.filter(isActive)
        authored = recent(plans.flatMap(\.authored))
        reviews = recent(plans.flatMap(\.reviews))
        dueToday = assigned.count { $0.dueState(now: now, timeZone: timeZone) == .today }
        commits = histories.flatMap(\.commits).sorted { $0.date > $1.date }
        merged = recent(histories.flatMap(\.merged))
        completed = recent(histories.flatMap(\.completed))
        reviewed = recent(histories.flatMap(\.reviewed))
        delivered = recent(histories.flatMap { $0.merged + $0.completed })
        hasPlan = !plans.isEmpty
        hasHistory = !histories.isEmpty
        isTruncated = plans.contains(where: \.isTruncated) || histories.contains(where: \.isTruncated)

        let calendar = DashboardWeek.calendar(timeZone)
        let perDay = Dictionary(uniqueKeysWithValues: sources.map { source in
            (source, Dictionary(grouping: history(source)?.commits ?? []) { calendar.startOfDay(for: $0.date) }.mapValues(\.count))
        })
        let days = previousWeek.days(timeZone: timeZone)
        bars = days.map { day in Bar(day: day, counts: shown.map { SourceCount(source: $0, count: perDay[$0]?[day] ?? 0) }) }
        barScale = max(1, days.map { day in perDay.values.reduce(0) { $0 + ($1[day] ?? 0) } }.max() ?? 1)
    }
}
