import Foundation
import Testing
@testable import Domain

@Suite("Contas dos agentes")
struct AgentAccountTests {
    let agent = ConnectorID("agente"), other = ConnectorID("outro")

    @Test("seleção e uso gravados antes das contas abrem sem conversão")
    func oldStateDecodes() throws {
        let selection = try JSONDecoder().decode(AgentSelection.self, from: Data(#"{"providerID":{"rawValue":"agente"},"modelID":"m","effort":"high"}"#.utf8))
        #expect(selection.accountID == nil)
        #expect(selection.account == AgentAccountRef(agent, .main))
        let record = try JSONDecoder().decode(UsageRecord.self, from: Data(#"""
        {"runID":{"rawValue":"r"},"providerID":{"rawValue":"agente"},"modelID":"m","date":0,
         "usage":{"inputTokens":3,"cachedInputTokens":0,"cacheWriteTokens":0,"outputTokens":1,"reasoningTokens":0}}
        """#.utf8))
        #expect(record.accountID == nil)
        #expect(record.usage.totalTokens == 4)
    }

    @Test("a conta principal tem uma forma só na seleção")
    func mainIsCanonical() throws {
        let implicit = AgentSelection(providerID: agent, modelID: "m")
        var explicit = AgentSelection(providerID: agent, accountID: .main, modelID: "m")
        #expect(implicit == explicit)
        let b = AccountID("b")
        explicit.accountID = b
        #expect(explicit.account == AgentAccountRef(agent, b))
        let copy = try JSONDecoder().decode(AgentSelection.self, from: JSONEncoder().encode(explicit))
        #expect(copy == explicit)
        explicit.accountID = .main
        #expect(explicit == implicit)
    }

    @Test("ajustar ao modelo mantém a conta, a não ser que o modelo diga outra")
    func normalizingKeepsTheAccount() {
        let b = AccountID("b")
        var model = ModelDescriptor(id: "n", providerID: agent, displayName: "N", vendor: "V", efforts: [], defaultEffort: nil, speeds: [])
        let selection = AgentSelection(providerID: agent, accountID: b, modelID: "m")
        #expect(selection.normalized(for: model).selection.accountID == b)
        model.accountID = .main
        #expect(selection.normalized(for: model).selection.account.accountID == .main)
        model.accountID = nil
        model.providerID = other
        #expect(selection.normalized(for: model).selection.account == AgentAccountRef(other, .main))
    }

    @Test("o mesmo modelo em duas contas tem identificadores de catálogo diferentes")
    func catalogIDs() {
        var a = ModelDescriptor(id: "m", providerID: agent, displayName: "M", vendor: "V", efforts: [], defaultEffort: nil, speeds: [])
        var b = a
        a.accountID = .main
        b.accountID = AccountID("b")
        #expect(a.id == b.id)
        #expect(a.catalogID != b.catalogID)
    }

    @Test("sem cadastro há uma conta só, a principal, sem pasta")
    func startsWithTheMainProfile() {
        let book = AgentAccountBook()
        #expect(book.accounts(of: agent).map(\.id) == [.main])
        #expect(book.accounts(of: agent)[0].folder == nil)
        #expect(book.defaultAccount(of: agent) == .main)
        #expect(!book.hasSeveral(agent))
    }

    @Test("adicionar, renomear e escolher a padrão não mudam o identificador nem o outro agente")
    func addRenameAndDefault() throws {
        var book = AgentAccountBook()
        let b = try book.add(to: agent, name: "  Empresa ", folder: "/tmp/contas/b")
        #expect(book.accounts(of: agent).map(\.name) == ["Principal", "Empresa"])
        #expect(book.hasSeveral(agent))
        #expect(!book.hasSeveral(other))
        try book.rename(b, to: "Trabalho")
        #expect(book.accounts(of: agent)[1].id == b.accountID)
        #expect(book.name(of: b) == "Trabalho")
        try book.rename(AgentAccountRef(agent, .main), to: "Pessoal")
        #expect(book.name(of: AgentAccountRef(agent, .main)) == "Pessoal")
        #expect(book.name(of: AgentAccountRef(other, .main)) == "Principal")
        book.setDefault(b)
        #expect(book.defaultAccount(of: agent) == b.accountID)
        #expect(book.defaultAccount(of: other) == .main)
        let copy = try JSONDecoder().decode(AgentAccountBook.self, from: JSONEncoder().encode(book))
        #expect(copy == book)
    }

    @Test("nome vazio, nome repetido e pasta já usada são recusados")
    func refusesAmbiguousAccounts() throws {
        var book = AgentAccountBook()
        try book.add(to: agent, name: "Empresa", folder: "/tmp/contas/b")
        #expect(throws: AgentAccountBook.Failure.emptyName) { try book.add(to: agent, name: " ", folder: "/tmp/contas/c") }
        #expect(throws: AgentAccountBook.Failure.repeatedName) { try book.add(to: agent, name: "empresa", folder: "/tmp/contas/c") }
        #expect(throws: AgentAccountBook.Failure.repeatedName) { try book.add(to: agent, name: "Principal", folder: "/tmp/contas/c") }
        #expect(throws: AgentAccountBook.Failure.folderInUse) { try book.add(to: agent, name: "C", folder: "/tmp/contas/x/../b/") }
        #expect(throws: AgentAccountBook.Failure.invalidFolder) { try book.add(to: agent, name: "C", folder: "relativa") }
        try book.add(to: other, name: "Empresa", folder: "/tmp/contas/o")
        #expect(book.accounts(of: agent).count == 2)
    }

    @Test("remover tira da lista e da padrão, mas o nome continua para o histórico")
    func removedKeepsItsName() throws {
        var book = AgentAccountBook()
        let b = try book.add(to: agent, name: "Empresa", folder: "/tmp/contas/b")
        book.setIdentity("pessoa@exemplo.test", of: b)
        book.setDefault(b)
        book.remove(b)
        #expect(book.accounts(of: agent).map(\.id) == [.main])
        #expect(book.defaultAccount(of: agent) == .main)
        #expect(book.name(of: b) == "Empresa")
        #expect(book.isRemoved(b))
        #expect(book.accountsWithHistory(of: agent).map(\.id) == [.main, b.accountID])
        // A mesma pasta, vinculada de novo, volta como a mesma conta.
        let again = try book.add(to: agent, name: "Empresa 2", folder: "/tmp/contas/b")
        #expect(again == b)
        #expect(!book.isRemoved(b))
        #expect(book.name(of: b) == "Empresa 2")
        // A principal é o login da própria CLI: não sai da lista.
        book.remove(AgentAccountRef(agent, .main))
        #expect(book.accounts(of: agent).first?.id == .main)
    }

    @Test("identidade e pasta não aparecem ao descrever a conta e saem dos textos de erro")
    func privateFieldsStayPrivate() throws {
        var book = AgentAccountBook()
        let b = try book.add(to: agent, name: "Empresa", folder: "/tmp/contas/b")
        book.setIdentity("pessoa@exemplo.test", of: b)
        let account = try #require(book.account(b))
        for text in ["\(account)", String(reflecting: account), "\(book)", String(reflecting: book)] {
            #expect(!text.contains("pessoa@exemplo.test"))
            #expect(!text.contains("/tmp/contas"))
        }
        var dumped = ""
        dump(account, to: &dumped)
        #expect(!dumped.contains("pessoa@exemplo.test") && !dumped.contains("/tmp/contas"))
        let clean = account.redacting("Falha de Pessoa@Exemplo.test em /tmp/contas/b/auth.json")
        #expect(clean == "Falha de [conta] em [pasta da conta]/auth.json")
    }
}
