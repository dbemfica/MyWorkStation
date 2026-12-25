import Testing
import Domain

@MainActor
@Suite("Arquivos informados nas ações")
struct ActivityFilesTests {
    private func change(_ id: String, _ path: String, _ line: String) -> ActivityItem {
        var item = ActivityItem(id: id, kind: .fileChange, title: path, state: .completed)
        item.replaceOutput("diff --git a/\(path) b/\(path)\n@@ -0,0 +1 @@\n+\(line)")
        return item
    }

    @Test("separa os diffs só quando algum deles muda; o último de cada arquivo vence")
    func splitsOnlyWhenAPatchChanges() {
        let files = ActivityFiles()
        var items = [change("1", "b.txt", "antes"), change("2", "a.txt", "x"), change("3", "b.txt", "depois")]
        for _ in 0..<3 { #expect(files.files(in: items).map(\.path) == ["a.txt", "b.txt"]) }
        #expect(files.files(in: items).last?.patch.hasSuffix("+depois") == true)
        // Saída de comando não interessa aqui.
        items.append(ActivityItem(id: "c", kind: .command, title: "ls", state: .running))
        _ = files.files(in: items)
        #expect(files.splits == 1)
        items.append(change("4", "c.txt", "y"))
        #expect(files.files(in: items).count == 3)
        #expect(files.splits == 2)
    }
}
