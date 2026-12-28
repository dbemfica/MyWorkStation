import Testing
import Domain

@Suite("Git: edição do lado novo do diff")
struct GitDiffEditTests {
    private func hunks(_ body: String) -> [GitDiff.Hunk] { GitDiff("--- a/x\n+++ b/x\n" + body).hunks }

    /// Arquivo em disco: "um", "novo", "dois", "três".
    private var single: [GitDiff.Hunk] { hunks("@@ -1,3 +1,4 @@\n um\n+novo\n dois\n três\n") }

    @Test("o texto editável reúne contexto e adições, sem o retorno de carro")
    func text() {
        #expect(single[0].newText == "um\nnovo\ndois\ntrês")
        #expect(hunks("@@ -1,2 +1,2 @@\n a\r\n-b\r\n+c\r\n")[0].newText == "a\nc")
    }

    @Test("apagar, inserir e trocar linhas", arguments: [
        ("um\ndois\ntrês", "um\ndois\ntrês\n"), ("um\nnovo\nmais\ndois\ntrês", "um\nnovo\nmais\ndois\ntrês\n"),
        ("um\noutro\ndois\ntrês", "um\noutro\ndois\ntrês\n"), ("", ""),
    ])
    func edits(text: String, expected: String) {
        #expect(GitDiffEdit.apply([0: text], hunks: single, to: "um\nnovo\ndois\ntrês\n") == expected)
    }

    @Test("vários blocos são gravados juntos, sem deslocar um ao outro")
    func severalHunks() {
        let both = hunks("@@ -1,2 +1,3 @@\n 1\n+x\n 2\n@@ -5,2 +6,3 @@\n 5\n+y\n 6\n")
        #expect(GitDiffEdit.apply([0: "1\n2", 1: "5\ny\nz\n6"], hunks: both, to: "1\nx\n2\n3\n4\n5\ny\n6\n") == "1\n2\n3\n4\n5\ny\nz\n6\n")
    }

    @Test("bloco sem linhas novas recebe texto depois da linha indicada")
    func insertionOnly() {
        let removal = hunks("@@ -2,1 +1,0 @@\n-b\n")
        #expect(GitDiffEdit.apply([0: "B"], hunks: removal, to: "a\nc\n") == "a\nB\nc\n")
    }

    @Test("CRLF é mantido, também nas linhas digitadas e quando o diff vem sem ele")
    func carriageReturns() {
        for body in ["@@ -1,2 +1,3 @@\n a\r\n+b\r\n c\r\n", "@@ -1,2 +1,3 @@\n a\n+b\n c\n"] {
            #expect(GitDiffEdit.apply([0: "a\nnova\nc"], hunks: hunks(body), to: "a\r\nb\r\nc\r\n") == "a\r\nnova\r\nc\r\n")
        }
    }

    @Test("arquivo sem quebra final continua sem ela")
    func missingFinalNewline() {
        let end = hunks("@@ -1,1 +1,2 @@\n a\n+b\n\\ No newline at end of file\n")
        #expect(GitDiffEdit.apply([0: "a"], hunks: end, to: "a\r\nb") == "a")
        #expect(GitDiffEdit.apply([0: "a\nb\nc"], hunks: end, to: "a\nb") == "a\nb\nc")
    }

    @Test("trecho que mudou no disco não é gravado", arguments: ["um\noutro\ndois\ntrês\n", "um\nnovo\n", "zero\num\nnovo\ndois\ntrês\n"])
    func stale(disk: String) {
        #expect(GitDiffEdit.apply([0: "um"], hunks: single, to: disk) == nil)
    }

    @Test("as linhas são recalculadas durante a edição e os números acompanham")
    func editedLines() {
        let hunk = hunks("@@ -10,3 +20,4 @@\n um\n-velho\n+novo\n+extra\n dois\n")[0]
        func shown(_ text: String) -> [String] {
            GitDiffEdit.lines(of: hunk, editedTo: text).map {
                ($0.kind == .added ? "+" : $0.kind == .removed ? "-" : " ") + $0.text + " \($0.oldNumber ?? 0) \($0.newNumber ?? 0)"
            }
        }
        #expect(shown(hunk.newText) == [" um 10 20", "-velho 11 0", "+novo 0 21", "+extra 0 22", " dois 12 23"])
        #expect(shown("um\nvelho\ndois") == [" um 10 20", " velho 11 21", " dois 12 22"])
        #expect(shown("um\ndois") == [" um 10 20", "-velho 11 0", " dois 12 21"])
        #expect(shown("") == ["-um 10 0", "-velho 11 0", "-dois 12 0"])
    }

    @Test("bloco com separadores que o editor quebraria, ou longo demais, não é editável")
    func editable() {
        #expect(single[0].isEditable)
        #expect(!hunks("@@ -1,1 +1,1 @@\n-a\n+a\rb\n")[0].isEditable)
        let long = String(repeating: "+a\n", count: GitDiffEdit.maximumLines + 1)
        #expect(!hunks("@@ -0,0 +1,\(GitDiffEdit.maximumLines + 1) @@\n" + long)[0].isEditable)
    }

    @Test("o limite de abas não fecha uma aba com edição")
    func tabLimit() {
        func item(_ name: String) -> GitTabs.Item { .change(GitChange(path: name, group: .pending, code: "M")) }
        var tabs = GitTabs()
        for name in ["a", "b", "c", "d", "e", "f"] { tabs.open(item(name)) }
        tabs.open(item("g"), keeping: [item("a").id])
        #expect(tabs.items.map(\.title) == ["a", "c", "d", "e", "f", "g"])
        tabs.open(item("h"), keeping: Set(tabs.items.map(\.id)))
        #expect(tabs.items.count == 7)
    }
}
