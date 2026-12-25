import Foundation
import Testing
import Domain

@Suite("Referências do menu #: busca e ordem")
struct RepositoryReferenceTests {
    private func item(_ kind: RepositoryReference.Kind, _ number: Int, _ title: String = "Item", state: RepositoryReference.State = .open,
                      day: Double = 0) -> RepositoryReference {
        RepositoryReference(kind: kind, number: number, title: title, repository: "exemplo/app", state: state,
                            updatedAt: Date(timeIntervalSince1970: day * 86_400))
    }

    private func numbers(_ items: [RepositoryReference], _ query: String) -> [Int] {
        ReferenceSearch.results(items, query: ReferenceQuery(query)).map(\.number)
    }

    @Test("o prefixo escolhe o tipo; o resto é número ou texto")
    func query() {
        #expect(ReferenceQuery("231") == ReferenceQuery(kind: nil, text: "231"))
        #expect(ReferenceQuery("231").number == 231)
        for prefix in ["issue/", "issues/", "Issue/"] { #expect(ReferenceQuery(prefix + "231") == ReferenceQuery(kind: .issue, text: "231")) }
        for prefix in ["pr/", "prs/", "pull/"] { #expect(ReferenceQuery(prefix + "login") == ReferenceQuery(kind: .pullRequest, text: "login")) }
        #expect(ReferenceQuery("issue") == ReferenceQuery(kind: .issue, text: ""))
        #expect(ReferenceQuery("pr") == ReferenceQuery(kind: .pullRequest, text: ""))
        #expect(ReferenceQuery("api/login") == ReferenceQuery(kind: nil, text: "api/login"))
        for text in ["", "0", "12a", "99999999999999999999999"] { #expect(ReferenceQuery(text).number == nil) }
    }

    @Test("sem busca: PRs, depois issues, do mais recente ao mais antigo; fechados por último")
    func defaultOrder() {
        let items = [item(.issue, 1, day: 9), item(.pullRequest, 2, state: .merged, day: 10), item(.pullRequest, 3, day: 1),
                     item(.pullRequest, 4, state: .draft, day: 5), item(.issue, 5, day: 20)]
        #expect(numbers(items, "") == [4, 3, 5, 1, 2])
        #expect(numbers(items, "issue/") == [5, 1])
        #expect(numbers(items, "pr") == [4, 3, 2])
    }

    @Test("número exato vem antes de tudo, mesmo fechado; depois o começo do número e o título")
    func numberRank() {
        let items = [item(.pullRequest, 7, "Volta a 23"), item(.issue, 231), item(.issue, 23, state: .closed), item(.issue, 99)]
        #expect(numbers(items, "23") == [23, 231, 7])
    }

    @Test("o título ignora maiúsculas e acentos")
    func title() {
        #expect(numbers([item(.issue, 1, "Renovação do token"), item(.issue, 2, "Outro")], "RENOVACAO") == [1])
    }

    @Test("o limite vale para abertos e fechados em separado")
    func limit() {
        let items = (1...30).map { item(.issue, $0) } + (31...60).map { item(.issue, $0, state: .closed) }
        let found = ReferenceSearch.results(items, query: ReferenceQuery(""), limit: 20)
        #expect(found.count { $0.isOpen } == 20)
        #expect(found.count == 40)
    }
}
