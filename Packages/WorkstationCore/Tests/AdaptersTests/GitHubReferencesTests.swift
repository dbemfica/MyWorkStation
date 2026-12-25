import Foundation
import Testing
import Domain
import Application
@testable import Adapters

@Suite("GitHub: referências do menu # (gh simulado)")
struct GitHubReferencesTests {
    private let prFields = "number,title,state,isDraft,updatedAt,url"
    private let issueFields = "number,title,state,updatedAt,url"
    private let repo = "exemplo/app"

    private func make() -> (GitHubConnector, RecordingCommandRunner) {
        let (c, r, _) = GitHubConnectorTests().make()
        return (c, r)
    }

    private func json(_ n: Int, _ path: String, state: String = "OPEN", draft: Bool? = nil) -> String {
        let extra = draft.map { ",\"isDraft\":\($0)" } ?? ""
        return """
        {"number":\(n),"title":"Item \(n)","state":"\(state)","updatedAt":"2026-12-01T10:00:00Z","url":"https://github.com/exemplo/app/\(path)/\(n)"\(extra)}
        """
    }

    @Test func openItemsKeepKindStateAndLink() async throws {
        let (c, r) = make()
        r.on(["pr", "list", "-R", repo, "--state", "open", "--limit", "200", "--json", prFields],
             stdout: "[\(json(42, "pull", draft: false)),\(json(43, "pull", draft: true))]")
        r.on(["issue", "list", "-R", repo, "--state", "open", "--limit", "200", "--json", issueFields], stdout: "[\(json(7, "issues"))]")
        let items = try await c.openReferences(repository: repo)
        #expect(items.map(\.number) == [42, 43, 7])
        #expect(items.map(\.kind) == [.pullRequest, .pullRequest, .issue])
        #expect(items.map(\.state) == [.open, .draft, .open])
        #expect(items[2].url?.absoluteString == "https://github.com/exemplo/app/issues/7")
        #expect(items[2].updatedAt != nil)
    }

    @Test func disabledIssuesStillShowPullRequests() async throws {
        let (c, r) = make()
        r.on(["pr", "list", "-R", repo, "--state", "open", "--limit", "200", "--json", prFields], stdout: "[\(json(42, "pull"))]")
        r.on(["issue", "list", "-R", repo, "--state", "open", "--limit", "200", "--json", issueFields],
             stderr: "the 'exemplo/app' repository has disabled issues", exit: 1)
        #expect(try await c.openReferences(repository: repo).map(\.number) == [42])
    }

    @Test func closedTextSearchesTitles() async throws {
        let (c, r) = make()
        let search = ["--state", "closed", "--limit", "30", "--search", "\"login\" in:title sort:updated-desc", "--json"]
        r.on(["pr", "list", "-R", repo] + search + [prFields], stdout: "[\(json(5, "pull", state: "MERGED", draft: false)),\(json(6, "pull", state: "CLOSED", draft: true))]")
        r.on(["issue", "list", "-R", repo] + search + [issueFields], stdout: "[\(json(3, "issues", state: "CLOSED"))]")
        let items = try await c.closedReferences(repository: repo, query: ReferenceQuery("login"))
        #expect(items.map(\.state) == [.merged, .closed, .closed])
        #expect(try await c.closedReferences(repository: repo, query: ReferenceQuery("issue/login")).map(\.number) == [3])
    }

    @Test func closedWithoutTextListsTheRecentOnes() async throws {
        let (c, r) = make()
        r.on(["pr", "list", "-R", repo, "--state", "closed", "--limit", "30", "--search", "sort:updated-desc", "--json", prFields], stdout: "[]")
        #expect(try await c.closedReferences(repository: repo, query: ReferenceQuery("pr/")).isEmpty)
        #expect(r.called(["issue"]) == nil)
    }

    @Test func aNumberIsReadDirectly() async throws {
        let (c, r) = make()
        let missing = "GraphQL: Could not resolve to a PullRequest with the number of 9."
        r.on(["pr", "view", "5", "-R", repo, "--json", prFields], stdout: json(5, "pull", state: "MERGED"))
        r.on(["pr", "view", "9", "-R", repo, "--json", prFields], stderr: missing, exit: 1)
        r.on(["issue", "view", "9", "-R", repo, "--json", issueFields], stdout: json(9, "issues", state: "CLOSED"))
        r.on(["pr", "view", "10", "-R", repo, "--json", prFields], stderr: missing, exit: 1)
        r.on(["issue", "view", "10", "-R", repo, "--json", issueFields], stderr: missing, exit: 1)
        // O gh aceita o número de um PR em `issue view`.
        r.on(["issue", "view", "5", "-R", repo, "--json", issueFields], stdout: json(5, "pull", state: "MERGED"))
        func find(_ text: String) async throws -> [RepositoryReference] { try await c.closedReferences(repository: repo, query: ReferenceQuery(text)) }
        #expect(try await find("5").map(\.kind) == [.pullRequest])
        #expect(try await find("9").map(\.kind) == [.issue])
        #expect(try await find("10").isEmpty)
        #expect(try await find("issue/5").isEmpty)
        #expect(try await find("pr/9").isEmpty)
    }

    @Test func invalidRepositoryNeverReachesTheTool() async throws {
        let (c, r) = make()
        await #expect(throws: WorkError.self) { try await c.openReferences(repository: "--web") }
        await #expect(throws: WorkError.self) { try await c.closedReferences(repository: "x", query: ReferenceQuery("1")) }
        #expect(r.called(["pr"]) == nil && r.called(["issue"]) == nil)
    }
}
