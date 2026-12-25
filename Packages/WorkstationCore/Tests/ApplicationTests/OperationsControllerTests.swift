import Foundation
import Testing
import Domain
@testable import Application

@Suite("Operações externas com confirmação")
@MainActor
struct OperationsControllerTests {
    final class Calls { var count = 0 }

    @Test func requiresConfirmationShowingTarget() async {
        let ops = OperationsController()
        let calls = Calls()
        ops.request(OperationRequest(kind: "merge", title: "Mesclar PR #12", target: "o/r#12", account: "pessoa",
                                     detail: "Squash em main") { calls.count += 1; return .confirmed })
        #expect(ops.awaitingConfirmation?.target == "o/r#12")
        #expect(ops.awaitingConfirmation?.account == "pessoa")
        #expect(calls.count == 0)
        await ops.confirm()
        #expect(calls.count == 1)
        #expect(ops.awaitingConfirmation == nil)
        #expect(ops.state(for: "merge", target: "o/r#12") == .confirmed)
    }

    @Test func cancelDoesNothing() async {
        let ops = OperationsController()
        let calls = Calls()
        ops.request(OperationRequest(kind: "close", title: "Fechar", target: "x") { calls.count += 1; return .confirmed })
        ops.dismiss()
        #expect(calls.count == 0)
        #expect(ops.state(for: "close", target: "x") == nil)
    }

    @Test func duplicateWhilePendingIsBlocked() async {
        let ops = OperationsController()
        let calls = Calls()
        let gate = AsyncStream<Void>.makeStream()
        ops.request(OperationRequest(kind: "run", title: "Disparar", target: "w1") {
            calls.count += 1
            for await _ in gate.stream { break }
            return .confirmed
        })
        let first = Task { await ops.confirm() }
        for _ in 0..<50 where ops.state(for: "run", target: "w1") != .pending { await Task.yield() }
        #expect(!ops.request(OperationRequest(kind: "run", title: "Disparar", target: "w1") { calls.count += 1; return .confirmed }))
        gate.continuation.yield()
        await first.value
        #expect(calls.count == 1)
    }

    @Test func unknownResultRequiresReconcileBeforeRetry() async {
        let ops = OperationsController()
        let calls = Calls()
        var found = false
        let request = OperationRequest(kind: "create", title: "Criar PR", target: "o/r:feature",
                                       reconcile: { found }) { calls.count += 1; return .unknown }
        ops.request(request)
        await ops.confirm()
        #expect(ops.state(for: "create", target: "o/r:feature") == .unknown)
        #expect(!ops.request(request))
        await ops.reconcile(kind: "create", target: "o/r:feature")
        #expect(ops.state(for: "create", target: "o/r:feature") == .recoverableFailure("Não confirmado no serviço"))
        #expect(ops.request(request))
        found = true
        _ = found
    }

    @Test func recoverableFailureAllowsRetryAndReportsMessage() async {
        let ops = OperationsController()
        ops.request(OperationRequest(kind: "k", title: "t", target: "x") { .recoverableFailure("Sem permissão") })
        await ops.confirm()
        #expect(ops.lastMessage == "Sem permissão")
        #expect(ops.request(OperationRequest(kind: "k", title: "t", target: "x") { .confirmed }))
    }
}

@Suite("Entrada agregada")
struct InboxAggregatorTests {
    @Test func mergesSourcesDeduplicatesAndSortsNewestFirst() {
        let gh = ConnectorID("github")
        let a = InboxItem(id: "github:issue:o/r#1", source: gh, kind: .assignment, title: "A", detail: "", date: Date(timeIntervalSince1970: 10))
        let b = InboxItem(id: "github:pr:o/r#2", source: gh, kind: .reviewRequest, title: "B", detail: "", date: Date(timeIntervalSince1970: 20))
        let merged = InboxAggregator.merge([[a, b], [a]], read: ["github:issue:o/r#1"])
        #expect(merged.map(\.item.id) == ["github:pr:o/r#2", "github:issue:o/r#1"])
        #expect(merged.map(\.isUnread) == [true, false])
        #expect(InboxAggregator.filter(merged, .assignments).map(\.item.id) == ["github:issue:o/r#1"])
        #expect(InboxAggregator.filter(merged, .unread).count == 1)
        #expect(InboxAggregator.unreadCount(merged, source: gh) == 1)
    }
}
