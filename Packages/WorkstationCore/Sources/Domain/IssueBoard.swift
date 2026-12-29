import Foundation

/// Quadro de issues de um repositório. "Ativo" é calculado: nada além de aberta/fechada é gravado no serviço.
public struct IssueBoard: Hashable, Sendable {
    public enum Column: String, CaseIterable, Hashable, Sendable { case todo, active, done }

    public enum Period: CaseIterable, Hashable, Sendable { case open, currentWeek, previousWeek, older }

    private var columns: [Column: [RepositoryIssue]]

    /// - Parameters:
    ///   - inSession: issues com sessão ligada não arquivada.
    ///   - inPullRequest: issues que um PR aberto fecha.
    public init(issues: [RepositoryIssue] = [], inSession: Set<Int> = [], inPullRequest: Set<Int> = []) {
        columns = Dictionary(grouping: issues) { issue in
            if !issue.isOpen { return .done }
            return inSession.contains(issue.number) || inPullRequest.contains(issue.number) ? .active : .todo
        }
    }

    public func issues(in column: Column) -> [RepositoryIssue] { columns[column] ?? [] }
    public var isEmpty: Bool { columns.values.allSatisfy(\.isEmpty) }

    /// Busca por número, título, label ou responsável, sem diferenciar maiúsculas e acentos.
    public func matching(_ search: String, type: String? = nil) -> IssueBoard {
        let query = Self.fold(search.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !query.isEmpty || type != nil else { return self }
        var result = self
        result.columns = columns.mapValues { list in
            list.filter { issue in
                guard type == nil || issue.issueType == type else { return false }
                if query.isEmpty { return true }
                let labels = issue.labels.map { "#\($0.name)" }
                return Self.fold((["#\(issue.number)", issue.title] + labels + issue.assignees).joined(separator: " ")).contains(query)
            }
        }
        return result
    }

    public func sections(now: Date, timeZone: TimeZone) -> [(period: Period, issues: [RepositoryIssue])] {
        let week = DashboardWeek.containing(now, timeZone: timeZone)
        let previous = week.previous(timeZone: timeZone)
        var groups: [Period: [RepositoryIssue]] = [.open: issues(in: .active) + issues(in: .todo)]
        for issue in issues(in: .done) {
            let period: Period
            if let closedAt = issue.closedAt, week.contains(closedAt) { period = .currentWeek }
            else if let closedAt = issue.closedAt, previous.contains(closedAt) { period = .previousWeek }
            else { period = .older }
            groups[period, default: []].append(issue)
        }
        return Period.allCases.compactMap { period in
            guard let issues = groups[period], !issues.isEmpty else { return nil }
            return (period, issues)
        }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "pt_BR"))
    }
}
