import Foundation
import Testing
import Domain
import Application

@MainActor
@Suite("Grupo de subagentes da conversa")
struct SubagentGroupTests {
    private func subagent(_ id: String, _ status: SessionStatus = .completed) -> ConversationTurn.Subagent {
        ConversationTurn.Subagent(info: SubagentInfo(id: id, title: "Tarefa \(id)", status: status), startedAt: nil, completedAt: nil)
    }

    private func item(_ id: String, _ kind: ActivityItem.Kind = .command, by subagent: String? = nil) -> ActivityItem {
        var item = ActivityItem(id: id, kind: kind, title: id, state: .completed)
        item.subagentID = subagent
        return item
    }

    @Test func subagentActionsLeaveTheCommandGroupAndFilesStayTogether() {
        let groups = ActivityGroups(items: [item("1"), item("2", by: "a"), item("3", .fileChange, by: "a"), item("4", by: "b")],
                                    files: [], subagents: [subagent("a"), subagent("b")])
        #expect(groups.actions.map(\.id) == ["1"])
        #expect(groups.subagents.map { $0.items.map(\.id) } == [["2"], ["4"]])
        #expect(groups.fileChanges.map(\.id) == ["3"])
    }

    /// Sem o registro do subagente, a ação continua visível no grupo de comandos.
    @Test func actionsOfUnknownSubagentsStayVisible() {
        #expect(ActivityGroups(items: [item("1", by: "x")], files: [], subagents: []).actions.map(\.id) == ["1"])
    }

    @Test func headerCountsRunningAndFailed() {
        func title(_ statuses: SessionStatus...) -> String {
            SubagentGroupPresentation.title(statuses.enumerated().map { subagent("\($0.offset)", $0.element) })
        }
        #expect(title(.running) == "1 subagente · em andamento")
        #expect(title(.completed, .running, .running) == "3 subagentes · 2 em andamento")
        #expect(title(.completed) == "1 subagente")
        #expect(title(.completed, .failed) == "2 subagentes · 1 falhou")
        #expect(title(.failed, .failed) == "2 subagentes · 2 falharam")
        #expect(title(.paused, .completed) == "2 subagentes · 1 interrompido")
        #expect(SubagentGroupPresentation.header([subagent("a", .running)]).isRunning)
        #expect(!SubagentGroupPresentation.header([subagent("a", .failed)]).isRunning)
    }

    @Test func rowDetailOmitsWhatIsUnknown() {
        let start = Date(timeIntervalSince1970: 0)
        let timed = ConversationTurn.Subagent(info: SubagentInfo(id: "a", title: "A", status: .completed), startedAt: start,
                                              completedAt: start.addingTimeInterval(19))
        #expect(SubagentGroupPresentation.detail(timed, actions: 3) == "3 ações · 19,0 s")
        #expect(SubagentGroupPresentation.detail(timed, actions: 0) == "19,0 s")
        #expect(SubagentGroupPresentation.detail(subagent("b", .running), actions: 1) == "1 ação")
        #expect(SubagentGroupPresentation.detail(subagent("b", .running), actions: 0) == "")
    }
}
