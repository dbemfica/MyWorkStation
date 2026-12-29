import Foundation
import Testing
import Domain
@testable import Application

/// Chaves que dizem à tela o que já estava na conversa quando ela abriu.
@MainActor
@Suite("Chaves de surgimento da conversa")
struct EntranceKeyTests {
    private let selection = AgentSelection(providerID: ConnectorID("fake"), modelID: "m")

    private func add(_ number: Int, to session: inout AgentSession) {
        let run = RunID("r\(number)")
        let time = Date(timeIntervalSince1970: Double(number) * 100)
        var prompt = Message(role: .user, text: "Pergunta \(number)", createdAt: time, runID: run)
        prompt.turnTiming = TurnTiming(startedAt: time)
        session.messages.append(prompt)
        session.activities.append(ActivityItem(id: "a\(number)", runID: run, kind: .command, title: "comando", state: .completed,
                                               startedAt: time.addingTimeInterval(1)))
    }

    @Test("o trecho que abre cada turno tem chave própria, e o que chega depois não conta como antigo")
    func leadingSegmentsAreDistinct() throws {
        var session = AgentSession(title: "S", project: "P", selection: selection)
        add(1, to: &session)
        let controller = SessionsController(runtimeResolver: { _ in nil })
        controller.restore(sessions: [session], selected: session.id, favorites: [])
        let timeline = try #require(controller.projection(session.id)?.timeline)
        let opening = timeline.openingKeys
        controller.mutate(session.id) { add(2, to: &$0) }
        let keys = timeline.blockIDs.compactMap { timeline.block($0)?.block }.flatMap(\.entranceKeys)
        #expect(Set(keys).count == keys.count)
        #expect(timeline.openingKeys == opening)
        #expect(!opening.isEmpty)
        #expect(opening.isSubset(of: keys))
        // Pergunta, cabeçalho do turno e ações do turno novo.
        #expect(Set(keys).subtracting(opening).count == 3)
    }
}
