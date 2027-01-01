@testable import Application
import Domain
import Foundation
import Observation
import os
import Testing

@MainActor
@Suite struct UnobservedTextsTests {
    @Test func readsTheTextsOfAMessageAndOfATurnWithoutObservingThem() throws {
        let run = RunID("turno-sintetico")
        var session = AgentSession(title: "Exemplo", project: "Exemplo",
                                   selection: AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico"))
        session.messages = [Message(role: .user, text: "Pergunta", runID: run), Message(role: .agent, text: "Resposta", runID: run)]
        let timeline = SessionTimeline(session, hidesActivity: false)
        let changed = OSAllocatedUnfairLock(initialState: false)
        let texts = withObservationTracking {
            timeline.blockIDs.map(timeline.unobservedTexts)
        } onChange: { changed.withLock { $0 = true } }
        #expect(texts.flatMap { $0 } == ["Pergunta", "Resposta"])

        session.messages[1].text += " maior"
        timeline.sync(session)
        #expect(!changed.withLock { $0 }, "o texto novo não refaz quem leu")
        #expect(timeline.blockIDs.flatMap(timeline.unobservedTexts) == ["Pergunta", "Resposta maior"])
        #expect(timeline.unobservedTexts("inexistente").isEmpty)
    }
}
