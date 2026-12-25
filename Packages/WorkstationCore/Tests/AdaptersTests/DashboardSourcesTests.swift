import Foundation
import Testing
import Domain
import Application
import TestSupport
@testable import Adapters

private func day(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }
private let week = DashboardWeek.containing(day("2026-12-16T12:00:00-03:00"), timeZone: TimeZone(identifier: "America/Sao_Paulo")!)

@Suite("Dashboard no GitHub (gh simulado)")
struct GitHubDashboardTests {
    /// Responde pelo tipo de comando, porque o texto da consulta é longo.
    final class Runner: CommandRunning, @unchecked Sendable {
        let lock = NSLock()
        var calls: [[String]] = []
        var graph = CommandResult(exitCode: 0, stdout: "{}", stderr: "")
        var commits = "[]"
        func run(_ executable: String, _ arguments: [String], workingDirectory: String?, timeout: Double) async throws -> CommandResult {
            lock.withLock {
                calls.append(arguments)
                switch arguments.prefix(2).joined(separator: " ") {
                case "--version": return CommandResult(exitCode: 0, stdout: "gh version 2.92.0 (2026-04-28)\n", stderr: "")
                case "auth status": return CommandResult(exitCode: 0, stdout: GitHubFixture.text("auth-status-ok"), stderr: "")
                case "api graphql": return graph
                case "search commits": return CommandResult(exitCode: 0, stdout: commits, stderr: "")
                default: return CommandResult(exitCode: 1, stdout: "", stderr: "inesperado")
                }
            }
        }
        func call(_ prefix: String) -> [String]? { lock.withLock { calls.first { $0.joined(separator: " ").hasPrefix(prefix) } } }
    }

    private func make() -> (GitHubConnector, Runner) {
        let runner = Runner()
        return (GitHubConnector(locator: ExecutableLocator(isExecutable: { $0 == "/opt/homebrew/bin/gh" }, loginShellPath: { nil }, processPath: "", home: "/x"),
                                runnerFactory: { _ in runner }, openTerminal: { _ in }), runner)
    }

    private func node(_ number: Int, _ extra: String = "") -> String {
        #"{"number":\#(number),"title":"Título \#(number)","bodyText":" Texto ","url":"https://github.com/a/b/issues/\#(number)","updatedAt":"2026-12-20T10:00:00Z","repository":{"nameWithOwner":"a/b"}\#(extra)}"#
    }

