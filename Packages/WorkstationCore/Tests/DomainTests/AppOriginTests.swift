import Foundation
import Testing
@testable import Domain

@Suite("Origem dos textos e nomes das contas")
struct AppOriginTests {
    let agent = ConnectorID("agente")

    @Test("trocar um aviso por texto externo não guarda estrutura vazia")
    func replacingWithExternalText() {
        var message = Message(notice: AppText("notice.sample", "Aviso."))
        message.replaceNotice(.verbatim("Texto externo"))
        #expect(message.text == "Texto externo")
        #expect(message.notice == nil)
    }

    @Test("a principal se distingue de uma conta já cadastrada com o nome dela em inglês", arguments: ["Main", "main", "  MAIN "])
    func mainIsDistinct(name: String) throws {
        var book = AgentAccountBook()
        let main = AgentAccountRef(agent, .main)
        #expect(book.nameText(of: main).key == "account.mainName")
        let added = try book.add(to: agent, name: name, folder: "/tmp/conta")
        #expect(book.nameText(of: main).key == "account.mainNameDistinct")
        #expect(book.nameText(of: main).source == "Principal")
        #expect(book.nameText(of: added).key.isEmpty)
        #expect(book.nameText(of: AgentAccountRef(ConnectorID("outro"), .main)).key == "account.mainName")
        // A conta removida continua no relatório de uso.
        book.remove(added)
        #expect(book.nameText(of: main).key == "account.mainNameDistinct")
        try book.rename(main, to: "Pessoal")
        #expect(book.nameText(of: main) == .verbatim("Pessoal") && book.nameText(of: main).key.isEmpty)
    }

    @Test("outro nome não muda o da principal")
    func noCollision() throws {
        var book = AgentAccountBook()
        try book.add(to: agent, name: "Empresa", folder: "/tmp/conta")
        #expect(book.nameText(of: AgentAccountRef(agent, .main)).key == "account.mainName")
    }

    @Test("mesmo português com tradução diferente aparece diferente, também em texto aninhado")
    func shownLike() {
        let typed = AppText.verbatim("Nova sessão"), standard = AppText("session.defaultTitle", "Nova sessão")
        #expect(typed == standard)
        #expect(!typed.isShownLike(standard) && standard.isShownLike(standard))
        #expect(!AppText("a.b", "x", typed).isShownLike(AppText("a.b", "x", standard)))
        #expect(AppText("a.b", "x", standard, 2).isShownLike(AppText("a.b", "x", standard, 2)))
    }

    @Test("o nome dado pelo app fica salvo, e o estado antigo abre literal")
    func originIsSaved() throws {
        func copy<T: Codable>(_ value: T) throws -> T { try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value)) }
        #expect(try copy(Attachment.pastedText("a")).appName?.key == "content.pastedText")
        #expect(try copy(SubagentInfo(id: "s", title: SubagentInfo.unnamed, status: .running)).appTitle?.key == "activity.subagent")
        let old = try JSONDecoder().decode(SubagentInfo.self, from: Data(#"{"id":"s","title":"Subagente","status":"running"}"#.utf8))
        #expect(old.title == "Subagente" && old.appTitle == nil)
        #expect(SubagentInfo(id: "s", title: AppText.verbatim("Revisor"), status: .running).appTitle == nil)
    }

    @Test("o fim sem nome mantém o nome e a origem já conhecidos do subagente")
    func subagentKeepsItsName() {
        var session = AgentSession(title: "T", project: "P", selection: AgentSelection(providerID: agent, modelID: "m"))
        session.trackSubagent(SubagentInfo(id: "a", title: "Revisor", status: .running))
        session.trackSubagent(SubagentInfo(id: "a", title: SubagentInfo.unnamed, status: .completed))
        #expect(session.subagents.map(\.title) == ["Revisor"] && session.subagents[0].appTitle == nil)
        session.trackSubagent(SubagentInfo(id: "b", title: SubagentInfo.unnamed, status: .running))
        session.trackSubagent(SubagentInfo(id: "b", title: SubagentInfo.unnamed, status: .completed))
        #expect(session.subagents[1].appTitle?.key == "activity.subagent")
    }
}
