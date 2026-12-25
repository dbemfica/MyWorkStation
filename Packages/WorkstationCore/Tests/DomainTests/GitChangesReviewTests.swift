import Domain
import Testing

@Suite
struct GitChangesReviewTests {
    private let staged = GitChange(path: "Sources/Example.swift", group: .staged, code: "M")
    private let pending = GitChange(path: "Sources/Example.swift", group: .pending, code: "M")
    private let hidden = GitChange(path: "README.md", group: .pending, code: "M")

    @Test func filterKeepsBothVersionsAndLimitsBatchToVisiblePaths() {
        let status = GitStatus(branch: "main", changes: [staged, pending, hidden])
        #expect(status.reviewChanges(in: .staged, matching: " EXAMPLE ") == [staged])
        #expect(status.reviewChanges(in: .pending, matching: " EXAMPLE ") == [pending])
        #expect(status.reviewChanges(in: .pending, matching: "") == [pending, hidden])
    }

    @Test func selectionMovesToOtherVersionOnlyWhenOriginalDisappears() {
        let both = GitStatus(branch: "main", changes: [staged, pending])
        #expect(both.reviewSelection(after: pending) == pending)
        let prepared = GitStatus(branch: "main", changes: [staged])
        #expect(prepared.reviewSelection(after: pending) == staged)
        #expect(prepared.reviewSelection(after: hidden) == nil)
    }

    @Test func commitRequiresMessageAndPreparedChanges() {
        let status = GitStatus(branch: "main", changes: [staged])
        #expect(status.canCommit(message: "Atualiza exemplo"))
        #expect(!status.canCommit(message: " \n "))
        #expect(!GitStatus(branch: "main", changes: [pending]).canCommit(message: "Atualiza exemplo"))
    }
}
