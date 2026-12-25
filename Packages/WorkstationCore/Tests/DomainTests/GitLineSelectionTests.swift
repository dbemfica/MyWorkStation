import Testing
import Domain

struct GitLineSelectionTests {
    @Test func partialPreparationRetainsUnselectedRemovalsAsContext() {
        let header = "diff --git a/demo b/demo\n--- a/demo\n+++ b/demo\n"
        let range = "@@ -1,3 +1,3 @@\n"
        let diff = GitDiff(header + range + " context\n-old\n+new\n tail\n")
        let result = diff.patch(forHunk: 0, selectedLines: [2], reversing: false)
        #expect(result == header + range + " context\n old\n+new\n tail\n")
    }

    @Test func reversingKeepsUnselectedAddedLinesAndTheirEndingNote() {
        let header = "diff --git a/demo b/demo\n--- a/demo\n+++ b/demo\n"
        let range = "@@ -1,2 +1,2 @@\n"
        let diff = GitDiff(header + range + " context\n-old\n+new\n\\ No newline at end of file\n")
        let result = diff.patch(forHunk: 0, selectedLines: [1], reversing: true)
        #expect(result == header + range + " context\n-old\n new\n\\ No newline at end of file\n")
    }
}
