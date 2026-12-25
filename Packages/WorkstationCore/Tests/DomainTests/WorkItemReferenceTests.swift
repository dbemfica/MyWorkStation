import Foundation
import Testing
import Domain

@Suite("Referências do menu #: cards")
struct WorkItemReferenceTests {
    private let azure = ConnectorID("azure-devops")

    private func item(_ kind: RepositoryReference.Kind, _ number: Int, state: RepositoryReference.State = .open, day: Double = 0) -> RepositoryReference {
        RepositoryReference(kind: kind, number: number, title: "Item", repository: "Loja", state: state,
                            updatedAt: Date(timeIntervalSince1970: day * 86_400), source: azure)
    }

    @Test("card/ filtra só os cards")
    func prefix() {
        for prefix in ["card/", "cards/", "Card/"] { #expect(ReferenceQuery(prefix + "482") == ReferenceQuery(kind: .workItem, text: "482")) }
        let found = ReferenceSearch.results([item(.pullRequest, 1), item(.workItem, 2), item(.issue, 3)], query: ReferenceQuery("card/"))
        #expect(found.map(\.number) == [2])
    }

    @Test("cards vêm antes de PRs e issues, e os fechados continuam por último")
    func order() {
        let items = [item(.issue, 1, day: 9), item(.pullRequest, 2, day: 8), item(.workItem, 3, day: 1), item(.workItem, 4, state: .closed, day: 20)]
        #expect(ReferenceSearch.results(items, query: ReferenceQuery("")).map(\.number) == [3, 2, 1, 4])
    }

    @Test("o mesmo repositório e número em outra origem é outro item")
    func identity() {
        var other = item(.pullRequest, 7)
        #expect(other.source == azure)
        other.source = RepositoryReference.gitHub
        #expect(other.id != item(.pullRequest, 7).id)
    }
}
