import Foundation
import Testing
import Domain

@Test func githubIssuesUseClosingDateAndCombiningFilters() {
    let now = Date(timeIntervalSince1970: 1_767_225_600)
    let zone = TimeZone(secondsFromGMT: 0)!
    let lastWeek = DashboardWeek.containing(now, timeZone: zone).previous(timeZone: zone)
    let repository = "exemplo/portal"
    let issues = [
        RepositoryIssue(number: 1, title: "Revisar busca", repository: repository, isOpen: true, issueType: "Tarefa"),
        RepositoryIssue(number: 2, title: "Revisar menu", repository: repository, isOpen: false,
                        updatedAt: now, closedAt: lastWeek.start, issueType: "Tarefa"),
        RepositoryIssue(number: 3, title: "Revisar texto", repository: repository, isOpen: false,
                        closedAt: lastWeek.start.addingTimeInterval(-1), issueType: "Tarefa"),
        RepositoryIssue(number: 4, title: "Revisar rota", repository: repository, isOpen: false,
                        closedAt: now, issueType: "Tarefa"),
        RepositoryIssue(number: 5, title: "Revisar erro", repository: repository, isOpen: true, issueType: "Bug"),
    ]
    let sections = IssueBoard(issues: issues).matching("Revisar", type: "Tarefa").sections(now: now, timeZone: zone)
    #expect(sections.map { $0.issues.map(\.number) } == [[1], [4], [2], [3]])
}
