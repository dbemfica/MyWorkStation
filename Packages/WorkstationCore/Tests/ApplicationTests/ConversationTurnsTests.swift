import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@Suite("Turnos da conversa")
struct ConversationTurnsTests {
    @MainActor
    @Test(arguments: [ConversationTurn.Status.completed, .failed, .interrupted])
    func groupsActivitiesAndPersistsOutcome(_ outcome: ConversationTurn.Status) async throws {
        let provider = ConnectorID("agente-sintetico")
        let runtime = FakeAgentRuntime(providerID: provider)
        let sessions = SessionsController(runtimeResolver: { _ in runtime })
        let id = sessions.createSession(project: "Teste")
        sessions.setSelection(id, AgentSelection(providerID: provider, modelID: "teste"))
        sessions.updateDraft(id, "Verifique o exemplo")
        #expect(sessions.send(id))
        await runtime.waitForRequests(1)
        runtime.emit(.accepted(runID: RunID("turno-1"), providerSessionRef: "sessao-1"))
        runtime.emit(.textDelta("Vou verificar."))
        runtime.emit(.activityStarted(ActivityItem(id: "1", kind: .command, title: "comando sintético")))
        runtime.emit(.activityUpdated(ActivityUpdate(id: "1", outputDelta: "saída parcial")))
        runtime.emit(.textDelta("Verificado."))
        runtime.emit(.activityStarted(ActivityItem(id: "2", kind: .toolCall, title: "ferramenta sintética")))
        switch outcome {
        case .completed: runtime.emit(.completed)
        case .failed: runtime.emit(.failed(NormalizedError(code: "teste", message: "Falha sintética")))
        case .interrupted: runtime.emit(.cancelled)
        case .working: Issue.record("Estado não terminal")
        }
        await sessions.waitUntilIdle(id)
        let session = try #require(sessions.session(id))
        let restored = try JSONDecoder().decode(AgentSession.self, from: JSONEncoder().encode(session))
        let blocks = ConversationTurn.blocks(in: restored, hideActivity: false)
        let turns = blocks.compactMap { if case .turn(let turn) = $0 { turn } else { nil } }
        let turn = try #require(turns.first)
        #expect(turns.count == 1)
        #expect(turn.providerID == provider)
        #expect(turn.status == outcome)
        #expect(turn.messages.map(\.text) == ["Vou verificar.", "Verificado."])
        #expect(turn.activities.map(\.id) == ["1", "2"])
        #expect(turn.activities.first?.output == "saída parcial")
        let duration = try #require(turn.duration(at: Date()))
        #expect(duration >= 0)
        #expect(turn.duration(at: Date().addingTimeInterval(60)) == duration)
        let hidden = ConversationTurn.blocks(in: restored, hideActivity: true)
        #expect(hidden.allSatisfy { block in
            if case .turn(let turn) = block { return turn.activities.isEmpty }
            return true
        })
    }

    @Test func historicalActivityKeepsItsTimelineAnchorAndTextHasNoDuration() throws {
        let provider = ConnectorID("agente-antigo")
        let selection = AgentSelection(providerID: provider, modelID: "teste")
        var session = AgentSession(title: "Histórico", project: "Teste", selection: selection)
        session.messages = [Message(role: .user, text: "Pergunta"),
                            Message(role: .agent, text: "Primeiro parágrafo.\n\nSegundo parágrafo.", selection: selection)]
        session.startActivity(ActivityItem(id: "legado", kind: .command, title: "exemplo", state: .completed))
        session.selection = AgentSelection(providerID: ConnectorID("outro"), modelID: "novo")
        let blocks = ConversationTurn.blocks(in: session, hideActivity: false)
        #expect(blocks.count == 3)
        guard case .turn(let turn) = blocks.dropFirst().first,
              case .activities(_, let items) = blocks.last else {
            Issue.record("O histórico deve preservar a posição das atividades sem RunID.")
            return
        }
        #expect(turn.providerID == provider)
        #expect(turn.duration(at: Date()) == nil)
        #expect(turn.activities.isEmpty)
        #expect(items.map(\.id) == ["legado"])
    }

    /// A imagem é resultado do turno: aparece mesmo com as chamadas de ferramenta ocultas.
    @Test(arguments: [false, true])
    func generatedImagesBelongToTheTurn(hideActivity: Bool) throws {
        let run = RunID("turno-imagem")
        var session = AgentSession(title: "Imagem", project: "Teste",
                                   selection: AgentSelection(providerID: ConnectorID("agente-sintetico"), modelID: "teste"))
        session.messages = [Message(role: .user, text: "Gere uma caneta"), Message(role: .agent, text: "Pronto.", runID: run)]
        var image = ActivityItem(id: "imagem", runID: run, kind: .imageGeneration, title: "Gerador de imagens", state: .completed)
        image.previewImage = Data([1])
        session.activities = [image, ActivityItem(id: "sem-previa", runID: run, kind: .imageGeneration, title: "Gerador de imagens", state: .failed)]
        let turn = try #require(ConversationTurn.blocks(in: session, hideActivity: hideActivity)
            .compactMap { if case .turn(let turn) = $0 { turn } else { nil } }.first)
        #expect(turn.generatedImages.map(\.id) == ["imagem"])
        #expect(turn.activities.isEmpty == hideActivity)
    }
}
