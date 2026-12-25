import Testing
@testable import Domain

@Suite("Operações externas")
struct OperationStateTests {
    @Test func blocksDuplicateWhilePending() {
        var op = ExternalOperation(kind: "merge", target: "repo#1")
        #expect(op.begin() == true)
        #expect(op.begin() == false)
    }

    @Test func unknownResultRequiresReconcileBeforeRetry() {
        var op = ExternalOperation(kind: "send", target: "chat")
        _ = op.begin()
        op.finish(.unknown)
        #expect(op.canRetry == false)
        op.reconciled(found: false)
        #expect(op.canRetry == true)
        _ = op.begin()
        op.finish(.confirmed)
        #expect(op.state == .confirmed)
        #expect(op.begin() == false)
    }

    @Test func recoverableFailureAllowsRetry() {
        var op = ExternalOperation(kind: "send", target: "chat")
        _ = op.begin()
        op.finish(.recoverableFailure("offline"))
        #expect(op.canRetry)
    }

    @Test func reconcileFoundMarksConfirmed() {
        var op = ExternalOperation(kind: "send", target: "chat")
        _ = op.begin()
        op.finish(.unknown)
        op.reconciled(found: true)
        #expect(op.state == .confirmed)
    }
}
