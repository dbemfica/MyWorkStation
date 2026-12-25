import Foundation
import Testing
@testable import Domain

@Suite("Referências citadas na sessão")
struct SessionReferenceTests {
    private let gitHub = RepositoryReference.gitHub
    private let azure = SessionReference.azure

    private func session(_ messages: [Message] = []) -> AgentSession {
        var s = AgentSession(title: "Tarefa", project: "P", selection: AgentSelection(providerID: ConnectorID("fake"), modelID: "m"))
        s.messages = messages
        return s
    }

    private func user(_ text: String, _ context: [ContextItem] = []) -> Message {
        Message(role: .user, text: text, contextSnapshot: context)
    }

    private func found(_ text: String) -> [SessionReference] { SessionReferences.mentioned(in: session([user(text)])) }

    @Test("itens do menu # trazem origem, número e título")
    func menuItems() {
        let refs = SessionReferences.mentioned(in: session([user("Veja AB#482 e #91", [
            ContextItem(kind: .workItem, source: azure, title: "#482 Corrigir login", externalID: "a", scope: "Loja"),
            ContextItem(kind: .issue, source: gitHub, title: "#91 Revisar token", externalID: "b", scope: "acme/loja"),
            ContextItem(kind: .pullRequest, source: azure, title: "#37 Ajuste", externalID: "c", scope: "Loja"),
            ContextItem(kind: .file, source: nil, title: "#5 arquivo", externalID: nil, scope: nil),
            ContextItem(kind: .issue, source: gitHub, title: "sem número", externalID: nil, scope: "acme/loja"),
        ])]))
        #expect(refs.map(\.label) == ["AB#482", "#91", "!37"])
        #expect(refs.map(\.title) == ["Corrigir login", "Revisar token", "Ajuste"])
        #expect(refs.map(\.source) == [azure, gitHub, azure])
    }

    @Test("a issue de origem vem primeiro e não se repete no texto")
    func linkedIssue() {
        var s = session([user("AB#7 e depois Acme/Loja#12")])
        s.linkedIssue = LinkedIssue(connector: gitHub, repository: "acme/loja", number: 12, title: "Origem")
        #expect(SessionReferences.mentioned(in: s).map(\.label) == ["#12", "AB#7"])
    }

    @Test("formatos aceitos no texto", arguments: [
        ("Faça AB#123.", "AB#123", "azure-devops"),
        ("(acme/loja.web#12)", "#12", "github"),
        ("https://github.com/acme/loja/issues/8", "#8", "github"),
        ("https://github.com/acme/loja/pull/9/files#diff-1", "#9", "github"),
        ("https://dev.azure.com/org/Minha%20Loja/_workitems/edit/55/", "AB#55", "azure-devops"),
        ("https://dev.azure.com/org/Loja/_git/web/pullrequest/66?_a=files", "!66", "azure-devops"),
        ("https://org.visualstudio.com/Loja/_workitems/edit/77", "AB#77", "azure-devops"),
        ("https://org.visualstudio.com/_git/web/pullrequest/88", "!88", "azure-devops"),
    ])
    func typed(_ text: String, _ label: String, _ source: String) {
        let refs = found(text)
        #expect(refs.map(\.label) == [label])
        #expect(refs.first?.source == ConnectorID(source))
        #expect(refs.first?.title == nil)
    }

    @Test("texto sem origem clara não conta", arguments: [
        "Veja #12", "# Título", "CAB#12", "a/b/c#12", "https://exemplo.com/acme/loja/issues/8", "https://notgithub.com/a/b/pull/1",
        "AB#99999999999999999999999",
    ])
    func ignored(_ text: String) { #expect(found(text).isEmpty) }

    @Test("só mensagens do usuário contam; rascunho e contexto não enviado ficam fora")
    func onlySentUserMessages() {
        var s = session([Message(role: .agent, text: "AB#1"), Message(role: .system, text: "AB#2")])
        s.draft = "AB#3"
        s.context = [ContextItem(kind: .workItem, source: azure, title: "#4 X", externalID: "d", scope: "Loja")]
        #expect(SessionReferences.mentioned(in: s).isEmpty)
    }

    @Test("mantém a ordem de menção, sem repetir, e completa o título que faltava")
    func orderAndMerge() {
        let refs = SessionReferences.mentioned(in: session([
            user("https://github.com/acme/loja/pull/9 antes de AB#482 e acme/loja#9"),
            user("de novo", [ContextItem(kind: .workItem, source: azure, title: "#482 Corrigir login", externalID: "a", scope: "Loja")]),
        ]))
        #expect(refs.map(\.label) == ["#9", "AB#482"])
        #expect(refs.last?.title == "Corrigir login")
    }
}
