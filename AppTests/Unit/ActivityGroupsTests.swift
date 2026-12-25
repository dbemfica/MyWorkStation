import Foundation
import Testing
import Domain

@MainActor
@Suite("Grupos de comandos e de arquivos da conversa")
struct ActivityGroupsTests {
    private func item(_ id: String, _ kind: ActivityItem.Kind = .command, state: ActivityItem.State = .completed) -> ActivityItem {
        ActivityItem(id: id, kind: kind, title: "título \(id)", state: state)
    }

    private let files = PatchFile.split("diff --git a/a.swift b/a.swift\n--- a/a.swift\n+++ b/a.swift\n@@ -1 +1 @@\n-a\n+b\n")

    @Test func fileChangesLeaveTheCommandGroup() {
        let groups = ActivityGroups(items: [item("a"), item("b", .fileChange), item("c", .reasoning)], files: [])
        #expect(groups.actions.map(\.id) == ["a", "c"])
        #expect(groups.fileChanges.map(\.id) == ["b"])
        #expect(groups.fileCount == 1)
    }

    /// A alteração concluída já aparece na lista de arquivos; a que roda ou falhou continua visível.
    @Test func completedFileChangesAreReplacedByTheFileList() {
        let groups = ActivityGroups(items: [item("a", .fileChange), item("b", .fileChange, state: .failed),
                                            item("c", .fileChange, state: .running)], files: files)
        #expect(groups.actions.isEmpty)
        #expect(groups.fileChanges.map(\.id) == ["b", "c"])
        #expect(groups.fileCount == 1)
    }

    @Test func filesWithoutActivitiesStillFormAGroup() {
        let groups = ActivityGroups(items: [item("a")], files: files)
        #expect(groups.hasFiles)
        #expect(!ActivityGroups(items: [item("a")], files: []).hasFiles)
    }

    @Test func titleIsTheRunningAction() {
        #expect(ActivityGroupPresentation.current(in: [item("a", state: .running), item("b")])?.id == "a")
    }

    @Test func titleChangesToTheNewestRunningAction() {
        #expect(ActivityGroupPresentation.current(in: [item("a", state: .running), item("b", state: .running)])?.id == "b")
    }

    @Test func titleStaysOnTheLastActionWhenAllFinish() {
        #expect(ActivityGroupPresentation.current(in: [item("a"), item("b", state: .failed)])?.id == "b")
        #expect(ActivityGroupPresentation.current(in: []) == nil)
    }
}
