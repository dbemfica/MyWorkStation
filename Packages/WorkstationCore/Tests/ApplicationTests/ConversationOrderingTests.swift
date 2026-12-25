import Foundation
import Testing
import Domain
@testable import Application

@Suite("Ordem e relógio da conversa")
struct ConversationOrderingTests {
    @Test func steeringRemainsBeforeTheResponseItCaused() throws {
        let run = RunID("execucao")
        let selection = AgentSelection(providerID: ConnectorID("simulado"), modelID: "teste")
        var session = AgentSession(title: "Teste", project: "Teste", selection: selection)
        var prompt = Message(role: .user, text: "Execute a tarefa", selection: selection, runID: run)
        prompt.turnTiming = TurnTiming(startedAt: Date(timeIntervalSince1970: 10))
        prompt.turnTiming?.finish(.completed, at: Date(timeIntervalSince1970: 25))
        session.messages = [prompt,
                            Message(role: .agent, text: "Iniciei", selection: selection, runID: run),
                            Message(role: .user, text: "Ajuste o resultado", selection: selection, runID: run),
                            Message(role: .agent, text: "Ajustado", selection: selection, runID: run)]
        session.activities = [
            ActivityItem(id: "acao-1", runID: run, kind: .command, title: "exemplo", afterMessageID: prompt.id),
            ActivityItem(id: "acao-2", runID: run, kind: .toolCall, title: "outro exemplo",
                         afterMessageID: session.messages[2].id)
        ]

        let blocks = ConversationTurn.blocks(in: session, hideActivity: false)
        let texts = blocks.flatMap { block -> [String] in
            switch block {
            case .message(let message): [message.text]
            case .turn(let turn): turn.messages.map(\.text)
            case .activities, .segment, .turnFiles: []
            }
        }
        #expect(texts == ["Execute a tarefa", "Iniciei", "Ajuste o resultado", "Ajustado"])
        let turns = blocks.compactMap { if case .turn(let turn) = $0 { turn } else { nil } }
        #expect(turns.count == 1)
        #expect(turns.first?.activities.map(\.id) == ["acao-1", "acao-2"])
    }

    @Test func activeTimeAdvancesAndUsesTheOriginalProvider() throws {
        let selection = AgentSelection(providerID: ConnectorID("original"), modelID: "teste")
        var session = AgentSession(title: "Teste", project: "Teste", selection: selection, status: .running)
        let start = Date(timeIntervalSince1970: 1000)
        session.runStartedAt = start
        var prompt = Message(role: .user, text: "Execute a tarefa", selection: selection)
        prompt.turnTiming = TurnTiming(startedAt: start)
        session.messages = [prompt]
        session.selection = AgentSelection(providerID: ConnectorID("novo"), modelID: "teste")

        guard case .turn(let turn) = ConversationTurn.blocks(in: session, hideActivity: false).last else {
            Issue.record("O turno deve aparecer antes de o provedor aceitar o pedido.")
            return
        }
        #expect(turn.status == .working)
        #expect(turn.providerID == selection.providerID)
        #expect(turn.duration(at: start.addingTimeInterval(12)) == 12)
        #expect(turn.duration(at: start.addingTimeInterval(21)) == 21)
    }
}
