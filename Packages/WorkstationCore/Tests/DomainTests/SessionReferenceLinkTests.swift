import Foundation
import Testing
@testable import Domain

@Suite("Links das referências da sessão")
struct SessionReferenceLinkTests {
    private let organization = URL(string: "https://dev.azure.com/exemplo")

    private func session(_ messages: Message...) -> AgentSession {
        var s = AgentSession(title: "Tarefa", project: "P", selection: AgentSelection(providerID: ConnectorID("fake"), modelID: "m"))
        s.messages = messages
        return s
    }

    private func link(_ text: String, _ organization: URL?) -> String? {
        SessionReferences.mentioned(in: session(Message(role: .user, text: text))).first?.webURL(azureOrganization: organization)?.absoluteString
    }

    @Test("cada formato leva ao endereço do item", arguments: [
        ("acme/loja#12", "https://github.com/acme/loja/issues/12"),
        ("https://github.com/acme/loja/pull/9/files", "https://github.com/acme/loja/pull/9"),
        ("AB#482", "https://dev.azure.com/exemplo/_workitems/edit/482"),
        ("https://dev.azure.com/outra/Minha%20Loja/_workitems/edit/55/", "https://dev.azure.com/outra/Minha%20Loja/_workitems/edit/55"),
        ("https://org.visualstudio.com/Loja/_git/web/pullrequest/66?_a=files", "https://org.visualstudio.com/Loja/_git/web/pullrequest/66"),
    ])
    func formats(_ text: String, _ expected: String) { #expect(link(text, organization) == expected) }

    @Test("card sem organização conhecida fica sem link")
    func unknownOrganization() { #expect(link("AB#482", nil) == nil) }

    @Test("o endereço do menu # vale mais que o calculado, mas só com https", arguments: [
        ("https://dev.azure.com/outra/_workitems/edit/482", "https://dev.azure.com/outra/_workitems/edit/482"),
        ("file:///etc/hosts", "https://dev.azure.com/exemplo/_workitems/edit/482"),
        ("http://exemplo.com/482", "https://dev.azure.com/exemplo/_workitems/edit/482"),
    ])
    func contextLink(_ address: String, _ expected: String) {
        let item = ContextItem(kind: .workItem, source: SessionReference.azure, title: "#482 Login", externalID: address, scope: "Loja")
        let found = SessionReferences.mentioned(in: session(Message(role: .user, text: "AB#482", contextSnapshot: [item])))
        #expect(found.count == 1)
        #expect(found.first?.webURL(azureOrganization: organization)?.absoluteString == expected)
    }

    @Test("citações do agente ficam separadas e não repetem as do usuário")
    func agent() {
        let s = session(Message(role: .user, text: "acme/loja#12"),
                        Message(role: .agent, text: "Abri https://github.com/acme/loja/pull/13 para acme/loja#12"),
                        Message(role: .system, text: "AB#1"))
        #expect(SessionReferences.mentioned(in: s).map(\.number) == [12])
        #expect(SessionReferences.mentionedByAgent(in: s).map(\.number) == [13])
    }
}
