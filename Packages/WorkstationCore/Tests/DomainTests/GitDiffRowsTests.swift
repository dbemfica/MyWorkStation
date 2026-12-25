import Foundation
import Testing
import Domain

@Suite("Git: linhas do diff e abas")
struct GitDiffRowsTests {
    private func hunk(_ body: String) throws -> GitDiff.Hunk {
        try #require(GitDiff("--- a/x\n+++ b/x\n@@ -1,9 +1,9 @@ func demo()\n" + body).hunks.first)
    }

    private func marked(_ old: String, _ new: String) -> (old: [String], new: [String]) {
        let result = GitWordDiff(old: old, new: new)
        func parts(_ text: String, _ ranges: [Range<Int>]) -> [String] { ranges.map { String(Array(text)[$0]) } }
        return (parts(old, result.old), parts(new, result.new))
    }

    @Test("remoções e adições seguidas ficam lado a lado; o que sobra fica sem par")
    func pairs() throws {
        let lines = try hunk(" a\n-b\n-c\n+B\n d\n+e\n").lines
        #expect(GitDiffRows.pairs(lines).map { [$0.old, $0.new] } == [[0, 0], [1, 3], [2, nil], [4, 4], [nil, 5]])
    }

    @Test("o aviso de arquivo sem quebra final fica do lado da linha dele e não separa o par")
    func notes() throws {
        let lines = try hunk("-a\n\\ No newline at end of file\n+b\n").lines
        #expect(GitDiffRows.pairs(lines).map { [$0.old, $0.new] } == [[0, 2], [1, nil]])
    }

    @Test("totais e trecho de contexto do cabeçalho")
    func totals() throws {
        let hunk = try hunk(" a\n-b\n+B\n+c\n")
        #expect(GitDiffRows.totals([hunk]) == GitLineTotals(added: 2, removed: 1))
        #expect(hunk.range == "@@ -1,9 +1,9 @@")
        #expect(hunk.context == "func demo()")
    }

    @Test("só as palavras trocadas são destacadas")
    func words() {
        #expect(marked("await reload()", "await reload(keeping: true)").new == ["keeping: true"])
        #expect(marked("let total = 1", "let count = 1").old == ["total"])
        #expect(marked("let total = 1", "let count = 1").new == ["count"])
        #expect(marked("ação 👩‍👩‍👧 a", "ação 👩‍👩‍👧 b").new == ["b"])
    }

    @Test("linhas sem quase nada em comum não recebem destaque; iguais também não")
    func unrelatedLines() {
        #expect(marked("import SwiftUI", "return total + 1").new.isEmpty)
        #expect(marked("mesma", "mesma").old.isEmpty)
    }

    private func change(_ path: String, _ group: GitChangeGroup = .pending) -> GitChange { GitChange(path: path, group: group, code: "M") }

    @Test("a sétima aba fecha a mais antiga; abrir de novo não duplica")
    func tabLimit() {
        var tabs = GitTabs()
        for name in ["a", "b", "c", "d", "e", "f", "a", "g"] { tabs.open(.change(change(name))) }
        #expect(tabs.items.map(\.title) == ["b", "c", "d", "e", "f", "g"])
        #expect(tabs.selected?.title == "g")
    }

    @Test("fechar a aba ativa seleciona a vizinha; fechar outra mantém a seleção")
    func closing() {
        var tabs = GitTabs()
        for name in ["a", "b", "c"] { tabs.open(.change(change(name))) }
        tabs.close(.change(change("a")))
        #expect(tabs.selected?.title == "c")
        tabs.close(.change(change("c")))
        #expect(tabs.selected?.title == "b")
        tabs.close(.change(change("b")))
        #expect(tabs.selected == nil)
    }

    @Test("a aba acompanha o arquivo quando ele é preparado e some quando a alteração acaba; commit permanece")
    func reconciling() {
        var tabs = GitTabs()
        let revision = GitRevision(commit: GitCommit(id: "abc1234567", parents: [], references: "", subject: "um"),
                                   author: "Ana", date: .distantPast, file: GitHistoryFile(path: "a", status: "M"))
        tabs.open(.revision(revision))
        tabs.open(.change(change("a")))
        tabs.open(.change(change("b")))
        tabs.reconcile(with: GitStatus(branch: "main", changes: [change("b", .staged)]))
        #expect(tabs.items == [.revision(revision), .change(change("b", .staged))])
        #expect(tabs.selected == .change(change("b", .staged)))
        tabs.reconcile(with: GitStatus(branch: "main", changes: []))
        #expect(tabs.selected == .revision(revision))
    }

    @Test("abas do mesmo arquivo preparado e pendente viram uma quando ele fica num grupo só")
    func mergingTabs() {
        var tabs = GitTabs()
        tabs.open(.change(change("a")))
        tabs.open(.change(change("a", .staged)))
        tabs.reconcile(with: GitStatus(branch: "main", changes: [change("a")]))
        #expect(tabs.items == [.change(change("a"))])
        #expect(tabs.selected == .change(change("a")))
    }

    @Test("a autoria aparece pela linha certa e some quando o texto não confere")
    func blameLookup() throws {
        let lines = try hunk(" a\n-b\n+B\n").lines
        func entry(_ number: Int, _ text: String, _ commit: String?) -> GitBlameLine {
            GitBlameLine(number: number, text: text, commit: commit, author: "Ana", date: .distantPast, summary: "um")
        }
        let disk = GitBlame(side: .new, lines: [entry(1, "a", "abc"), entry(2, "B", nil)])
        #expect(disk.origin(of: lines[0]) == .commit(entry(1, "a", "abc")))
        #expect(disk.origin(of: lines[1]) == nil)
        #expect(disk.origin(of: lines[2]) == .uncommitted)
        let head = GitBlame(side: .old, lines: [entry(1, "outra", "abc"), entry(2, "b", "abc")])
        #expect(head.origin(of: lines[0]) == nil)
        #expect(head.origin(of: lines[1]) == .commit(entry(2, "b", "abc")))
        #expect(head.origin(of: lines[2]) == .uncommitted)
    }
}
