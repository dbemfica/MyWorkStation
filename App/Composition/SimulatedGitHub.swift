import Foundation
import Adapters
import Domain

/// `gh` simulado, usado somente com `-uiTesting`: responde aos comandos da área do GitHub com dados fictícios em
/// memória. Nenhum processo é iniciado e nenhuma conta é consultada.
final class SimulatedGitHubCLI: CommandRunning, @unchecked Sendable {
    static let repository = "exemplo/simulado"
    static let path = "/simulado/bin/gh"

    private struct Issue {
        var number: Int
        var title: String
        var body: String
        var labels: [String]
        var isOpen = true
        var kind = "Task"
        var closedAt: Date? = nil
        var updated = "2026-12-01T10:00:00Z"

        var json: [String: Any] {
            ["number": number, "title": title, "body": body, "state": isOpen ? "OPEN" : "CLOSED",
             "author": ["login": "pessoa-simulada"], "assignees": [["login": "pessoa-simulada"]],
             "labels": labels.map { ["name": $0, "color": "888888"] }, "createdAt": "2026-11-20T10:00:00Z", "updatedAt": updated,
             "url": "https://github.com/exemplo/simulado/issues/\(number)",
             "issueType": ["name": kind], "closedAt": closedAt?.ISO8601Format() as Any? ?? NSNull()]
        }
    }

    private let lock = NSLock()
    private var issues = [
        Issue(number: 101, title: "Exportar logs em JSON", body: "Permitir `--format json`.", labels: ["cli"]),
        Issue(number: 102, title: "Renovar token expirado", body: "O refresh deve ocorrer **uma vez**.", labels: ["bug"], kind: "Bug"),
        Issue(number: 100, title: "Cache no CI", body: "", labels: [], isOpen: false),
    ]
    private var _failure: String?
    private var _writes: [[String]] = []

    /// Comandos que gravariam no GitHub.
    var writes: [[String]] { lock.withLock { _writes } }
    /// Quando definido, toda gravação falha com este texto.
    var writeFailure: String? {
        get { lock.withLock { _failure } }
        set { lock.withLock { _failure = newValue } }
    }

    /// Resposta que se perde no caminho: a gravação pode ter valido ou não.
    enum LostWrite { case beforeApplying, afterApplying }
    private var _lostWrite: LostWrite?
    var losesNextWrite: LostWrite? {
        get { lock.withLock { _lostWrite } }
        set { lock.withLock { _lostWrite = newValue } }
    }

    /// Edição feita por outra pessoa no serviço.
    func edit(_ number: Int, body: String) {
        lock.withLock {
            guard let index = issues.firstIndex(where: { $0.number == number }) else { return }
            issues[index].body = body
            issues[index].updated = "2026-12-04T10:00:00Z"
        }
    }

    private static func pullRequest(_ detailed: Bool) -> [String: Any] {
        var json: [String: Any] = [
            "number": 42, "title": "Evitar refresh duplicado", "author": ["login": "pessoa-simulada"], "headRefName": "fix/token",
            "baseRefName": "main", "isDraft": false, "state": "OPEN", "reviewDecision": "", "statusCheckRollup": [[String: Any]](),
            "updatedAt": "2026-12-02T10:00:00Z", "url": "https://github.com/exemplo/simulado/pull/42",
            "closingIssuesReferences": [["number": 102, "repository": ["name": "simulado", "owner": ["login": "exemplo"]]]],
        ]
        if detailed {
            json["body"] = "Centraliza a renovação do token."
            json["createdAt"] = "2026-12-01T10:00:00Z"
            json["additions"] = 2
            json["deletions"] = 1
            json["changedFiles"] = 2
        }
        return json
    }

    private static let diff = """
    diff --git a/src/token.ts b/src/token.ts
    --- a/src/token.ts
    +++ b/src/token.ts
    @@ -1,2 +1,2 @@
     export async function token() {
    -  return refresh();
    +  return shared ?? refresh();
    diff --git a/tests/token.test.ts b/tests/token.test.ts
    --- a/tests/token.test.ts
    +++ b/tests/token.test.ts
    @@ -1 +1,2 @@
     describe('token');
    +it('compartilha o refresh');

    """

    func run(_ executable: String, _ arguments: [String], workingDirectory: String?, timeout: Double) async throws -> CommandResult {
        try lock.withLock {
            guard arguments.prefix(2) == ["issue", "edit"], let lost = _lostWrite else { return respond(arguments) }
            _lostWrite = nil
            if lost == .afterApplying { _ = respond(arguments) } else { _writes.append(arguments) }
            throw CommandError.timedOut(seconds: timeout)
        }
    }

    private func value(_ flag: String, _ args: [String]) -> String? {
        args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
    }

