import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Trechos do turno em ordem cronológica")
struct TurnSegmentsTests {
    private let run = RunID("turno")
    private let selection = AgentSelection(providerID: ConnectorID("agente-sintetico"), modelID: "m")
    private let start = Date(timeIntervalSince1970: 1000)

    private func session(_ texts: [String]) -> AgentSession {
        var s = AgentSession(title: "Teste", project: "Exemplo", selection: selection)
        var prompt = Message(role: .user, text: "Pedido", runID: run)
        prompt.turnTiming = TurnTiming(startedAt: start)
        prompt.createdAt = start
        s.messages = [prompt]
        for (index, text) in texts.enumerated() { s.messages.append(message(text, at: Double(index + 1) * 10)) }
        return s
    }

    private func message(_ text: String, role: Message.Role = .agent, at seconds: Double) -> Message {
        var message = Message(role: role, text: text, selection: selection, runID: run)
        message.createdAt = start.addingTimeInterval(seconds)
        return message
    }

    private func action(_ id: String, _ kind: ActivityItem.Kind = .command, after message: UUID?, at seconds: Double = 0,
                        by subagent: String? = nil) -> ActivityItem {
        var item = ActivityItem(id: id, runID: run, kind: kind, title: id, state: .completed,
                                startedAt: start.addingTimeInterval(seconds), afterMessageID: message)
        item.subagentID = subagent
        return item
    }

