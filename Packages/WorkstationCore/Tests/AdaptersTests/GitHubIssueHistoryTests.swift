import Foundation
import Testing
@testable import Adapters

@Test func githubIssueHistoryReadsClosingDateAndCatalogTypesWithoutCards() async throws {
    let (connector, runner, _) = GitHubConnectorTests().make()
    let fields = GitHubConnector.issueFields + ",closedAt,issueType"
    runner.on(["issue", "list", "-R", "exemplo/app", "--state", "open", "--limit", "201", "--json", fields],
              stdout: "[]")
    runner.on(["issue", "list", "-R", "exemplo/app", "--state", "closed", "--limit", "30", "--json", fields],
              stdout: #"[{"number":7,"state":"CLOSED","closedAt":"2026-12-01T10:00:00Z","issueType":{"name":"Bug"}}]"#)
    runner.on(["api", "orgs/exemplo/issue-types"],
              stdout: #"[{"name":"Bug","is_enabled":true},{"name":"Feature","is_enabled":true},{"name":"Antigo","is_enabled":false}]"#)

    let listing = try await connector.listIssuesWithHistory(repository: "exemplo/app")
    #expect(listing.issueTypes == ["Bug", "Feature"])
    let issue = try #require(listing.issues.first)
    #expect(issue.issueType == "Bug")
    #expect(issue.closedAt == ISO8601DateFormatter().date(from: "2026-12-01T10:00:00Z"))
}
