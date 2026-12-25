import Foundation
import Testing
import Domain
import Application
@testable import Adapters

@Suite("GitHub: issues e PRs do repositório (gh simulado)")
struct GitHubRepositoryWorkTests {
    let issueFields = "number,title,state,author,assignees,labels,createdAt,updatedAt,url"
    let prFields = "number,title,author,headRefName,baseRefName,isDraft,state,reviewDecision,statusCheckRollup,updatedAt,url"
    let detailFields = "body,createdAt,additions,deletions,changedFiles"

    func make() -> (GitHubConnector, RecordingCommandRunner) {
        let (c, r, _) = GitHubConnectorTests().make()
        return (c, r)
    }

    func issueJSON(_ n: Int, state: String = "OPEN", updated: String = "2026-12-01T10:00:00Z", body: String? = nil) -> String {
        let extra = body.map { ",\"body\":\"\($0)\"" } ?? ""
        return """
        {"number":\(n),"title":"Issue \(n)","state":"\(state)","author":{"login":"ana"},"assignees":[{"login":"bia"}],
        "labels":[{"name":"bug","color":"d73a4a"}],"createdAt":"2026-11-01T10:00:00Z","updatedAt":"\(updated)","url":"https://github.com/exemplo/app/issues/\(n)"\(extra)}
        """
    }

    func stubIssue(_ r: RecordingCommandRunner, updated: String = "2026-12-01T10:00:00Z") {
        r.on(["issue", "view", "7", "-R", "exemplo/app", "--json", issueFields + ",body"], stdout: issueJSON(7, updated: updated, body: "Corpo"))
    }

    @Test func listsOpenAndRecentlyClosedIssues() async throws {
        let (c, r) = make()
        r.on(["issue", "list", "-R", "exemplo/app", "--state", "open", "--limit", "201", "--json", issueFields], stdout: "[\(issueJSON(7))]")
        r.on(["issue", "list", "-R", "exemplo/app", "--state", "closed", "--limit", "30", "--json", issueFields], stdout: "[\(issueJSON(3, state: "CLOSED"))]")
        let listing = try await c.listIssues(repository: "exemplo/app")
        #expect(listing.issues.map(\.number) == [7, 3])
        #expect(listing.issues.map(\.isOpen) == [true, false])
        #expect(listing.issues[0].labels == [IssueLabel(name: "bug", color: "d73a4a")])
        #expect(listing.issues[0].assignees == ["bia"])
        #expect(!listing.isTruncated)
    }

    @Test func moreThanTheLimitIsReported() async throws {
        let (c, r) = make()
        r.on(["issue", "list", "-R", "exemplo/app", "--state", "open", "--limit", "201", "--json", issueFields],
             stdout: "[" + (1...201).map { issueJSON($0) }.joined(separator: ",") + "]")
        r.on(["issue", "list", "-R", "exemplo/app", "--state", "closed", "--limit", "30", "--json", issueFields], stdout: "[]")
        let listing = try await c.listIssues(repository: "exemplo/app")
        #expect(listing.issues.count == 200)
        #expect(listing.isTruncated)
    }

    @Test func createSendsLabelsAsSeparateArguments() async throws {
        let (c, r) = make()
        r.on(["issue", "create", "-R", "exemplo/app", "--title", "T; $(x)", "--body", "B", "--label", "bug", "--label", "\"a, b\""],
             stdout: "https://github.com/exemplo/app/issues/41\n")
        let number = try await c.createIssue(IssueDraft(repository: "exemplo/app", title: "T; $(x)", body: "B", labels: ["bug", "a, b"]))
        #expect(number == 41)
    }

    @Test func editSendsOnlyWhatChanged() async throws {
        let (c, r) = make()
        stubIssue(r)
        let issue = try await c.issue(repository: "exemplo/app", number: 7)
        #expect(issue.body == "Corpo")
        r.on(["issue", "edit", "7", "-R", "exemplo/app", "--title", "Novo", "--add-label", "api", "--remove-label", "bug"])
        try await c.updateIssue(issue, IssueEdit(title: "Novo", body: "Corpo", labels: ["api"]))
        #expect(r.called(["issue", "edit"]) != nil)
    }

    @Test func editDetectsAConflictBeforeWriting() async throws {
        let (c, r) = make()
        stubIssue(r)
        let issue = try await c.issue(repository: "exemplo/app", number: 7)
        stubIssue(r, updated: "2026-12-02T10:00:00Z")
        await #expect(throws: WorkError.conflict) { try await c.updateIssue(issue, IssueEdit(title: "Novo", body: "Corpo", labels: ["bug"])) }
        #expect(r.called(["issue", "edit"]) == nil)
    }

    @Test func deleteAndLabels() async throws {
        let (c, r) = make()
        r.on(["label", "list", "-R", "exemplo/app", "--limit", "200", "--json", "name,color"], stdout: #"[{"name":"bug","color":"d73a4a"}]"#)
        #expect(try await c.listLabels(repository: "exemplo/app").map(\.name) == ["bug"])
        r.on(["issue", "delete", "7", "-R", "exemplo/app", "--yes"], stderr: "HTTP 403: Must have admin rights", exit: 1)
        await #expect(throws: WorkError.notPermitted("Sem permissão para esta ação em exemplo/app.")) {
            try await c.deleteIssue(repository: "exemplo/app", number: 7)
        }
    }

