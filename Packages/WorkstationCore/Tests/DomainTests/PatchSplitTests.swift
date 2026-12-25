import Testing
@testable import Domain

@Suite("Separação de um patch por arquivo")
struct PatchSplitTests {
    @Test("cada arquivo guarda o seu trecho exato do patch", arguments: ["", "\n", "\n\\ No newline at end of file"])
    func keepsTheExactText(end: String) {
        let parts = [
            "diff --git a/a b.txt b/a b.txt\nindex 1..2 100644\n--- a/a b.txt\n+++ b/a b.txt\n@@ -1,2 +1,2 @@\n-velho\n+novo 🙂\n igual\n@@ -9 +9 @@\n--- não é cabeçalho\n+++ também não",
            "diff --git a/novo.txt b/novo.txt\nnew file mode 100644\n--- /dev/null\n+++ b/novo.txt\n@@ -0,0 +1,2 @@\n+a\n+\n",
            "diff --git a/x/velho.txt b/y/novo nome.txt\nsimilarity index 100%\nrename from x/velho.txt\nrename to y/novo nome.txt",
            "diff --git a/foi.txt b/foi.txt\ndeleted file mode 100644\n--- a/foi.txt\n+++ /dev/null\n@@ -1 +0,0 @@\n-a",
            "diff --git a/i.png b/i.png\nBinary files a/i.png and b/i.png differ" + end,
        ]
        let files = PatchFile.split("aviso antes do diff\n" + parts.joined(separator: "\n"))
        #expect(files.map(\.patch) == parts)
        #expect(files.map(\.path) == ["a b.txt", "novo.txt", "y/novo nome.txt", "foi.txt", "i.png"])
        #expect(files.map(\.status) == [.modified, .added, .renamed, .deleted, .modified])
        #expect(files.map(\.additions) == [2, 2, 0, 0, 0])
        #expect(files.map(\.deletions) == [2, 0, 0, 1, 0])
        #expect(files[2].oldPath == "x/velho.txt")
        #expect(files[4].isBinary)
        #expect(PatchFile.split("").isEmpty)
        #expect(PatchFile.split("sem diff").isEmpty)
    }
}
