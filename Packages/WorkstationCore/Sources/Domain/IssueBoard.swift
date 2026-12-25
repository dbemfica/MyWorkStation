import Foundation

/// Quadro de issues de um repositório. "Ativo" é calculado: nada além de aberta/fechada é gravado no serviço.
public struct IssueBoard: Hashable, Sendable {
    public enum Column: String, CaseIterable, Hashable, Sendable { case todo, active, done }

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
    public func matching(_ search: String) -> IssueBoard {
        let query = Self.fold(search.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !query.isEmpty else { return self }
        var result = self
        result.columns = columns.mapValues { list in
            list.filter { issue in
                let labels = issue.labels.map { "#\($0.name)" }
                return Self.fold((["#\(issue.number)", issue.title] + labels + issue.assignees).joined(separator: " ")).contains(query)
            }
        }
        return result
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "pt_BR"))
    }
}
