import Foundation
import Testing
import Domain
import Application
import Adapters

@MainActor
@Suite("Coordenação do app")
struct AppModelTests {
    @Test("nos testes só existem conectores simulados: nenhuma CLI real é procurada")
    func testCompositionHasNoRealConnectors() async {
        let model = await TestModel.make()
        let ids = Set(model.connectors.descriptors.map(\.id))
        #expect(ids == [TestModel.agent, TestModel.service, TestModel.teams, AppModel.gitHubID])
    }

    @Test("conectar o serviço põe as áreas dele no trilho e desconectar tira")
    func connectingAServiceChangesTheRail() async {
        let model = await TestModel.make()
        #expect(!model.connectors.railItems.contains { $0.title == "Quadro simulado" })
        await model.connectors.run(.connect, on: TestModel.service)
        #expect(model.connectors.railItems.contains { $0.title == "Quadro simulado" })
        #expect(model.connectors.railItems.contains { $0.title == "Execuções simuladas" })
        await model.connectors.run(.disconnect, on: TestModel.service)
        #expect(!model.connectors.railItems.contains { $0.title == "Quadro simulado" })
    }

    @Test("excluir sessão pede confirmação; cancelar mantém a sessão")
    func deletingASessionNeedsConfirmation() async throws {
        let model = await TestModel.make()
        let session = try #require(model.sessions.selectedSession)
        model.sessionToDelete = session
        model.sessionToDelete = nil
        model.deleteConfirmedSession()
        #expect(model.sessions.session(session.id) != nil)

        model.sessionToDelete = session
        model.deleteConfirmedSession()
        #expect(model.sessions.session(session.id) == nil)
        #expect(model.sessionToDelete == nil)
    }

    @Test("a Entrada junta atribuições do serviço e menções do Teams")
    func inboxShowsAssignmentsAndMentions() async {
        let model = await TestModel.make(connecting: TestModel.service, TestModel.teams)
        #expect(model.inboxEntries.contains { $0.item.title.contains("Exemplo simulado") })
        #expect(model.inboxEntries.contains { $0.item.detail.contains("Menção de Colega simulado") })
        #expect(model.inboxErrors.isEmpty)
        #expect(model.unreadCount(for: .inbox) == model.inboxEntries.count)

        model.inboxFilter = .mentions
        #expect(model.filteredInbox.allSatisfy { $0.item.kind == .mention } && !model.filteredInbox.isEmpty)
    }

    @Test("sessão nova começa sem painel lateral e cada sessão lembra o seu")
    func sidePanelIsRememberedPerSession() async throws {
        let model = await TestModel.make()
        let first = try #require(model.sessions.selectedSessionID)
        model.toggleSidePanel()
        #expect(model.panels.state(for: first).isVisible)

        model.newSession()
        let second = try #require(model.sessions.selectedSessionID)
        #expect(second != first)
        #expect(!model.panels.state(for: second).isVisible)
        model.toggleSidePanel()
        #expect(model.panels.state(for: second).isVisible)
        model.toggleSidePanel()
        #expect(!model.panels.state(for: second).isVisible)
        #expect(model.panels.state(for: first).isVisible)
    }

    @Test("guardar esvazia o compositor; com ele vazio, abre os rascunhos guardados")
    func stashingTwiceOpensTheList() async throws {
        let model = await TestModel.make()
        let id = try #require(model.sessions.selectedSessionID)
        model.sessions.updateDraft(id, "nota guardada")
        model.stashOrShowDrafts()
        #expect(model.sessions.session(id)?.draft == "")
        #expect(!model.isStashPresented)
        model.stashOrShowDrafts()
        #expect(model.isStashPresented)
        #expect(model.sessions.stash.entries.map(\.text) == ["nota guardada"])
    }

    @Test("o ditado entra no rascunho para revisão, sem enviar")
    func dictationGoesToTheDraft() async throws {
        let model = await TestModel.make()
        let id = try #require(model.sessions.selectedSessionID)
        model.sessions.updateDraft(id, "Antes")
        await model.dictation.start(session: id, localeID: "pt-BR")
        try await TestModel.waitUntil("ditado deveria começar") { model.dictation.isListening(id) }
        await model.dictation.stop()
        try await TestModel.waitUntil("texto ditado deveria entrar") { model.sessions.session(id)?.draft.contains("ditado simulado pt-BR") == true }
        #expect(model.sessions.session(id)?.draft.hasPrefix("Antes ") == true)
        #expect(model.sessions.session(id)?.messages.isEmpty == true)
    }

    @Test("preferência de fonte muda na hora e volta ao padrão")
    func fontPreferenceIsAppliedAndRestored() async {
        let model = await TestModel.make()
        model.updatePreferences { $0.font.sizeOffset = 2 }
        #expect(model.preferences.font.sizeOffset == 2)
        model.updatePreferences { $0.font = FontPreferences() }
        #expect(model.preferences.font == FontPreferences())
    }

