import Foundation
import Testing
@testable import Domain

@Suite("Referências que podem ser refinadas")
struct RefinementEligibilityTests {
    func item(_ kind: ContextItem.Kind, _ source: String, _ number: Int, scope: String? = "exemplo/app") -> ContextItem {
        ContextItem(kind: kind, source: ConnectorID(source), title: "#\(number) Título \(number)",
                    externalID: "https://exemplo.test/\(source)/\(number)", scope: scope)
    }

    @Test func onlyPickedIssuesAndCards() {
        let issue = item(.issue, "github", 42), card = item(.workItem, "azure-devops", 7, scope: "Loja")
        let context = [issue, card, item(.pullRequest, "github", 43), item(.workItem, "github", 8), item(.issue, "azure-devops", 9),
                       ContextItem.quote("texto")]
        let all = Set(context.map(\.id))
        #expect(RefinementEligibility.cards(in: context, picks: all).map(\.number) == [42, 7])
        #expect(RefinementEligibility.cards(in: context, picks: [issue.id]).map(\.number) == [42])
        #expect(RefinementEligibility.cards(in: context, picks: []) == [])
        #expect(RefinementEligibility.cards(in: [], picks: all) == [])
    }

    @Test func repeatedItemsCountOnce() {
        let a = item(.issue, "github", 42), b = item(.issue, "github", 42, scope: "Exemplo/App")
        #expect(RefinementEligibility.cards(in: [a, b], picks: [a.id, b.id]).count == 1)
    }

    @Test func carriesTheIdentity() throws {
        let issue = item(.issue, "github", 42)
        let card = try #require(RefinementEligibility.cards(in: [issue], picks: [issue.id]).first)
        #expect(card.source == RepositoryReference.gitHub)
        #expect(card.scope == "exemplo/app")
        #expect(card.title == "Título 42")
        #expect(card.link?.absoluteString == "https://exemplo.test/github/42")
        #expect(card.label == "#42")
    }
}
