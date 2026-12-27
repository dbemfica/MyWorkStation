import Foundation
import Testing
@testable import Domain

@Suite("Refinamento de requisitos")
struct RefinementTests {
    typealias Phase = RequirementRefinement.Phase
    static let card = RefinementCardReference(source: RepositoryReference.gitHub, kind: .issue, number: 42, scope: "exemplo/app",
                                              title: "Filtro", link: nil)
    let selection = AgentSelection(providerID: ConnectorID("claude-code"), modelID: "m")

    @Test func followsOnlyTheKnownTransitions() {
        let allowed: [Phase: Set<Phase>] = [
            .loading: [.refining, .failed, .interrupted, .cancelled],
            .refining: [.awaitingReply, .reviewing, .failed, .interrupted, .cancelled],
            .awaitingReply: [.refining, .cancelled],
            .reviewing: [.refining, .implementing, .cancelled],
            .implementing: [.finished],
            .failed: [.loading, .refining, .cancelled],
            .interrupted: [.loading, .refining, .cancelled],
            .finished: [], .cancelled: [],
        ]
        for from in Phase.allCases {
            for to in Phase.allCases {
                var refinement = RequirementRefinement(card: Self.card, account: "pessoa", wasPlanning: false)
                refinement.restore(phase: from)
                let expected = allowed[from]!.contains(to)
                #expect(refinement.move(to: to) == expected, "\(from) → \(to)")
                #expect(refinement.phase == (expected ? to : from))
            }
        }
    }

    /// Sessão com pergunta, revisão 1, ajuste e revisão 2.
    func session() -> (AgentSession, [UUID]) {
        var s = AgentSession(title: "S", project: "P", selection: selection, status: .completed)
        s.isPlanning = true
        s.refinement = RequirementRefinement(card: Self.card, account: "pessoa", wasPlanning: false)
        let first = Message(role: .user, text: "Refine")
        s.messages = [Message(role: .user, text: "Antes"), first]
        s.refinement?.startMessageID = first.id
        s.refinement?.move(to: .refining)
        s.receiveRefinementPlan(SpecificationValidatorTests.spec(), selection: selection)
        let adjust = Message(role: .user, text: "Ajuste")
        s.messages.append(adjust)
        s.refinement?.move(to: .refining)
        s.receiveRefinementPlan(SpecificationValidatorTests.spec([.goal: "Outro"]), selection: selection)
        return (s, [s.messages[0].id, first.id, adjust.id])
    }

    @Test func eachPlanIsANumberedRevision() {
        let (s, _) = session()
        #expect(s.refinement?.revisions.map(\.number) == [1, 2])
        #expect(s.refinement?.phase == .reviewing)
        #expect(s.refinement?.latestRevision?.issues == [])
        #expect(s.planProposal?.messageID == s.refinement?.latestRevision?.messageID)
        #expect(s.awaitsPlanDecision)
    }

    @Test func plainReplyIsNotARevision() {
        var (s, _) = session()
        s.refinement?.move(to: .refining)
        s.receiveRefinementPlan("Arquivadas entram?", selection: selection)
        #expect(s.refinement?.revisions.count == 2)
        #expect(s.planProposal == nil)
        #expect(!s.awaitsPlanDecision)
        #expect(s.messages.last?.text == "Arquivadas entram?")
    }

    @Test func rewindingKeepsTheRevisionsThatRemain() {
        var (s, ids) = session()
        s.rewind(toBefore: ids[2])
        #expect(s.refinement?.revisions.map(\.number) == [1])
        #expect(s.refinement?.phase == .reviewing)
        #expect(s.planProposal?.messageID == s.refinement?.latestRevision?.messageID)
        #expect(s.isPlanning)
        s.rewind(toBefore: ids[1])
        #expect(s.refinement == nil)
        #expect(!s.isPlanning)
        #expect(s.planProposal == nil)
    }

    @Test func rewindingTheImplementationReopensTheReview() {
        var (s, _) = session()
        let go = Message(role: .user, text: "Implemente")
        s.messages.append(go)
        s.isPlanning = false
        s.refinement?.move(to: .implementing)
        s.refinement?.approval = .init(revision: 2, date: .distantPast, messageID: go.id)
        s.refinement?.move(to: .finished)
        s.rewind(toBefore: go.id)
        #expect(s.refinement?.phase == .reviewing)
        #expect(s.refinement?.approval == nil)
        #expect(s.isPlanning)
    }

    @Test func oldSessionsOpenAndNewOnesRoundTrip() throws {
        let (s, _) = session()
        #expect(try JSONDecoder().decode(AgentSession.self, from: JSONEncoder().encode(s)) == s)
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as? [String: Any])
        object["refinement"] = nil
        object["referencePicks"] = nil
        let old = try JSONDecoder().decode(AgentSession.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(old.refinement == nil)
        #expect(old.referencePicks == [])
    }

    // MARK: Card

    func content(title: String = "Filtro", text: String = "Descrição", comments: Int = 0) -> RefinementCard {
        RefinementCard(reference: Self.card, title: title, text: text, criteria: nil, state: "open", type: "issue", version: "v1",
                       comments: (0..<comments).map { .init(author: "pessoa", date: Date(timeIntervalSince1970: Double($0)), text: "c\($0)") },
                       attachments: [])
    }

    @Test func readingIsLimited() {
        var big = content(text: "olá", comments: 60)
        big.attachments = (0..<25).map { .init(name: "a\($0).png", type: nil, size: nil) }
        let card = big.limited()
        #expect(card.comments.count == 50)
        #expect(card.comments.last?.text == "c59")
        #expect(card.attachments.count == 20)
        #expect(card.limits.omittedComments == 10)
        #expect(card.limits.omittedAttachments == 5)
        #expect(!card.limits.textWasCut)

        let huge = content(text: String(repeating: "é", count: 80_000), comments: 2).limited()
        #expect(huge.text.utf8.count <= RefinementCard.textLimit)
        #expect(huge.limits.textWasCut)
        #expect(huge.limits.omittedComments == 2)
        #expect(!huge.limits.notices.isEmpty)
    }

    @Test func comparesOnlyWhatMatters() {
        let before = RefinementCardSnapshot(content(comments: 1).limited())
        #expect(before.change(to: RefinementCardSnapshot(content(comments: 1).limited())) == .none)
        #expect(before.change(to: RefinementCardSnapshot(content(comments: 2).limited())) == .newComments)
        #expect(before.change(to: RefinementCardSnapshot(content(title: "Outro", comments: 2).limited())) == .material([.title]))
        #expect(before.change(to: RefinementCardSnapshot(content(text: "Outra", comments: 1).limited())) == .material([.text]))
        // Uma mudança depois do corte também conta.
        let long = String(repeating: "a", count: 200_000)
        #expect(RefinementCardSnapshot(content(text: long).limited()).change(to: RefinementCardSnapshot(content(text: long + "b").limited()))
                == .material([.text]))
    }
}
