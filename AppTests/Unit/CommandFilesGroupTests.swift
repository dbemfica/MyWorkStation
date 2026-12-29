import Foundation
import Testing
import Domain

/// A ação criada depois de um comando que alterou arquivos usa o mesmo grupo das edições informadas pelo agente.
@MainActor
@Suite("Grupo de arquivos alterados por comando")
struct CommandFilesGroupTests {
    @Test func theCommandStaysAndItsFilesFollow() {
        let start = Date(timeIntervalSince1970: 1_000)
        let command = ActivityItem(id: "c1", kind: .command, title: "perl", state: .completed, startedAt: start)
        let patch = ["a", "b"].map { "diff --git a/\($0).cs b/\($0).cs\n--- a/\($0).cs\n+++ b/\($0).cs\n@@ -1 +1 @@\n-a\n+b\n" }.joined()
        let change = ActivityItem(id: "arquivos-c1", kind: .fileChange, title: "Arquivos alterados", output: patch, state: .completed,
                                  startedAt: start.addingTimeInterval(1))
        let items = [command, change]
        let groups = ActivityGroups(items: items, files: ActivityFiles().files(in: items))
        #expect(groups.order == [.actions, .files])
        #expect(groups.actions.map(\.id) == ["c1"])
        #expect(groups.files.map(\.path) == ["a.cs", "b.cs"])
        #expect(groups.fileChanges.isEmpty)
        #expect(groups.fileCount == 2)
    }
}
