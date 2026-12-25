import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Área do repositório: coordenação")
struct RepositoryWorkControllerTests {
    let port = FakeRepositoryWork()

    func make() -> RepositoryWorkController {
        let port = port
        return RepositoryWorkController(work: { port }, repositories: { port }, describe: { "\($0)" })
    }
    func issue(_ n: Int, open: Bool = true) -> RepositoryIssue {
        RepositoryIssue(number: n, title: "Issue \(n)", repository: "exemplo/app", isOpen: open)
    }

    @Test func loadsTheFirstRepositoryOrTheRememberedOne() async {
        let c = make()
        await c.load()
        #expect(c.repository == "exemplo/app")
        let other = make()
        other.restore(repository: "org/fora-da-lista")
        await other.load()
        #expect(other.repository == "org/fora-da-lista")
    }

    @Test func boardUsesSessionsAndOpenPullRequests() async {
        let closed = RepositoryPullRequest(pullRequest: PullRequest(number: 11, title: "p", repository: "exemplo/app", state: .merged), closes: [1])
        let open = RepositoryPullRequest(pullRequest: PullRequest(number: 12, title: "p", repository: "exemplo/app"), closes: [2])
        port.set([issue(1), issue(2), issue(3)], [open, closed], in: "exemplo/app")
        let c = make()
        await c.load()
        let board = c.board(inSession: [3])
        #expect(board.issues(in: .todo).map(\.number) == [1], "PR encerrado não deixa a issue ativa")
        #expect(board.issues(in: .active).map(\.number) == [2, 3])
    }

    @Test func lateAnswerFromAnotherRepositoryIsDiscarded() async {
        port.set([issue(1)], in: "exemplo/app")
        port.set([issue(50)], in: "exemplo/docs")
        port.hold("exemplo/app")
        let c = make()
        c.restore(repository: "exemplo/app")
        let slow = Task { await c.load() }
        while !port.isWaiting("exemplo/app") { await Task.yield() }
        c.select(repository: "exemplo/docs")
        await c.load()
        port.open("exemplo/app")
        await slow.value
        #expect(c.issues.map(\.number) == [50])
        #expect(!c.isLoading)
    }

    @Test func failureKeepsTheLastResult() async {
        port.set([issue(1)], in: "exemplo/app")
        let c = make()
        await c.load()
        port.failure = .notPermitted("não")
        await c.load()
        #expect(c.issues.map(\.number) == [1])
        #expect(c.issuesError != nil)
        port.failure = nil
        await c.load()
        #expect(c.issuesError == nil)
    }

    @Test func previewOnlyTakesKnownLabelsAndNeedsATitle() async {
        let c = make()
        await c.load()
        c.promptText = "#bug"
        #expect(!c.makePreview())
        c.promptText = "Corrigir #bug #nova"
        #expect(c.makePreview())
        #expect(c.draft == IssueDraft(repository: "exemplo/app", title: "Corrigir", labels: ["bug"]))
        #expect(c.unknownLabels == ["nova"])
        c.discardPreview()
        #expect(c.draft == nil)
        #expect(c.promptText == "Corrigir #bug #nova", "descartar o preview mantém o texto")
        #expect(c.makePreview())
        c.finishCreation()
        #expect(c.draft == nil && c.promptText.isEmpty)
    }

    @Test func openingAnIssueLoadsTheBodyAndKeepsTheEditOnReload() async {
        port.set([issue(1)], in: "exemplo/app")
        let c = make()
        await c.load()
        c.open(.issue(1))
        await c.loadDetail()
        #expect(c.issueDetail?.body == "Corpo 1")
        #expect(c.edit == nil)
        c.beginEdit()
        c.edit?.title = "Meu título"
        await c.loadDetail()
        #expect(c.edit?.title == "Meu título")
        c.open(.issues)
        #expect(c.edit == nil && c.issueDetail == nil)
    }

    @Test func pullRequestDiffIsSplitByFile() async {
        port.diff = "diff --git a/a.txt b/a.txt\n--- a/a.txt\n+++ b/a.txt\n@@ -1 +1 @@\n-a\n+b\ndiff --git a/b.txt b/b.txt\n--- a/b.txt\n+++ b/b.txt\n@@ -1 +1 @@\n-a\n+b\n"
        let c = make()
        await c.load()
        c.open(.pullRequest(12))
        await c.loadDetail()
        #expect(c.pullRequestDetail?.body == "Texto")
        #expect(c.files?.map(\.path) == ["a.txt", "b.txt"])
    }

    @Test func resetAndAnotherAccountClearTheData() async {
        port.set([issue(1)], in: "exemplo/app")
        let c = make()
        c.use(account: "ana")
        await c.load()
        c.use(account: "ana")
        #expect(c.issues.count == 1)
        c.use(account: "bia")
        #expect(c.issues.isEmpty && c.repositories.isEmpty)
        await c.load()
        c.use(account: nil)
        #expect(c.issues.isEmpty)
    }
}

@MainActor
@Suite("Sessão ligada a uma issue")
struct LinkedIssueTests {
    let link = LinkedIssue(connector: ConnectorID("github"), repository: "exemplo/app", number: 7, title: "T")

    @Test func linkIsProjectedAndPersisted() throws {
        let sessions = SessionsController { _ in nil }
        let id = sessions.createSession()
        sessions.setLinkedIssue(id, link)
        #expect(sessions.info(id)?.linkedIssue == link)
        let data = try JSONEncoder().encode(try #require(sessions.session(id)))
        #expect(try JSONDecoder().decode(AgentSession.self, from: data).linkedIssue == link)
        var old = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        old["linkedIssue"] = nil
        #expect(try JSONDecoder().decode(AgentSession.self, from: JSONSerialization.data(withJSONObject: old)).linkedIssue == nil)
    }

    @Test func lastRepositoryIsPersisted() throws {
        var prefs = Preferences()
        prefs.gitHubRepository = "exemplo/app"
        #expect(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs)).gitHubRepository == "exemplo/app")
        #expect(try JSONDecoder().decode(Preferences.self, from: Data("{}".utf8)).gitHubRepository == nil)
    }
}