    private func turn(_ session: AgentSession, hideActivity: Bool = false) throws -> ConversationTurn {
        try #require(ConversationTurn.blocks(in: session, hideActivity: hideActivity)
            .compactMap { if case .turn(let turn) = $0 { turn } else { nil } }.first)
    }

    @Test("cada texto fica com as ações que vieram depois dele, ao vivo e depois de salvar")
    func actionsFollowTheTextThatPrecededThem() async throws {
        let runtime = FakeAgentRuntime(providerID: selection.providerID)
        let sessions = SessionsController(runtimeResolver: { _ in runtime })
        let id = sessions.createSession(project: "Exemplo")
        sessions.setSelection(id, selection)
        sessions.updateDraft(id, "Corrija")
        #expect(sessions.send(id))
        await runtime.waitForRequests(1)
        func act(_ id: String, _ kind: ActivityItem.Kind) {
            runtime.emit(.activityStarted(ActivityItem(id: id, kind: kind, title: id)))
            runtime.emit(.activityCompleted(ActivityUpdate(id: id, state: .completed)))
        }
        runtime.emit(.accepted(runID: run, providerSessionRef: nil))
        runtime.emit(.textDelta("Vou verificar."))
        act("c1", .command); act("c2", .command)
        runtime.emit(.textDelta("Encontrei os arquivos."))
        act("f1", .fileChange); act("f2", .fileChange)
        act("c3", .command); act("c4", .command); act("c5", .command)
        runtime.emit(.textDelta("Pronto."))
        runtime.emit(.completed)
        await sessions.waitUntilIdle(id)

        let live = try #require(sessions.session(id))
        let restored = try JSONDecoder().decode(AgentSession.self, from: JSONEncoder().encode(live))
        for session in [live, restored] {
            let segments = try turn(session).segments
            #expect(segments.map { $0.message?.text } == ["Vou verificar.", "Encontrei os arquivos.", "Pronto."])
            #expect(segments.map { $0.activities.map(\.id) } == [["c1", "c2"], ["f1", "f2", "c3", "c4", "c5"], []])
        }
    }

    @Test("ação sem texto antes, sem âncora ou com âncora perdida abre o turno")
    func unanchoredActionsOpenTheTurn() throws {
        var s = session(["Texto"])
        s.activities = [action("pedido", after: s.messages[0].id), action("sem", after: nil), action("perdida", after: UUID()),
                        action("depois", after: s.messages[1].id)]
        let segments = try turn(s).segments
        #expect(segments.map { $0.message?.text } == [nil, "Texto"])
        #expect(segments.map { Set($0.activities.map(\.id)) } == [["pedido", "sem", "perdida"], ["depois"]])
        #expect(Set(segments.map(\.id)).count == 2)
    }

    @Test("o subagente fica onde foi chamado, com as ações dele; as alterações de arquivo seguem a própria ordem")
    func subagentsStayWhereTheyWereCalled() throws {
        var s = session(["Um", "Dois"])
        s.activeRunID = run
        s.trackSubagent(SubagentInfo(id: "a", title: "A", status: .running), at: start.addingTimeInterval(15))
        s.activities = [action("sub", after: s.messages[2].id, at: 25, by: "a"),
                        action("arquivo", .fileChange, after: s.messages[2].id, at: 26, by: "a")]
        let segments = try turn(s).segments
        #expect(segments.map { $0.subagents.map(\.id) } == [["a"], []])
        #expect(segments.map { $0.activities.map(\.id) } == [["sub"], ["arquivo"]])
    }

    @Test("sem horário, o subagente segue a âncora da primeira ação")
    func subagentWithoutTimeFollowsItsFirstAction() throws {
        var s = session(["Um", "Dois"])
        s.subagents = [SubagentInfo(id: "a", title: "A", status: .completed)]
        s.activities = [action("sub", after: s.messages[2].id, at: 25, by: "a")]
        #expect(try turn(s).segments.map { $0.subagents.map(\.id) } == [[], ["a"]])
    }

    @Test("depois de uma orientação, as ações ficam abaixo das respostas e o total fecha o turno")
    func steeringKeepsTheOrder() throws {
        var s = session(["Um"])
        s.messages += [message("Ajuste", role: .user, at: 20), message("Dois", at: 30)]
        s.activities = [action("1", after: s.messages[1].id, at: 11), action("2", after: s.messages[2].id, at: 21),
                        action("3", after: s.messages[3].id, at: 31)]
        s.messages.append(Message(role: .user, text: "Outro pedido"))
        func names(_ blocks: [ConversationTurn.Block]) -> [String] {
            blocks.map { block in
                switch block {
                case .message(let message): message.text
                case .turn(let turn): "turno " + turn.segments.flatMap(\.activities).map(\.id).joined()
                case .segment(let segment): "trecho " + segment.activities.map(\.id).joined()
                case .turnFiles: "total"
                case .activities: "avulsas"
                }
            }
        }
        let blocks = ConversationTurn.blocks(in: s, hideActivity: false)
        #expect(names(blocks) == ["Pedido", "turno 1", "Ajuste", "trecho 2", "Dois", "trecho 3", "total", "Outro pedido"])
        #expect(Set(blocks.map(\.id)).count == blocks.count)
        #expect(try turn(s).activities.map(\.id) == ["1", "2", "3"])
        #expect(try turn(s).continues)
        #expect(names(ConversationTurn.blocks(in: s, hideActivity: true)) == ["Pedido", "turno ", "Ajuste", "Dois", "Outro pedido"])
    }

    @Test("texto que chega não remonta os trechos")
    func streamingTextKeepsTheStructure() throws {
        var s = session(["Um", "Dois"])
        s.status = .running
        s.activeRunID = run
        s.messages[2].state = .streaming
        s.activities = [action("1", after: s.messages[1].id, at: 11)]
        let controller = SessionsController(runtimeResolver: { _ in nil })
        controller.restore(sessions: [s], selected: s.id, favorites: [])
        let timeline = try #require(controller.projection(s.id)?.timeline)
        let rebuilds = timeline.rebuilds
        let message = s.messages[2].id
        for _ in 0..<10 { controller.mutate(s.id, .stream(message: message, activities: [])) { $0.messages[2].text += " mais" } }
        #expect(timeline.message(message)?.message.text.hasSuffix("mais") == true)
        #expect(timeline.rebuilds == rebuilds)
    }
}
