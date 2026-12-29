import AppKit
import Foundation
import Testing
import Domain
import Application
import TestSupport

@MainActor
@Suite("Contas no app")
struct AccountsTests {
    let claude = ConnectorID("claude-code"), codex = ConnectorID("codex")

    /// App com dois agentes sintéticos conectados.
    private func make() async -> (AppModel, FakeAccountAgent, FakeAccountAgent) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let agents = [FakeAccountAgent(id: "claude-code", displayName: "Claude Code"), FakeAccountAgent(id: "codex", displayName: "Codex")]
        for (agent, model) in zip(agents, ["opus", "gpt"]) {
            agent.runtime.models = [ModelDescriptor(id: model, providerID: agent.providerID, displayName: model.capitalized, vendor: "V",
                                                    efforts: [], defaultEffort: nil, speeds: [], isDefault: model == "opus")]
            agent.signIn("pessoal@exemplo.test")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mw-contas-\(UUID().uuidString)")
        let model = AppModel(options: LaunchOptions(uiTesting: true, storeDirectory: folder, agents: agents))
        await model.start()
        for agent in agents { await model.connectors.run(.connect, on: agent.providerID) }
        await model.reloadCatalog()
        return (model, agents[0], agents[1])
    }

    private func add(_ name: String, to agent: FakeAccountAgent, in model: AppModel) async throws -> AgentAccountRef {
        let ref = try await model.accounts.add(to: agent.providerID, name: name)
        (model.accounts.connector(ref) as? FakeAccountAgent)?.signIn("\(name.lowercased())@exemplo.test")
        await model.accounts.run(.connect, on: ref)
        await model.reloadCatalog()
        return ref
    }

    @Test("com uma conta só, nenhum nome de conta aparece")
    func singleAccountLooksTheSame() async throws {
        let (model, _, _) = await make()
        let session = try #require(model.sessions.selectedInfo)
        #expect(model.agentLabel(session.selection.account) == "Claude Code")
        #expect(model.accountNotice(for: session) == nil)
        #expect(model.helperAgents(for: session).map(\.name) == ["Claude Code", "Codex"])
        #expect(model.authorLabel(session.selection) == "Claude Code · Opus")
    }

    @Test("a segunda conta entra no catálogo, nos nomes e nas preferências")
    func secondAccount() async throws {
        let (model, claudeAgent, codexAgent) = await make()
        let b = try await add("Empresa", to: claudeAgent, in: model)
        let c = try await add("Projeto X", to: codexAgent, in: model)
        model.accounts.setDefault(c)
        #expect(model.sessions.catalog.filter { $0.id == "opus" }.map(\.accountID) == [.main, b.accountID])
        #expect(model.accountsSummary(of: claude) == ("2 contas prontas", true))
        #expect(model.agentLabel(b) == "Claude Code · Empresa")
        #expect(model.preferences.agentAccounts.name(of: b) == "Empresa")
        let id = try #require(model.sessions.selectedSessionID)
        model.sessions.setSelection(id, AgentSelection(providerID: claude, accountID: b.accountID, modelID: "opus"))
        let session = try #require(model.sessions.info(id))
        let helpers = model.helperAgents(for: session)
        #expect(helpers.map(\.name) == ["Claude Code · Empresa", "Codex · Projeto X"])
        #expect(helpers.map(\.selection.account) == [b, c])
        // Cadastro igual depois de outra preferência ser salva.
        model.updatePreferences { $0.hideToolCalls = true }
        #expect(model.preferences.agentAccounts == model.accounts.book)
    }

    @Test("o seletor não repete o modelo na busca e nos favoritos e filtra pela conta escolhida")
    func pickerCatalog() {
        let b = AccountID("b")
        func entry(_ id: String, _ account: AccountID) -> ModelDescriptor {
            var model = ModelDescriptor(id: id, providerID: claude, displayName: id, vendor: "V", efforts: [], defaultEffort: nil, speeds: [])
            model.accountID = account
            return model
        }
        let picker = ModelPickerCatalog(catalog: [entry("opus", .main), entry("opus", b), entry("extra", b)], favorites: ["opus"], account: { _ in b })
        #expect(picker.models(query: "opus", filter: .favorites, selectedAccount: nil).map(\.accountID) == [b])
        #expect(picker.models(query: "", filter: .favorites, selectedAccount: nil).map(\.accountID) == [b])
        #expect(picker.models(query: "", filter: .agent(claude), selectedAccount: nil).map(\.id) == ["opus", "extra"])
        #expect(picker.models(query: "", filter: .agent(claude), selectedAccount: .main).map(\.accountID) == [.main])
    }