    @Test func planReadsEverythingInOneCall() async throws {
        let (c, runner) = make()
        let linked = node(1, #","milestone":{"dueOn":"2026-12-24T00:00:00Z"},"closedByPullRequestsReferences":{"nodes":[{"state":"OPEN"}]}"#)
        let plain = node(2, #","milestone":null,"closedByPullRequestsReferences":{"nodes":[{"state":"MERGED"}]}"#)
        runner.graph = CommandResult(exitCode: 0, stdout: """
        {"data":{"assigned":{"issueCount":2,"nodes":[\(linked),\(plain)]},
        "authored":{"issueCount":1,"nodes":[\(node(3, #","isDraft":true"#))]},"reviews":{"issueCount":150,"nodes":[\(node(4)),{}]}}}
        """, stderr: "")
        let plan = try await c.dashboardPlan()
        #expect(plan.assigned.map(\.phase) == [.active, .todo])
        #expect(plan.assigned[0].due == day("2026-12-24T00:00:00Z"))
        #expect(plan.assigned[0].summary == "Texto")
        #expect(plan.assigned[0].project + plan.assigned[0].reference == "a/b#1")
        #expect(plan.authored.map(\.status) == ["Rascunho"])
        #expect(plan.reviews.map(\.kind) == [.pullRequest])
        #expect(plan.isTruncated, "150 revisões, só uma página lida")
        #expect(runner.calls.filter { $0.first == "api" }.count == 1)
        let call = try #require(runner.call("api graphql"))
        #expect(call.contains { $0.hasPrefix("assigned=is:issue is:open assignee:@me") })
        #expect(call.contains { $0.hasPrefix("reviews=is:pr is:open review-requested:@me") })
    }

    @Test func historyIsLimitedToTheWeek() async throws {
        let (c, runner) = make()
        let inside = #","reviews":{"nodes":[{"submittedAt":"2026-12-10T10:00:00Z"},{"submittedAt":"2026-12-17T10:00:00Z"}]}"#
        let outside = #","reviews":{"nodes":[{"submittedAt":"2026-12-22T10:00:00Z"}]}"#
        runner.graph = CommandResult(exitCode: 0, stdout: """
        {"data":{"merged":{"issueCount":1,"nodes":[\(node(5, #","mergedAt":"2026-12-15T10:00:00Z""#))]},
        "completed":{"issueCount":1,"nodes":[\(node(6, #","closedAt":"2026-12-16T10:00:00Z""#))]},
        "reviewed":{"issueCount":2,"nodes":[\(node(7, inside)),\(node(8, outside))]}}}
        """, stderr: "")
        runner.commits = """
        [{"sha":"aaa","url":"https://github.com/a/b/commit/aaa","repository":{"fullName":"a/b"},"commit":{"message":"Primeira linha\\n\\nresto","author":{"date":"2026-12-14T09:00:00-03:00"}}},
        {"sha":"bbb","repository":{"fullName":"a/b"},"commit":{"message":"Fora","author":{"date":"2026-12-21T00:00:00-03:00"}}}]
        """
        let history = try await c.dashboardHistory(in: week)
        #expect(history.week == week)
        #expect(history.commits.map(\.title) == ["Primeira linha"])
        #expect(history.merged.map(\.date) == [day("2026-12-15T10:00:00Z")])
        #expect(history.completed.map(\.kind) == [.issue])
        #expect(history.reviewed.map(\.reference) == ["#7"])
        #expect(history.reviewed[0].date == day("2026-12-17T10:00:00Z"))
        let range = "2026-12-14T03:00:00Z..2026-12-21T02:59:59Z"
        #expect(try #require(runner.call("search commits")).contains(range))
        let graph = try #require(runner.call("api graphql"))
        #expect(graph.contains { $0.contains("merged:\(range)") })
        #expect(graph.contains("login=pessoa-teste"))
    }

    @Test func partialAnswerIsKeptAndMarkedButATotalFailureThrows() async throws {
        let (c, runner) = make()
        runner.graph = CommandResult(exitCode: 1, stdout: #"{"data":{"assigned":{"issueCount":1,"nodes":[\#(node(1))]},"authored":{"nodes":[]},"reviews":{"nodes":[]}},"errors":[{"message":"SAML"}]}"#, stderr: "gh: SAML")
        let plan = try await c.dashboardPlan()
        #expect(plan.assigned.count == 1)
        #expect(plan.isTruncated)
        runner.graph = CommandResult(exitCode: 1, stdout: "", stderr: "HTTP 401: gh auth login")
        await #expect(throws: WorkError.self) { try await c.dashboardPlan() }
    }
}

@Suite("Dashboard no Azure DevOps (API REST simulada)")
struct AzureDashboardTests {
    static let me = "33333333-3333-3333-3333-333333333333"

    /// Responde pelo caminho e guarda os pedidos.
    final class HTTP: HTTPClient, @unchecked Sendable {
        let lock = NSLock()
        var requests: [URLRequest] = []
        var denied: Set<String> = []
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let url = request.url!, path = url.path, query = url.query() ?? ""
            let sent = request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
            let isDenied = lock.withLock { requests.append(request); return denied.contains { path.contains($0) } }
            let body: String = if path.hasSuffix("connectionData") { AzureFixture.text("connection") }
            else if path.hasSuffix("/wiql") { sent.contains("ClosedDate") ? #"{"workItems":[{"id":3}]}"# : #"{"workItems":[{"id":1},{"id":2},{"id":4}]}"# }
            else if path.hasSuffix("/workitemsbatch") { Self.items }
            else if path.hasSuffix("/states") { #"{"value":[{"name":"New","category":"Proposed"},{"name":"Fazendo","category":"InProgress"},{"name":"Pronto","category":"Completed"}]}"# }
            else if path.hasSuffix("/git/pullrequests") { Self.pulls(query) }
            else if path.hasSuffix("/git/repositories") {
                #"{"value":[{"id":"r1","name":"app","defaultBranch":"refs/heads/main","project":{"name":"Projeto"}},{"id":"r2","name":"vazio","project":{"name":"Projeto"}},{"id":"r3","name":"velho","isDisabled":true,"defaultBranch":"refs/heads/main","project":{"name":"Projeto"}}]}"#
            } else if path.hasSuffix("/commits") {
                #"{"value":[{"commitId":"abc","comment":"Ajuste\nmais","author":{"date":"2026-12-15T10:00:00Z"},"remoteUrl":"https://dev.azure.com/exemplo/c/abc"},{"commitId":"def","comment":"Fora","author":{"date":"2026-12-22T10:00:00Z"}}]}"#
            } else { "{}" }
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: isDenied ? 403 : 200, httpVersion: nil, headerFields: nil)!)
        }

        static let items = """
        {"value":[
        {"id":1,"fields":{"System.TeamProject":"Projeto","System.Title":"Um","System.WorkItemType":"Bug","System.State":"New","Microsoft.VSTS.Scheduling.TargetDate":"2026-12-24T03:00:00Z","System.Description":"<div>Olá &amp; tchau</div>"}},
        {"id":2,"fields":{"System.TeamProject":"Projeto","System.Title":"Dois","System.WorkItemType":"Bug","System.State":"Fazendo","Microsoft.VSTS.Scheduling.DueDate":"2026-12-23T03:00:00Z","Microsoft.VSTS.Scheduling.TargetDate":"2026-12-30T03:00:00Z"}},
        {"id":3,"fields":{"System.TeamProject":"Projeto","System.Title":"Três","System.WorkItemType":"Bug","System.State":"Pronto","Microsoft.VSTS.Common.ClosedDate":"2026-12-16T10:00:00.123Z"}},
        {"id":4,"fields":{"System.TeamProject":"Projeto","System.Title":"Quatro","System.WorkItemType":"Bug","System.State":"Pronto"}}]}
        """

        static func pull(_ id: Int, creator: String, vote: Int?, closed: String? = nil) -> String {
            let reviewers = vote.map { #"[{"id":"\#(me)","vote":\#($0)}]"# } ?? "[]"
            let date = closed.map { #","closedDate":"\#($0)""# } ?? ""
            return #"{"pullRequestId":\#(id),"title":"PR \#(id)","description":"Texto","status":"\#(closed == nil ? "active" : "completed")","createdBy":{"id":"\#(creator)"},"reviewers":\#(reviewers),"creationDate":"2026-12-10T10:00:00Z"\#(date),"repository":{"name":"app","project":{"name":"Projeto"}}}"#
        }

        static func pulls(_ query: String) -> String {
            let mine = query.contains("creatorId"), active = query.contains("status=active")
            let list = switch (mine, active) {
            case (true, true): [pull(10, creator: me, vote: nil)]
            case (false, true): [pull(11, creator: "x", vote: 0), pull(12, creator: "x", vote: 10), pull(10, creator: me, vote: 0)]
            case (true, false): [pull(13, creator: me, vote: nil, closed: "2026-12-15T10:00:00Z"), pull(14, creator: me, vote: nil, closed: "2026-12-01T10:00:00Z")]
            case (false, false): [pull(15, creator: "x", vote: 10, closed: "2026-12-16T10:00:00Z"), pull(16, creator: "x", vote: 0, closed: "2026-12-16T10:00:00Z")]
            }
            return #"{"value":[\#(list.joined(separator: ","))]}"#
        }
    }

    private func make() async -> (AzureDevOpsConnector, HTTP) {
        let http = HTTP()
        let c = AzureDevOpsConnector(http: http, secrets: InMemorySecretStore([AzureDevOpsConnectorTests.org: "pat-ficticio"]))
        await c.apply(configuration: ["organization": AzureDevOpsConnectorTests.org, "project": "Projeto"])
        return (c, http)
    }

    @Test func planUsesTheProcessPhaseDueDateAndPendingVotes() async throws {
        let (c, _) = await make()
        let plan = try await c.dashboardPlan()
        // O item 4 está num estado concluído com nome próprio do processo.
        #expect(plan.assigned.map(\.reference) == ["#1", "#2"])
        #expect(plan.assigned.map(\.phase) == [.todo, .active])
        #expect(plan.assigned.map(\.due) == [day("2026-12-24T03:00:00Z"), day("2026-12-23T03:00:00Z")])
        #expect(plan.assigned[0].summary == "Olá & tchau")
        #expect(plan.assigned[0].service == "Azure Boards")
        #expect(plan.authored.map(\.reference) == ["!10"])
        #expect(plan.reviews.map(\.reference) == ["!11"])
        #expect(!plan.isTruncated)
    }

    @Test func historyKeepsOnlyTheWeekAndSkipsUnusableRepositories() async throws {
        let (c, http) = await make()
        let history = try await c.dashboardHistory(in: week)
        #expect(history.completed.map(\.reference) == ["#3"])
        #expect(history.completed[0].date == day("2026-12-16T10:00:00Z"))
        #expect(history.merged.map(\.reference) == ["!13"])
        #expect(history.reviewed.map(\.reference) == ["!15"])
        #expect(history.commits.map(\.title) == ["Ajuste"])
        let commits = http.requests.compactMap(\.url).filter { $0.path.hasSuffix("/commits") }
        #expect(commits.count == 1)
        #expect(commits[0].absoluteString.contains("searchCriteria.author=pessoa%40exemplo.test"))
        #expect(http.requests.allSatisfy { $0.httpMethod == "GET" || $0.url!.path.contains("/wit/wi") || $0.url!.path.contains("/wit/workitemsbatch") })
    }

    @Test func aMissingScopeHidesOnlyItsPart() async throws {
        let (c, http) = await make()
        http.denied = ["/git/"]
        let plan = try await c.dashboardPlan()
        #expect(plan.assigned.count == 2)
        #expect(plan.authored.isEmpty)
        http.denied = ["/git/", "/wit/"]
        await #expect(throws: WorkError.self) { try await c.dashboardPlan() }
    }
}
