import Testing
import Domain

@Suite("Diff unificado a partir de dois textos")
struct UnifiedDiffTests {
    @Test func changedLineKeepsContextAndIsReadable() throws {
        let old = (1...9).map { "linha \($0)" }.joined(separator: "\n") + "\n"
        let new = old.replacingOccurrences(of: "linha 5\n", with: "cinco\nmeia\n")
        let patch = try #require(UnifiedDiff.patch(path: "a b.txt", old: old, new: new))
        #expect(patch == """
        diff --git a/a b.txt b/a b.txt
        @@ -2,7 +2,8 @@
         linha 2
         linha 3
         linha 4
        -linha 5
        +cinco
        +meia
         linha 6
         linha 7
         linha 8
        """)
        let file = try #require(PatchFile.split(patch).first)
        #expect((file.path, file.status, file.additions, file.deletions) == ("a b.txt", .modified, 2, 1))
    }

    @Test func distantChangesBecomeSeparateHunks() throws {
        let old = (1...30).map(String.init).joined(separator: "\n")
        let new = old.replacingOccurrences(of: "\n3\n", with: "\nx\n").replacingOccurrences(of: "\n28\n", with: "\ny\n")
        let patch = try #require(UnifiedDiff.patch(path: "n", old: old, new: new))
        #expect(patch.split(separator: "\n").filter { $0.hasPrefix("@@") } == ["@@ -1,6 +1,6 @@", "@@ -25,6 +25,6 @@"])
    }

    @Test func createdAndDeletedFiles() throws {
        let added = try #require(PatchFile.split(UnifiedDiff.patch(path: "n.txt", old: nil, new: "a\nb\n") ?? "").first)
        #expect((added.status, added.additions, added.deletions) == (.added, 2, 0))
        let deleted = try #require(PatchFile.split(UnifiedDiff.patch(path: "n.txt", old: "a\n", new: nil) ?? "").first)
        #expect((deleted.status, deleted.additions, deleted.deletions) == (.deleted, 0, 1))
    }

    @Test func equalTextsHaveNoDiff() { #expect(UnifiedDiff.patch(path: "n", old: "a", new: "a") == nil) }

    /// Arquivo inteiro reescrito: o diff continua correto sem comparar cada par de linhas.
    @Test func hugeRewriteStaysCorrect() throws {
        let old = (0..<5_000).map { "a\($0)" }.joined(separator: "\n"), new = (0..<5_000).map { "b\($0)" }.joined(separator: "\n")
        let file = try #require(PatchFile.split(UnifiedDiff.patch(path: "n", old: old, new: new) ?? "").first)
        #expect((file.additions, file.deletions) == (5_000, 5_000))
    }

    @Test func pathsInsideTheFolderAreRelative() {
        #expect(UnifiedDiff.relativePath("/p/src/a.swift", to: "/p") == "src/a.swift")
        #expect(UnifiedDiff.relativePath("/p/src/a.swift", to: "/p/") == "src/a.swift")
        #expect(UnifiedDiff.relativePath("/projeto/a", to: "/p") == "/projeto/a")
        #expect(UnifiedDiff.relativePath("/p/a", to: nil) == "/p/a")
    }
}