    func prJSON(_ n: Int, state: String = "OPEN", closes: String? = nil, extra: String = "") -> String {
        let links = closes.map { ",\"closingIssuesReferences\":\($0)" } ?? ""
        return """
        {"number":\(n),"title":"PR \(n)","author":{"login":"ana"},"headRefName":"f","baseRefName":"main","isDraft":false,"state":"\(state)",
        "reviewDecision":"","statusCheckRollup":[],"updatedAt":"2026-12-01T10:00:00Z","url":"https://github.com/exemplo/app/pull/\(n)"\(links)\(extra)}
        """
    }

    @Test func pullRequestsCarryTheIssuesOfThisRepository() async throws {
        let (c, r) = make()
        let links = #"[{"number":7,"repository":{"name":"App","owner":{"login":"exemplo"}}},{"number":9,"repository":{"name":"outro","owner":{"login":"exemplo"}}}]"#
        r.on(["pr", "list", "-R", "exemplo/app", "--state", "open", "--limit", "50", "--json", prFields + ",closingIssuesReferences"], stdout: "[\(prJSON(12, closes: links))]")
        r.on(["pr", "list", "-R", "exemplo/app", "--state", "closed", "--limit", "10", "--json", prFields + ",closingIssuesReferences"], stdout: "[\(prJSON(8, state: "MERGED", closes: "[]"))]")
        let listing = try await c.listRepositoryPullRequests(repository: "exemplo/app")
        #expect(listing.items.map(\.pullRequest.number) == [12, 8])
        #expect(listing.items[0].closes == [7])
        #expect(listing.items[1].pullRequest.state == .merged)
        #expect(listing.hasIssueLinks)
    }

    @Test func oldCLIWithoutLinksStillLists() async throws {
        let (c, r) = make()
        for (state, limit) in [("open", "50"), ("closed", "10")] {
            r.on(["pr", "list", "-R", "exemplo/app", "--state", state, "--limit", limit, "--json", prFields + ",closingIssuesReferences"],
                 stderr: "Unknown JSON field: \"closingIssuesReferences\"\nAvailable fields:", exit: 1)
            r.on(["pr", "list", "-R", "exemplo/app", "--state", state, "--limit", limit, "--json", prFields], stdout: state == "open" ? "[\(prJSON(12))]" : "[]")
        }
        let listing = try await c.listRepositoryPullRequests(repository: "exemplo/app")
        #expect(listing.items.map(\.pullRequest.number) == [12])
        #expect(!listing.hasIssueLinks)
    }

    @Test func pullRequestDetailAndDiff() async throws {
        let (c, r) = make()
        r.on(["pr", "view", "12", "-R", "exemplo/app", "--json", prFields + "," + detailFields + ",closingIssuesReferences"],
             stdout: prJSON(12, closes: "[]", extra: #","body":"Descrição","createdAt":"2026-11-30T10:00:00Z","additions":4,"deletions":1,"changedFiles":2"#))
        let detail = try await c.pullRequestDetail(repository: "exemplo/app", number: 12)
        #expect(detail.body == "Descrição")
        #expect(detail.additions == 4 && detail.deletions == 1 && detail.changedFiles == 2)
        r.on(["pr", "diff", "12", "-R", "exemplo/app", "--color", "never"], stdout: "diff --git a/a b/a\n")
        #expect(try await c.pullRequestDiff(repository: "exemplo/app", number: 12).hasPrefix("diff --git"))
    }

    @Test func disabledIssuesAndHugeDiffHaveTheirOwnMessage() async throws {
        let (c, r) = make()
        for (state, limit) in [("open", "201"), ("closed", "30")] {
            r.on(["issue", "list", "-R", "exemplo/app", "--state", state, "--limit", limit, "--json", issueFields],
                 stderr: "the 'exemplo/app' repository has disabled issues", exit: 1)
        }
        await #expect { _ = try await c.listIssues(repository: "exemplo/app") } throws: {
            if case WorkError.failed(let e) = $0 { e.code == "github-issues-disabled" } else { false }
        }
        r.on(["pr", "diff", "12", "-R", "exemplo/app", "--color", "never"], stderr: "could not find pull request diff: HTTP 406: Sorry, the diff exceeded the maximum number of lines (20000)", exit: 1)
        await #expect { _ = try await c.pullRequestDiff(repository: "exemplo/app", number: 12) } throws: {
            if case WorkError.failed(let e) = $0 { e.code == "github-diff-too-large" } else { false }
        }
    }

    @Test func invalidRepositoryRunsNothing() async {
        let (c, r) = make()
        await #expect(throws: (any Error).self) { _ = try await c.listIssues(repository: "a b") }
        #expect(r.calls.isEmpty)
    }
}
