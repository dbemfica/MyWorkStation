import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Aprovação do refinamento", .timeLimit(.minutes(1)))
struct RefinementApprovalTests {
    typealias Kit = RefinementFlowTests.Kit

    /// Aprova e espera a releitura do card terminar.
    func approve(_ k: Kit) async {
        let reads = k.cards.reads.count
        k.c.approveRefinement(k.id)
        await k.wait { k.cards.reads.count == reads + 1 && k.c.refinementChecks[k.id] != .reading }
    }

    @Test(arguments: PermissionMode.allCases)
    func approvalImplementsTheLatestRevision(_ mode: PermissionMode) async throws {
        let k = Kit()
        k.c.setPermissionMode(k.id, mode)
        await k.reviewing()
        await approve(k)
        await k.runtime.waitForRequests(2)
        let request = try #require(k.runtime.requests.last)
        #expect(!request.isPlanning && !request.refusesEdits)
        #expect(request.permissionMode == mode.resolved(supported: k.runtime.capabilities.permissionModes).0)
        #expect(request.text.contains(FakeRefinementCards.specification()))
        #expect(request.text.contains("exemplo/app #42"))
        #expect(request.text.contains("regras do projeto"))
        #expect(!request.text.contains("não altere arquivos"))
        #expect(k.phase == .reviewing)
        k.accept()
        await k.wait { k.phase == .implementing }
        let approval = try #require(k.refinement?.approval)
        #expect(approval.revision == 1)
        #expect(k.s.messages.contains { $0.id == approval.messageID })
        #expect(!k.s.isPlanning && !k.s.isRefining)
        k.runtime.emit(.completed)
        await k.c.waitUntilIdle(k.id)
        #expect(k.phase == .finished)
    }

    @Test func repeatedClicksStartOneTurn() async {
        let k = Kit()
        await k.reviewing()
        k.cards.isHeld = true
        for _ in 0..<3 { k.c.approveRefinement(k.id) }
        await k.wait { k.cards.reads.count == 2 }
        k.cards.isHeld = false
        await k.runtime.waitForRequests(2)
        k.c.approveRefinement(k.id)
        #expect(k.cards.reads.count == 2)
        await k.finish()
        #expect(k.runtime.requests.count == 2)
    }

    @Test func refusedImplementationWaitsForTheDecisionAgain() async {
        let k = Kit()
        await k.reviewing()
        await approve(k)
        await k.runtime.waitForRequests(2)
        k.runtime.emit(.failed(NormalizedError(code: "x", message: "recusado")))
        await k.c.waitUntilIdle(k.id)
        #expect(k.phase == .reviewing)
        #expect(k.refinement?.approval == nil)
        #expect(k.s.isPlanning)
        #expect(k.c.canApproveRefinement(k.id))
        await approve(k)
        await k.runtime.waitForRequests(3)
        await k.finish()
        #expect(k.phase == .finished)
    }

    @Test func anInvalidSpecificationCannotBeApproved() async {
        let k = Kit()
        await k.reviewing(FakeRefinementCards.specification(blocking: "- Arquivadas?"))
        #expect(!k.c.canApproveRefinement(k.id))
        k.c.approveRefinement(k.id)
        #expect(k.cards.reads.count == 1 && k.runtime.requests.count == 1)
    }

    @Test func aChangedCardBlocksAndCanBeReloaded() async throws {
        let k = Kit()
        await k.reviewing()
        k.cards.card.text = "Filtrar sessões e projetos"
        k.cards.card.title = "Filtros"
        await approve(k)
        #expect(k.runtime.requests.count == 1)
        guard case .changed(let card, let fields)? = k.c.refinementChecks[k.id] else {
            Issue.record("deveria mostrar a diferença")
            return
        }
        #expect(fields == [.title, .text])
        #expect(card.text == "Filtrar sessões e projetos")
        #expect(k.c.reloadRefinement(k.id))
        await k.runtime.waitForRequests(2)
        #expect(k.runtime.requests[1].isPlanning && k.runtime.requests[1].refusesEdits)
        #expect(k.runtime.requests[1].text.contains("Filtrar sessões e projetos"))
        #expect(k.refinement?.snapshot?.title == "Filtros")
        #expect(k.refinement?.startMessageID == k.s.messages.first { $0.role == .user }?.id)
        #expect(k.c.refinementChecks[k.id] == nil)
        await k.finish(spec: FakeRefinementCards.specification(goal: "Outro"))
        await approve(k)
        await k.runtime.waitForRequests(3)
        #expect(!k.runtime.requests[2].isPlanning)
        await k.finish()
    }

    @Test func newCommentsAskButDoNotBlock() async {
        let k = Kit()
        await k.reviewing()
        k.cards.card = FakeRefinementCards.sample(comments: 1)
        await approve(k)
        guard case .newComments? = k.c.refinementChecks[k.id] else {
            Issue.record("deveria perguntar")
            return
        }
        #expect(k.runtime.requests.count == 1)
        k.c.approveIgnoringComments(k.id)
        await k.runtime.waitForRequests(2)
        #expect(!k.runtime.requests[1].isPlanning)
        await k.finish()
    }

    @Test func anUnreadableCardBlocks() async {
        let k = Kit()
        await k.reviewing()
        k.cards.failure = .failed(NormalizedError(code: "x", message: "Sem rede."))
        await approve(k)
        #expect(k.c.refinementChecks[k.id] == .failed(NormalizedError(code: "x", message: "Sem rede.")))
        k.cards.failure = nil
        k.cards.card.limits.commentsUnavailable = true
        await approve(k)
        guard case .failed? = k.c.refinementChecks[k.id] else {
            Issue.record("sem os comentários, não dá para conferir")
            return
        }
        #expect(k.runtime.requests.count == 1)
    }

    @Test func anotherAccountCannotApprove() async {
        let k = Kit()
        await k.reviewing()
        k.account = "outra"
        #expect(k.c.refinementAccountIssue(k.id) != nil)
        #expect(!k.c.canApproveRefinement(k.id))
        k.c.approveRefinement(k.id)
        #expect(k.cards.reads.count == 1)
        k.account = "pessoa"
        #expect(k.c.refinementAccountIssue(k.id) == nil)
        // A conta troca enquanto o card é relido.
        k.cards.isHeld = true
        k.c.approveRefinement(k.id)
        await k.wait { k.cards.reads.count == 2 }
        k.account = nil
        k.cards.isHeld = false
        await k.wait { k.c.refinementChecks[k.id] != .reading }
        #expect(k.runtime.requests.count == 1)
    }

    @Test func aLateCheckDoesNotApproveACancelledRefinement() async {
        let k = Kit()
        await k.reviewing()
        k.cards.isHeld = true
        k.c.approveRefinement(k.id)
        await k.wait { k.cards.reads.count == 2 }
        k.c.cancelRefinement(k.id)
        k.cards.isHeld = false
        try? await Task.sleep(for: .milliseconds(40))
        #expect(k.runtime.requests.count == 1)
        #expect(k.phase == .cancelled)
        #expect(k.c.refinementChecks[k.id] == nil)
    }

    @Test func theBadgeAsksForTheReply() async {
        let k = Kit()
        await k.start()
        await k.finish(reply: "Arquivadas entram?")
        #expect(k.c.projection(k.id)?.badge(now: Date())?.kind == .input)
        await k.say("Não")
        await k.finish(spec: FakeRefinementCards.specification())
        #expect(k.c.projection(k.id)?.badge(now: Date())?.kind == .plan)
    }
}