    private func respond(_ args: [String]) -> CommandResult {
        let command = args.prefix(2).joined(separator: " ")
        if ["issue create", "issue edit", "issue close", "issue reopen", "issue delete", "pr review", "pr merge", "pr create"].contains(command) {
            if let _failure { return CommandResult(exitCode: 1, stdout: "", stderr: _failure) }
            _writes.append(args)
        }
        let number = args.count > 2 ? Int(args[2]) : nil
        let index = issues.firstIndex { $0.number == number }
        switch command {
        case "--version": return text("gh version 2.92.0 (2026-04-28)")
        case "auth status":
            return json(["hosts": ["github.com": [["state": "success", "active": true, "login": "pessoa-simulada"]]]])
        case "api orgs/exemplo/issue-types":
            return json(["Bug", "Feature", "Task"].map { ["name": $0, "is_enabled": true] as [String: Any] })
        case "repo list":
            return json(["exemplo/simulado", "exemplo/outro"].map { ["nameWithOwner": $0, "name": $0.split(separator: "/")[1], "isPrivate": false] as [String: Any] })
        case "repo view": return json(["isPrivate": false])
        case "label list": return json(["bug", "cli"].map { ["name": $0, "color": "888888"] })
        case "issue list":
            guard value("-R", args) == Self.repository else { return json([Any]()) }
            let open = value("--state", args) == "open"
            var matching = issues.filter { $0.isOpen == open }
            if !open, ProcessInfo.processInfo.environment["MW_GITHUB_PRINTS"] != nil {
                let week = DashboardWeek.containing(.now, timeZone: .current)
                matching += [
                    Issue(number: 103, title: "Melhorar a busca", body: "", labels: [], isOpen: false,
                          kind: "Feature", closedAt: week.start),
                    Issue(number: 104, title: "Revisar documentação", body: "", labels: [], isOpen: false,
                          closedAt: week.previous(timeZone: .current).start),
                ]
            }
            return json(matching.map(\.json))
        case "issue view":
            guard let index else { return CommandResult(exitCode: 1, stdout: "", stderr: "HTTP 404") }
            return json(issues[index].json.merging(["comments": [[String: Any]]()]) { $1 })
        case "issue create":
            let labels = args.indices.filter { args[$0] == "--label" }.map { args[$0 + 1] }
            let new = (issues.map(\.number).max() ?? 0) + 1
            issues.insert(Issue(number: new, title: value("--title", args) ?? "", body: value("--body", args) ?? "", labels: labels), at: 0)
            return text("https://github.com/exemplo/simulado/issues/\(new)")
        case "issue edit":
            if let index {
                if let title = value("--title", args) { issues[index].title = title }
                if let body = value("--body", args) { issues[index].body = body }
                issues[index].updated = "2026-12-03T10:00:00Z"
            }
            return text("")
        case "issue close", "issue reopen":
            if let index { issues[index].isOpen = command == "issue reopen" }
            return text("")
        case "issue delete":
            if let index { issues.remove(at: index) }
            return text("")
        case "pr list":
            return json(value("--state", args) == "open" && value("-R", args) == Self.repository ? [Self.pullRequest(false)] : [])
        case "pr view":
            guard number == 42 else {
                return CommandResult(exitCode: 1, stdout: "", stderr: "GraphQL: Could not resolve to a PullRequest with the number of \(number ?? 0).")
            }
            return json(Self.pullRequest(true))
        case "pr diff": return text(Self.diff)
        case "api graphql": return json(["data": dashboard(args)])
        case "search commits":
            // O período pedido começa na segunda-feira da semana anterior.
            guard let start = value("--author-date", args)?.components(separatedBy: "..").first,
                  let monday = try? Date(start, strategy: .iso8601) else { return json([Any]()) }
            return json([1, 1, 3].enumerated().map { index, day in
                ["sha": "c0ffee\(index)", "url": "https://github.com/exemplo/simulado/commit/c0ffee\(index)",
                 "repository": ["fullName": Self.repository],
                 "commit": ["message": "Commit simulado \(index + 1)",
                            "author": ["date": monday.addingTimeInterval(Double(day * 24 + 10) * 3600).formatted(.iso8601)]]] as [String: Any]
            })
        default: return json([Any]())
        }
    }

    /// Resposta GraphQL do Dashboard: as issues abertas e o PR simulado. O histórico não tem PRs nem issues.
    private func dashboard(_ args: [String]) -> [String: Any] {
        func result(_ nodes: [[String: Any]]) -> [String: Any] { ["issueCount": nodes.count, "nodes": nodes] }
        guard args.contains(where: { $0.contains("authored:search") }) else {
            return ["merged": result([]), "completed": result([]), "reviewed": result([])]
        }
        func node(_ json: [String: Any], linked: Bool = false) -> [String: Any] {
            var node = json.filter { ["number", "title", "url", "updatedAt", "isDraft", "reviewDecision"].contains($0.key) }
            node["bodyText"] = json["body"]
            node["repository"] = ["nameWithOwner": Self.repository]
            node["closedByPullRequestsReferences"] = ["nodes": linked ? [["state": "OPEN"]] : []]
            return node
        }
        return ["assigned": result(issues.filter(\.isOpen).map { node($0.json, linked: $0.number == 102) }),
                "authored": result([node(Self.pullRequest(true))]), "reviews": result([])]
    }

    private func text(_ value: String) -> CommandResult { CommandResult(exitCode: 0, stdout: value, stderr: "") }
    private func json(_ value: Any) -> CommandResult {
        text((try? JSONSerialization.data(withJSONObject: value)).map { String(decoding: $0, as: UTF8.self) } ?? "null")
    }
}
