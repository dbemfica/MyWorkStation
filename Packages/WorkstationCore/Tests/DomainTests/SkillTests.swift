import Foundation
import Testing
@testable import Domain

@Suite("Fase 3: skills e objetivos")
struct SkillTests {
    @Test func frontmatterIsParsedAndStrippedFromTheBody() {
        let doc = SkillDocument(text: """
        ---
        name: revisar
        description: "Revisa o diff atual"
        ---

        # Revisão

        Leia o diff.
        """)
        #expect(doc.name == "revisar")
        #expect(doc.description == "Revisa o diff atual")
        #expect(doc.body == "# Revisão\n\nLeia o diff.")
    }

    @Test func documentWithoutFrontmatterKeepsTheWholeText() {
        let doc = SkillDocument(text: "Só instruções.\n")
        #expect(doc.name == nil)
        #expect(doc.body == "Só instruções.")
    }

    @Test func unterminatedFrontmatterIsTreatedAsBody() {
        let doc = SkillDocument(text: "---\nname: x\nsem fim")
        #expect(doc.name == nil)
        #expect(doc.body.hasPrefix("---"))
    }

    @Test func multilineDescriptionWithFoldedScalarIsJoined() {
        let doc = SkillDocument(text: "---\nname: a\ndescription: >\n  linha um\n  linha dois\n---\ncorpo")
        #expect(doc.description == "linha um linha dois")
        #expect(doc.body == "corpo")
    }

    @Test func renderedDocumentRoundTrips() {
        let text = SkillDocument.render(name: "revisar", description: "Revisa: o diff", body: "Leia.")
        let doc = SkillDocument(text: text)
        #expect(doc.name == "revisar")
        #expect(doc.description == "Revisa: o diff")
        #expect(doc.body == "Leia.")
    }

    @Test func skillNamesAreValidated() {
        #expect(SkillInfo.isValidName("revisar-pr"))
        #expect(SkillInfo.isValidName("a_b1"))
        #expect(!SkillInfo.isValidName("../x"))
        #expect(!SkillInfo.isValidName(""))
        #expect(!SkillInfo.isValidName("com espaço"))
    }

    @Test func goalStatusLabels() {
        #expect(SessionGoal(objective: "x", status: .active).status.label == "Ativo")
        #expect(SessionGoal.Status.paused.label == "Pausado")
        #expect(SessionGoal.Status.complete.label == "Cumprido")
    }

    @Test func oldSessionsDecodeWithoutGoalOrMarker() throws {
        var s = AgentSession(title: "t", project: "p", selection: AgentSelection(providerID: ConnectorID("codex"), modelID: "m"))
        s.messages = [Message(role: .system, text: "Nova sessão", marker: .newProviderSession)]
        s.goal = SessionGoal(objective: "testes", status: .paused)
        let data = try JSONEncoder().encode(s)
        var obj = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        obj["goal"] = nil
        obj["forkSourceRef"] = nil
        var messages = try #require(obj["messages"] as? [[String: Any]])
        messages[0]["marker"] = nil
        obj["messages"] = messages
        let old = try JSONDecoder().decode(AgentSession.self, from: JSONSerialization.data(withJSONObject: obj))
        #expect(old.goal == nil)
        #expect(old.messages[0].marker == nil)
        let round = try JSONDecoder().decode(AgentSession.self, from: data)
        #expect(round.goal?.status == .paused)
        #expect(round.messages[0].marker == .newProviderSession)
    }
}
