import Foundation
import Domain

/// Tipo de item num projeto: cada projeto pode seguir um processo próprio.
public struct WorkItemType: Hashable, Sendable {
    public var scope: String
    public var kind: String
    public init(scope: String, kind: String) {
        self.scope = scope
        self.kind = kind
    }
}

public enum AssignedWorkPeriod: String, CaseIterable, Sendable {
    case open, currentWeek, previousWeek, older
}

/// Quadro de itens de trabalho em colunas por estado: ordem das colunas, busca e rótulos.
public struct WorkBoard: Hashable, Sendable {
    /// Teto de itens lidos por quadro.
    public static let maximumItems = 1000

    public private(set) var items: [WorkItem]
    /// Estados de cada tipo de item, na ordem do processo do provedor.
    public private(set) var states: [WorkItemType: [String]]
    /// Fase de cada estado, quando o provedor informa.
    public private(set) var phases: [WorkItemType: [String: WorkItemPhase]]
    public private(set) var columns: [String]
    /// Projetos ou repositórios com itens no quadro.
    public private(set) var scopes: [String]

    private static let finishedStates: Set<String> = ["closed", "Closed", "Done", "Removed", "Completed"]

    /// Um só processo para todos os itens.
    public init(items: [WorkItem] = [], statesByKind: [String: [String]] = [:]) {
        let scope = items.first?.scope ?? ""
        self.init(items: items, states: Dictionary(uniqueKeysWithValues: statesByKind.map { (WorkItemType(scope: scope, kind: $0.key), $0.value) }))
    }

    public init(items: [WorkItem], states: [WorkItemType: [String]], phases: [WorkItemType: [String: WorkItemPhase]] = [:]) {
        self.items = items
        self.phases = phases
        self.states = states
        let scopes = Set(items.map(\.scope)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        self.scopes = scopes
        var order: [String] = []
        for type in states.keys.sorted(by: { ($0.scope, $0.kind) < ($1.scope, $1.kind) }) {
            for state in states[type] ?? [] where !order.contains(state) { order.append(state) }
        }
        for state in items.map(\.state) where !order.contains(state) { order.append(state) }
        // Colunas de estados concluídos só aparecem quando há itens nelas. Com vários projetos, a regra
        // vale para todas: cada processo traz os próprios estados e as colunas vazias se acumulariam.
        let used = Set(items.map(\.state))
        columns = order.filter { used.contains($0) || (scopes.count < 2 && !Self.finishedStates.contains($0)) }
    }

    /// Estados para onde o item pode ir, no processo do projeto dele.
    public func states(for item: WorkItem) -> [String] {
        states[WorkItemType(scope: item.scope, kind: item.kind)] ?? columns
    }

    /// Quadro de um projeto; `nil` mantém todos.
    public func only(_ scope: String?) -> WorkBoard {
        guard let scope else { return self }
        return WorkBoard(items: items.filter { $0.scope == scope }, states: states.filter { $0.key.scope == scope },
                         phases: phases.filter { $0.key.scope == scope })
    }

    /// Tipos presentes, na ordem em que aparecem.
    public var kinds: [String] {
        var seen = Set<String>()
        return items.map(\.kind).filter { seen.insert($0).inserted }
    }

    /// Itens do tipo escolhido (`nil` mantém todos) cujo título ou `#id` contém a busca.
    public func items(kind: String?, titleOrNumber search: String) -> [WorkItem] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return items.filter { item in
            (kind == nil || item.kind == kind)
                && (query.isEmpty || item.title.localizedStandardContains(query) || "#\(item.number)".contains(query))
        }
    }

    public func assignedSections(scope: String?, kind: String?, search: String, now: Date,
                                 timeZone: TimeZone) -> [(period: AssignedWorkPeriod, items: [WorkItem])] {
        let current = DashboardWeek.containing(now, timeZone: timeZone)
        let previous = current.previous(timeZone: timeZone)
        var groups: [AssignedWorkPeriod: [WorkItem]] = [:]
        for item in items(kind: kind, titleOrNumber: search) where scope == nil || item.scope == scope {
            let period: AssignedWorkPeriod
            switch phase(of: item) {
            case .removed: continue
            case .completed:
                if let date = item.completedAt, current.contains(date) { period = .currentWeek }
                else if let date = item.completedAt, previous.contains(date) { period = .previousWeek }
                else { period = .older }
            default: period = .open
            }
            groups[period, default: []].append(item)
        }
        return AssignedWorkPeriod.allCases.compactMap { period in groups[period].map { (period, $0) } }
    }

    public func phase(of item: WorkItem) -> WorkItemPhase? {
        phases[WorkItemType(scope: item.scope, kind: item.kind)]?[item.state] ?? (item.isOpen ? nil : .completed)
    }

    public func items(matching search: String) -> [WorkItem] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return items }
        return items.filter { "#\($0.number) \($0.title) \($0.assignee ?? "") \($0.labels.joined(separator: " "))".lowercased().contains(query) }
    }

    public static func stateLabel(_ state: String) -> AppText {
        switch state {
        case "open": AppText("core.open", "Aberta")
        case "closed": AppText("core.closed", "Fechada")
        default: .verbatim(state)
        }
    }
}
