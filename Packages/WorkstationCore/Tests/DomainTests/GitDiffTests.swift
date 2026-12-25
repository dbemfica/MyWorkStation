import Testing
import Domain

struct GitDiffTests {
    @Test func binaryDiffHasNoTextHunks() {
        let diff = GitDiff("diff --git a/demo b/demo\nBinary files a/demo and b/demo differ\n")
        #expect(diff.isBinary)
        #expect(diff.hunks.isEmpty)
    }

    @Test func patchForOneHunkKeepsFileHeaderAndOmitsOtherHunks() {
        let header = "diff --git a/demo b/demo\n--- a/demo\n+++ b/demo\n"
        let first = "@@ -1 +1 @@\n-old\n+new\n"
        let second = "@@ -10 +10 @@\n-before\n+after\n"
        let diff = GitDiff(header + first + second)
        #expect(diff.patch(forHunk: 1) == header + second)
        #expect(diff.patch(forHunk: 2) == nil)
    }

    @Test func unifiedHunkTracksEachSideIndependently() throws {
        let patch = """
        diff --git a/demo b/demo
        @@ -8,3 +12,4 @@
         same
        -old
        +new
        +another
         tail
        \\ No newline at end of file
        """
        let hunk = try #require(GitDiff(patch).hunks.first)
        #expect(hunk.lines.map(\.oldNumber) == [8, 9, nil, nil, 10, nil])
        #expect(hunk.lines.map(\.newNumber) == [12, nil, 13, 14, 15, nil])
        #expect(hunk.lines.map(\.kind) == [.context, .removed, .added, .added, .context, .note])
    }
}
