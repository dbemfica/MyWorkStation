import Foundation
import Testing
@testable import Domain

@Suite("Plano proposto")
struct PlanProposalTests {
    func session() -> AgentSession {
        var s = AgentSession(title: "T", project: "P", selection: AgentSelection(providerID: ConnectorID("x"), modelID: "m"))
        s.messages = [Message(role: .user, text: "planeje"), Message(role: .agent, text: "1. Ler")]
        s.isPlanning = true
        s.planProposal = PlanProposal(messageID: s.messages[1].id)
        return s
    }

    @Test func survivesEncoding() throws {
        let s = session()
        let copy = try JSONDecoder().decode(AgentSession.self, from: JSONEncoder().encode(s))
        #expect(copy.isPlanning)
        #expect(copy.planProposal == s.planProposal)
        #expect(copy.planText == "1. Ler")
    }

    @Test func oldSessionsDecodeOutsidePlanMode() throws {
        var fields = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(session())) as? [String: Any])
        fields["isPlanning"] = nil
        fields["planProposal"] = nil
        let old = try JSONDecoder().decode(AgentSession.self, from: JSONSerialization.data(withJSONObject: fields))
        #expect(!old.isPlanning)
        #expect(old.planProposal == nil)
    }

    @Test func rewindingPastThePlanDropsIt() {
        var s = session()
        _ = s.rewind(toBefore: s.messages[0].id)
        #expect(s.planProposal == nil)
        #expect(s.planText == nil)
    }
}
