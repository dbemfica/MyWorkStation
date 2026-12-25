import Foundation
import Testing
@testable import Domain

@Suite("Quadro de issues do repositório")
struct IssueBoardTests {
    func issue(_ n: Int, open: Bool = true, title: String = "x", labels: [String] = []) -> RepositoryIssue {
        RepositoryIssue(number: n, title: title, repository: "exemplo/app", isOpen: open, labels: labels.map { IssueLabel(name: $0) })
    }

    @Test func columnsComeFromStateSessionAndPullRequest() {
        let board = IssueBoard(issues: [issue(1), issue(2), issue(3), issue(4, open: false)], inSession: [2, 4], inPullRequest: [3, 4])
        #expect(board.issues(in: .todo).map(\.number) == [1])
        #expect(board.issues(in: .active).map(\.number) == [2, 3])
        #expect(board.issues(in: .done).map(\.number) == [4], "fechada vence sessão e PR")
    }

    @Test func searchIgnoresCaseAndAccents() {
        let board = IssueBoard(issues: [issue(10, title: "Renovação de token"), issue(20, title: "Outra", labels: ["Área: CLI"])])
        #expect(board.matching("renovacao").issues(in: .todo).map(\.number) == [10])
        #expect(board.matching("#20").issues(in: .todo).map(\.number) == [20])
        #expect(board.matching("area").issues(in: .todo).map(\.number) == [20])
        #expect(board.matching("  ").issues(in: .todo).count == 2)
        #expect(board.matching("nada").isEmpty)
    }
}

@Suite("Texto livre para issue")
struct IssueDraftParserTests {
    let known = [IssueLabel(name: "bug"), IssueLabel(name: "good first issue"), IssueLabel(name: "API")]

    @Test func firstLineIsTitleAndRestIsBody() {
        let p = IssueDraftParser.parse("Corrige upload #bug\n\nPasso 1\nPasso 2\n", known: known)
        #expect(p.title == "Corrige upload")
        #expect(p.body == "Passo 1\nPasso 2")
        #expect(p.labels == ["bug"])
        #expect(p.unknownLabels.isEmpty)
    }

    @Test func numbersAreReferencesAndLabelsMatchTheRepository() {
        let p = IssueDraftParser.parse("Depende de #12 #api, #good-first-issue #storage #API", known: known)
        #expect(p.title == "Depende de #12")
        #expect(p.labels == ["API", "good first issue"])
        #expect(p.unknownLabels == ["storage"])
    }

    @Test func bodyIsKeptUnlessTheLineHasOnlyLabels() {
        let p = IssueDraftParser.parse("Título\n#include <a.h>\n#bug #api\nveja C# e #bug", known: known)
        #expect(p.body == "#include <a.h>\nveja C# e #bug")
        #expect(p.labels == ["bug", "API"])
    }

    @Test func onlyLabelsHasNoTitle() { #expect(IssueDraftParser.parse("#bug", known: known).title.isEmpty) }

    @Test func promptCarriesTheIssue() {
        let issue = RepositoryIssue(number: 104, title: "Token", repository: "exemplo/app", isOpen: true, body: "Detalhe", labels: [IssueLabel(name: "bug")])
        let text = IssuePrompt.text(for: issue)
        for part in ["exemplo/app#104", "Token", "bug", "Detalhe"] { #expect(text.contains(part)) }
    }
}