    @Test("depois de um turno, o menu $ oferece a skill anunciada pelo agente")
    func dollarMenuOffersAnnouncedSkills() async throws {
        let model = await TestModel.make(connecting: TestModel.agent)
        let id = try await TestModel.send("oi", in: model)
        let draft = "use $revi"
        let trigger = try #require(ComposerTrigger.detect(in: draft, cursor: draft.count))
        let session = try #require(model.sessions.session(id))
        let item = try #require(ComposerMenuItems.items(for: trigger, session: session, model: model).first)
        guard case .insert(let text) = item.action else { Issue.record("deveria inserir a menção: \(item)"); return }
        #expect(trigger.apply(text, to: draft).0 == "use $revisar-simulado ")
    }
}

@MainActor
@Suite("Operações externas pedidas pelas telas")
struct ExternalOperationTests {
    @Test("concluir um item do quadro só vale depois da confirmação")
    func concludingAnItemNeedsConfirmation() async throws {
        let model = await TestModel.make(connecting: TestModel.service)
        let port = try #require(model.composition.port(TestModel.service, (any WorkItemsPort).self))
        let item = try #require(try await port.listAssigned().first)

        model.requestChange(of: item, .close, title: "Concluir #1", on: TestModel.service)
        #expect(model.operations.awaitingConfirmation?.target == "simulado/projeto#1")
        model.operations.dismiss()
        #expect(try await port.listAssigned().first?.state == "open")

        model.requestChange(of: item, .close, title: "Concluir #1", on: TestModel.service)
        await model.runConfirmed()
        #expect(try await port.listAssigned().first?.state == "closed")
    }

    @Test("resposta no Teams mostra o destino, mantém o rascunho ao cancelar e o apaga após enviar")
    func teamsReplyKeepsTheDraftUntilSent() async throws {
        let model = await TestModel.make(connecting: TestModel.teams)
        let port = try #require(model.composition.port(TestModel.teams, (any MessagingPort).self))
        let conversation = try #require(try await port.listConversations().first { $0.kind == .chat })
        let key = AppModel.messageDraftKey(conversation, replyTo: nil)
        model.messageDrafts[key] = "Revisando agora"

        #expect(model.requestMessage(in: conversation, replyTo: nil, on: TestModel.teams))
        let request = try #require(model.operations.awaitingConfirmation)
        #expect(request.target == "Projeto simulado")
        #expect(request.account == "pessoa@exemplo.test")
        model.operations.dismiss()
        #expect(model.messageDrafts[key] == "Revisando agora")

        #expect(model.requestMessage(in: conversation, replyTo: nil, on: TestModel.teams))
        await model.runConfirmed()
        #expect(model.messageDrafts[key] == nil)
        #expect(try await port.messages(in: conversation).contains { $0.text == "Revisando agora" })
    }

    @Test("o quadro mostra só os meus itens ou todos os abertos do projeto")
    func boardLoadsMineOrEveryOpenItem() async throws {
        let model = await TestModel.make(connecting: TestModel.service)
        let mine = try await model.loadBoard(on: TestModel.service, onlyAssigned: true)
        #expect(mine.items.map(\.number) == [1, 2])
        #expect(mine.columns == ["open"])
        let all = try await model.loadBoard(on: TestModel.service, onlyAssigned: false)
        #expect(all.items.contains { $0.title == "Item de outra pessoa" })
    }
}

@MainActor
@Suite("Sessão numa worktree simulada")
struct WorktreeSessionTests {
    private func sessionWithOneTurn() async throws -> (AppModel, SessionID) {
        let model = await TestModel.make(connecting: TestModel.agent)
        _ = try await model.workspace.createSessionInWorktree(from: "/sintetico/repo", project: "repo", branch: "sessao/teste")
        return (model, try await TestModel.send("mude o total", in: model))
    }

    @Test("editar uma mensagem volta a conversa, devolve o texto ao compositor e só então reverte os arquivos")
    func editingCanRevertTheFiles() async throws {
        let (model, id) = try await sessionWithOneTurn()
        let message = try #require(model.sessions.session(id)?.messages.first { $0.role == .user })
        #expect(model.workspace.canRevertFiles(id, toBefore: message.id))

        #expect(await model.editMessage(message.id, in: id, revertingFiles: true))
        let session = try #require(model.sessions.session(id))
        #expect(session.draft == "mude o total")
        #expect(!session.messages.contains { $0.role != .system })
        #expect(session.messages.last?.text.contains("Arquivos revertidos para antes desta mensagem") == true)
    }

    @Test("editar só a conversa não mexe nos arquivos")
    func editingOnlyTheConversationKeepsTheFiles() async throws {
        let (model, id) = try await sessionWithOneTurn()
        let message = try #require(model.sessions.session(id)?.messages.first { $0.role == .user })
        #expect(await model.editMessage(message.id, in: id, revertingFiles: false))
        #expect(model.sessions.session(id)?.messages.contains { $0.text.contains("Arquivos revertidos") } == false)
    }

    @Test("commit com a mensagem gerada pelo agente aparece na conversa")
    func commitUsesTheGeneratedMessage() async throws {
        let (model, id) = try await sessionWithOneTurn()
        let message = try await model.workspace.generate(.commitMessage, for: id)
        #expect(message.hasPrefix("Ajusta o exemplo simulado"))
        try await model.workspace.commit(id, message: message)
        #expect(model.sessions.session(id)?.messages.last?.text == "Commit criado: Ajusta o exemplo simulado")
    }
}