    @Test("conta desconectada, trocada ou removida mostra a saída certa")
    func notices() async throws {
        let (model, claudeAgent, _) = await make()
        let b = try await add("Empresa", to: claudeAgent, in: model)
        let id = try #require(model.sessions.selectedSessionID)
        model.sessions.setSelection(id, AgentSelection(providerID: claude, accountID: b.accountID, modelID: "opus"))
        let session = try #require(model.sessions.info(id))
        let child = try #require(model.accounts.connector(b) as? FakeAccountAgent)
        child.signIn("outra@exemplo.test")
        await model.accounts.recheck()
        #expect(model.accountNotice(for: session)?.action == .confirmIdentity)
        model.accounts.confirmIdentity(b)
        await model.runAccount(.disconnect, on: b)
        #expect(model.accountNotice(for: session)?.action == .reconnect)
        #expect(model.accountsSummary(of: claude) == ("1 de 2 contas prontas", false))
        #expect(model.otherAccounts(for: session).map(\.id) == [.main])
        #expect(model.conversations(using: b) == 1)
        await model.removeAccount(b)
        #expect(model.accountNotice(for: session)?.action == .relink)
        model.startConversation(from: id, with: AgentAccountRef(claude, .main))
        #expect(model.sessions.selectedInfo?.selection.account.isMain == true)
        #expect(model.accountNotice(for: try #require(model.sessions.selectedInfo)) == nil)
    }

    @Test("adicionar conecta sem prender a folha, e o erro volta como texto")
    func addingFromSettings() async throws {
        let (model, _, _) = await make()
        #expect(await model.addAccount(to: claude, name: "Principal", existingFolder: nil) == "Este agente já tem uma conta com esse nome.")
        #expect(await model.addAccount(to: claude, name: "Empresa", existingFolder: nil) == nil)
        let ref = try #require(model.accounts.accounts(of: claude).last?.ref)
        try await TestModel.waitUntil("conta conectada") { model.accounts.state(ref).isEstablished }
        let folder = try #require(model.accounts.book.account(ref)?.folder)
        let mode = try FileManager.default.attributesOfItem(atPath: folder)[.posixPermissions] as? Int
        #expect(mode == 0o700)
    }

    @Test("textos auxiliares: um item por modelo e aviso de para onde vai o conteúdo")
    func auxiliary() async throws {
        let (model, claudeAgent, codexAgent) = await make()
        _ = try await add("Empresa", to: claudeAgent, in: model)
        #expect(model.auxiliaryModels.map(\.id) == ["opus", "gpt"])
        #expect(model.auxiliaryNotice == nil)
        model.updatePreferences { $0.auxiliarySelection = AgentSelection(providerID: self.codex, modelID: "gpt") }
        #expect(model.auxiliaryNotice?.contains("Codex") == true)
        let x = try await add("Projeto X", to: codexAgent, in: model)
        model.accounts.setDefault(x)
        #expect(model.auxiliaryNotice?.contains("Codex · Projeto X") == true)
    }

    @Test("o seletor só põe a conta no subtítulo quando algum agente tem mais de uma, e aí em todos")
    func pickerAgents() async throws {
        let (model, claudeAgent, _) = await make()
        let main = AgentAccountRef(claude, .main), other = AgentAccountRef(codex, .main)
        func rows() -> [PickerAgent] { model.agentDescriptors.filter { [claude, codex].contains($0.id) }.flatMap(model.pickerAgents) }
        #expect(rows() == [PickerAgent(ref: main, name: "Claude Code", detail: nil), PickerAgent(ref: other, name: "Codex", detail: nil)])
        let b = try await add("Empresa", to: claudeAgent, in: model)
        #expect(rows() == [PickerAgent(ref: main, name: "Claude Code", detail: "Principal"), PickerAgent(ref: b, name: "Claude Code", detail: "Empresa"),
                           PickerAgent(ref: other, name: "Codex", detail: "Principal")])
        await model.runAccount(.disconnect, on: b)
        #expect(rows()[1].detail == "Empresa · Não conectada")
        await model.connectors.run(.disconnect, on: codex)
        #expect(rows()[2].detail == "Principal · Não conectada")
        // De volta a uma conta por agente, o subtítulo some e fica o aviso de sempre.
        await model.removeAccount(b)
        #expect(rows().map(\.detail) == [nil, "Não conectado"])
    }
}
