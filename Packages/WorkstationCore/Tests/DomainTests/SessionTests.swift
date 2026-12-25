import Foundation
import Testing
@testable import Domain

@Suite("Sessões")
struct SessionTests {
    @Test func sixDistinctStatesWithStableRawValues() {
        let all = SessionStatus.allCases.map(\.rawValue)
        #expect(all == ["available", "running", "awaitingAction", "paused", "completed", "failed"])
    }

    @Test func messageKeepsContextSnapshotAndSelection() {
        let item = ContextItem(kind: .workItem, source: ConnectorID("azure-devops"), title: "Azure Boards · #482",
                               externalID: "482", scope: "Portal")
        var session = AgentSession(title: "Revisar login", project: "Portal",
                                   selection: AgentSelection(providerID: ConnectorID("codex"), modelID: "gpt-5.5"))
        session.context = [item]
        let message = session.makeUserMessage(text: "Veja o item")
        session.context.removeAll()
        #expect(message.contextSnapshot == [item])
        #expect(message.selection?.modelID == "gpt-5.5")
    }

    @Test func titleDefaultsFromFirstLineWhenEmpty() {
        #expect(AgentSession.suggestedTitle(for: "  Revisar PR #83\nDetalhes") == "Revisar PR #83")
        #expect(AgentSession.suggestedTitle(for: "   ") == "Nova sessão")
    }
}
