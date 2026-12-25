@testable import Application
import Domain
import Foundation
import Testing

@MainActor
@Suite("Ordem dos grupos e total do turno")
struct ActivityOrderTests {
    private let run = RunID("turno")
    private let start = Date(timeIntervalSince1970: 1000)

    private func item(_ id: String, _ kind: ActivityItem.Kind, at seconds: Double, after message: UUID? = nil) -> ActivityItem {
        ActivityItem(id: id, runID: run, kind: kind, title: id, state: .completed, startedAt: start.addingTimeInterval(seconds),
                     afterMessageID: message)
    }

    @Test("um grupo por tipo, na ordem em que cada tipo apareceu primeiro")
    func groupsFollowTheFirstItemOfEachKind() {
        let command = item("c", .command, at: 2), late = item("c2", .command, at: 9)
        let change = item("f", .fileChange, at: 1), other = item("f2", .fileChange, at: 5)
        #expect(ActivityGroups(items: [change, command, other, late], files: []).order == [.files, .actions])
        #expect(ActivityGroups(items: [command, other, late], files: []).order == [.actions, .files])
        let subagent = ConversationTurn.Subagent(info: SubagentInfo(id: "a", title: "A", status: .completed),
                                                 startedAt: start.addingTimeInterval(3), completedAt: nil)
        #expect(ActivityGroups(items: [command, other], files: [], subagents: [subagent]).order == [.actions, .subagents, .files])
        #expect(ActivityGroups(items: [], files: []).order.isEmpty)
    }

    private func turn(changesIn segments: Int, running: Bool = false) throws -> ConversationTurn {
        var s = AgentSession(title: "Teste", project: "Exemplo", selection: AgentSelection(providerID: ConnectorID("x"), modelID: "m"),
                             status: running ? .running : .completed)
        var prompt = Message(role: .user, text: "Pedido", runID: run)
        prompt.turnTiming = TurnTiming(startedAt: start)
        if running { s.activeRunID = run } else { prompt.turnTiming?.finish(.completed, at: start) }
        s.messages = [prompt] + (0..<2).map { Message(role: .agent, text: "Texto \($0)", runID: run) }
        s.activities = (0..<segments).map { item("f\($0)", .fileChange, at: Double($0), after: s.messages[$0 + 1].id) }
        return try #require(ConversationTurn.blocks(in: s, hideActivity: false)
            .compactMap { if case .turn(let turn) = $0 { turn } else { nil } }.first)
    }

    @Test("o total vem do ponto de restauração; sem ele, só quando há alterações em mais de um trecho")
    func totalAppearsOnlyWhenItAddsSomething() throws {
        func file(_ name: String) -> [PatchFile] { PatchFile.split("diff --git a/\(name) b/\(name)\n@@ -0,0 +1 @@\n+x") }
        func total(_ turn: ConversationTurn, _ checkpoint: [PatchFile]) -> [String] {
            TurnFilesPresentation.files(of: turn, checkpoint: checkpoint) { file("informado") }.map(\.path)
        }
        #expect(total(try turn(changesIn: 0), file("gerado")) == ["gerado"])
        #expect(total(try turn(changesIn: 1), []) == [])
        #expect(total(try turn(changesIn: 2), []) == ["informado"])
        #expect(total(try turn(changesIn: 2, running: true), []) == [])
    }
}
