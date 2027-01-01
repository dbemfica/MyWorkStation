import Foundation
import Domain
import Application

/// Dashboard no GitHub: uma consulta GraphQL por parte, para não abrir um processo `gh` por lista.
extension GitHubConnector: DashboardSourcePort {
    private static let page = 100
    private static let commitLimit = 1000
    private static let common = "number title bodyText url updatedAt repository{nameWithOwner}"

    static let planQuery = """
    query($assigned:String!,$authored:String!,$reviews:String!){\
    assigned:search(type:ISSUE,query:$assigned,first:\(page)){issueCount nodes{... on Issue{\(common) milestone{dueOn} closedByPullRequestsReferences(first:5){nodes{state}}}}} \
    authored:search(type:ISSUE,query:$authored,first:\(page)){issueCount nodes{... on PullRequest{\(common) isDraft reviewDecision}}} \
    reviews:search(type:ISSUE,query:$reviews,first:\(page)){issueCount nodes{... on PullRequest{\(common) isDraft}}}}
    """

    static let historyQuery = """
    query($merged:String!,$completed:String!,$reviewed:String!,$login:String!){\
    merged:search(type:ISSUE,query:$merged,first:\(page)){issueCount nodes{... on PullRequest{\(common) mergedAt}}} \
    completed:search(type:ISSUE,query:$completed,first:\(page)){issueCount nodes{... on Issue{\(common) closedAt}}} \
    reviewed:search(type:ISSUE,query:$reviewed,first:\(page)){issueCount nodes{... on PullRequest{\(common) reviews(last:50,author:$login){nodes{submittedAt}}}}}}
    """

    public func dashboardPlan() async throws -> DashboardPlan {
        let answer = try await graph(Self.planQuery, [
            ("assigned", "is:issue is:open assignee:@me sort:updated-desc"),
            ("authored", "is:pr is:open author:@me sort:updated-desc"),
            ("reviews", "is:pr is:open review-requested:@me sort:updated-desc"),
        ])
        return DashboardPlan(
            assigned: answer.nodes("assigned").compactMap { node in
                // Mesma regra do quadro de issues: um PR aberto que a fecha indica trabalho em andamento.
                let isLinked = (node["closedByPullRequestsReferences"]?["nodes"]?.array ?? []).contains { $0["state"]?.string == "OPEN" }
                return item(node, .issue, phase: isLinked ? .active : .todo, due: Self.date(node["milestone"]?["dueOn"]))
            },
            authored: answer.nodes("authored").compactMap { item($0, .pullRequest, status: Self.status($0)) },
            reviews: answer.nodes("reviews").compactMap { item($0, .pullRequest, status: Self.status($0)) },
            isTruncated: answer.isPartial)
    }

    public func dashboardHistory(in week: DashboardWeek) async throws -> DashboardHistory {
        let login = try await login()
        // O intervalo da busca inclui o último instante.
        let range = "\(week.start.formatted(.iso8601))..\(week.end.addingTimeInterval(-1).formatted(.iso8601))"
        async let answer = graph(Self.historyQuery, [
            ("merged", "is:pr is:merged author:@me merged:\(range)"),
            ("completed", "is:issue is:closed reason:completed assignee:@me closed:\(range)"),
            // A busca não filtra pela data da revisão: ela é conferida em cada PR.
            ("reviewed", "is:pr reviewed-by:@me -author:@me updated:>=\(week.start.formatted(.iso8601)) sort:updated-desc"),
            ("login", login),
        ])
        async let commits = ghJSON(["search", "commits", "--author", login, "--author-date", range, "--sort", "author-date",
                                    "--limit", String(Self.commitLimit), "--json", "sha,commit,repository,url"])
        let (found, list) = try await (answer, commits.array ?? [])
        return DashboardHistory(
            week: week,
            commits: list.compactMap(commit).filter { week.contains($0.date) },
            merged: found.nodes("merged").compactMap { item($0, .pullRequest, date: Self.date($0["mergedAt"])) },
            completed: found.nodes("completed").compactMap { item($0, .issue, date: Self.date($0["closedAt"])) },
            reviewed: found.nodes("reviewed").compactMap { node in
                let dates = (node["reviews"]?["nodes"]?.array ?? []).compactMap { Self.date($0["submittedAt"]) }
                guard let last = dates.filter(week.contains).max() else { return nil }
                return item(node, .pullRequest, date: last)
            },
            isTruncated: found.isPartial || list.count >= Self.commitLimit)
    }

    // MARK: Leitura

    private struct Answer {
        let data: JSONValue
        let hasErrors: Bool

        func nodes(_ name: String) -> [JSONValue] { data[name]?["nodes"]?.array ?? [] }

        /// Algum resultado ficou de fora, por limite ou por uma organização sem acesso.
        var isPartial: Bool {
            guard !hasErrors, case .object(let searches) = data else { return true }
            return searches.values.contains { ($0["issueCount"]?.number ?? 0) > Double(page) }
        }
    }

    /// O `gh` sai com erro mesmo quando só parte da resposta falhou: o que veio é aproveitado e marcado como parcial.
    private func graph(_ query: String, _ variables: [(String, String)]) async throws -> Answer {
        let args = ["api", "graphql", "-f", "query=\(query)"] + variables.flatMap { ["-f", "\($0.0)=\($0.1)"] }
        let result = try await gh(args, allowFailure: true)
        let json = try? JSONValue.parse(Data(result.stdout.utf8))
        if let data = json?["data"], case .object(let searches) = data, searches.values.contains(where: { !$0.isNull }) {
            return Answer(data: data, hasErrors: result.exitCode != 0 || json?["errors"] != nil)
        }
        if result.exitCode != 0 { throw Self.classify(result.stderr, scope: nil) }
        throw WorkError.failed(NormalizedError(code: "github-parse", message: AppText("adapters.unexpectedResponseFromGh", "Resposta inesperada do gh.")))
    }

    private func item(_ node: JSONValue, _ kind: DashboardItem.Kind, phase: DashboardItem.Phase = .todo, status: String? = nil,
                      due: Date? = nil, date: Date? = nil) -> DashboardItem? {
        guard let number = node["number"]?.number.map({ Int($0) }), let project = node["repository"]?["nameWithOwner"]?.string else { return nil }
        return DashboardItem(source: descriptor.id, service: "GitHub", kind: kind, kindLabel: kind == .pullRequest ? "PR" : "Issue",
                             reference: "#\(number)", project: project, title: node["title"]?.string ?? "",
                             summary: DashboardText.excerpt(node["bodyText"]?.string), phase: phase, status: status, due: due,
                             date: date ?? Self.date(node["updatedAt"]), url: node["url"]?.string.flatMap(URL.init(string:)))
    }

    private static func status(_ node: JSONValue) -> String? {
        if node["isDraft"]?.bool == true { return "Rascunho" }
        return switch node["reviewDecision"]?.string {
        case "APPROVED": "Aprovado"
        case "CHANGES_REQUESTED": "Mudanças pedidas"
        default: nil
        }
    }

    private func commit(_ json: JSONValue) -> DashboardCommit? {
        guard let sha = json["sha"]?.string, let date = Self.date(json["commit"]?["author"]?["date"]) else { return nil }
        return DashboardCommit(id: sha, source: descriptor.id, service: "GitHub", project: json["repository"]?["fullName"]?.string ?? "",
                               title: DashboardText.firstLine(json["commit"]?["message"]?.string), date: date,
                               url: json["url"]?.string.flatMap(URL.init(string:)))
    }
}
