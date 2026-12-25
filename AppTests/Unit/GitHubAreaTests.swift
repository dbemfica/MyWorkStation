import Foundation
import Testing
import Domain
import Application

@MainActor
@Suite("Área do GitHub: ações")
struct GitHubAreaTests {
    static let gitHub = ConnectorID("github")

    func make() async throws -> (AppModel, SimulatedGitHubCLI) {
        let model = await TestModel.make(connecting: Self.gitHub)
        await model.gitHub.load()
        return (model, try #require(model.composition.simulatedGitHub))
    }

    func issue(_ number: Int, _ model: AppModel) throws -> RepositoryIssue {
        try #require(model.gitHub.issues.first { $0.number == number })
    }

    @Test("sem pasta do repositório, Implementar pede uma pasta e não cria sessão")
    func implementNeedsAFolder() async throws {
        let (model, _) = try await make()
        let before = model.sessions.sessionIDs
        #expect(await model.implementIssue(try issue(101, model)) == .needsFolder)
        #expect(model.sessions.sessionIDs == before)
    }

    @Test("com um projeto, Implementar cria a sessão ligada com o prompt em rascunho e não envia nada")
    func implementCreatesADraftSession() async throws {
        let (model, gh) = try await make()
        let project = model.sessions.createProject(directory: URL(fileURLWithPath: "/simulado/projeto"))
        guard case .opened(let id) = await model.implementIssue(try issue(101, model)) else { Issue.record("deveria abrir a sessão"); return }
        let session = try #require(model.sessions.session(id))
        #expect(session.projectID == project.id)
        #expect(session.title == "Implementar #101")
        #expect(session.linkedIssue == LinkedIssue(connector: Self.gitHub, repository: "exemplo/simulado", number: 101, title: "Exportar logs em JSON"))
        #expect(session.draft.contains("--format json"), "a descrição vai no rascunho")
        #expect(session.messages.isEmpty && session.status == .available)
        #expect(model.connectors.destination == .agents)
        #expect(gh.writes.isEmpty)
        #expect(model.gitHub.board(inSession: model.issuesInSession).issues(in: .active).map(\.number).contains(101))

        let count = model.sessions.sessionIDs.count
        #expect(await model.implementIssue(try issue(101, model)) == .opened(id), "a sessão existente é reaberta")
        #expect(model.sessions.sessionIDs.count == count)
    }

    @Test("com vários projetos do repositório, Implementar pede a escolha")
    func implementAsksWhichProject() async throws {
        let (model, _) = try await make()
        let a = model.sessions.createProject(directory: URL(fileURLWithPath: "/simulado/a"))
        let b = model.sessions.createProject(directory: URL(fileURLWithPath: "/simulado/b"))
        #expect(await model.implementIssue(try issue(101, model)) == .chooseProject([a, b]))
        guard case .opened(let id) = await model.implementIssue(try issue(101, model), in: b) else { Issue.record("deveria abrir"); return }
        #expect(model.sessions.session(id)?.projectID == b.id)
    }

    @Test("a pasta escolhida vira projeto; a de um projeto existente é reaproveitada")
    func implementInAChosenFolder() async throws {
        let (model, _) = try await make()
        let folder = URL(fileURLWithPath: "/simulado/nova")
        guard case .opened = await model.implementIssue(try issue(101, model), folder: folder) else { Issue.record("deveria abrir"); return }
        guard case .opened = await model.implementIssue(try issue(102, model), folder: folder) else { Issue.record("deveria abrir"); return }
        #expect(model.sessions.projects.count == 1)
    }

    @Test("sessão arquivada não deixa a issue ativa")
    func archivedSessionIsIgnored() async throws {
        let (model, _) = try await make()
        model.sessions.createProject(directory: URL(fileURLWithPath: "/simulado/projeto"))
        guard case .opened(let id) = await model.implementIssue(try issue(101, model)) else { Issue.record("deveria abrir"); return }
        model.sessions.archive(id)
        #expect(!model.issuesInSession.contains(101))
    }

    @Test("criar issue só grava depois da confirmação e só então apaga o rascunho")
    func creatingNeedsConfirmation() async throws {
        let (model, gh) = try await make()
        model.gitHub.promptText = "Nova tarefa #bug"
        #expect(model.gitHub.makePreview())
        model.requestIssueCreation()
        #expect(model.operations.awaitingConfirmation?.target == "exemplo/simulado")
        #expect(gh.writes.isEmpty)
        model.operations.dismiss()
        #expect(model.gitHub.draft != nil)

        gh.writeFailure = "HTTP 500"
        model.requestIssueCreation()
        await model.runConfirmed()
        #expect(model.gitHub.draft?.title == "Nova tarefa", "a falha mantém o rascunho")

        gh.writeFailure = nil
        model.requestIssueCreation()
        await model.runConfirmed()
        #expect(model.gitHub.draft == nil && model.gitHub.promptText.isEmpty)
        await model.gitHub.load()
        #expect(try issue(103, model).labels.map(\.name) == ["bug"])
    }

    @Test("editar, fechar e excluir pedem confirmação")
    func otherWritesNeedConfirmation() async throws {
        let (model, gh) = try await make()
        model.gitHub.open(.issue(101))
        await model.gitHub.loadDetail()
        model.gitHub.beginEdit()
        model.gitHub.edit?.title = "Outro título"
        model.requestIssueUpdate()
        #expect(gh.writes.isEmpty)
        await model.runConfirmed()
        #expect(model.gitHub.edit == nil)

        await model.gitHub.load()
        model.requestIssueState(try issue(101, model))
        await model.runConfirmed()
        await model.gitHub.load()
        #expect(try !issue(101, model).isOpen)

        model.requestIssueDeletion(try issue(101, model))
        #expect(model.operations.awaitingConfirmation?.isDestructive == true)
        await model.runConfirmed()
        #expect(model.gitHub.page == .issues)
        #expect(gh.writes.map { $0[1] } == ["edit", "close", "delete"])
    }

    @Test("conflito ao salvar mantém o texto")
    func conflictKeepsTheText() async throws {
        let (model, gh) = try await make()
        model.gitHub.open(.issue(101))
        await model.gitHub.loadDetail()
        model.gitHub.beginEdit()
        model.gitHub.edit?.title = "Meu título"
        _ = try await gh.run("gh", ["issue", "edit", "101", "--title", "De outra pessoa"], workingDirectory: nil, timeout: 1)
        model.requestIssueUpdate()
        await model.runConfirmed()
        #expect(model.gitHub.hasConflict)
        #expect(model.gitHub.edit?.title == "Meu título")
        await model.gitHub.keepEditOverCurrentVersion()
        model.requestIssueUpdate()
        await model.runConfirmed()
        await model.gitHub.load()
        #expect(try issue(101, model).title == "Meu título")
    }

    @Test("o repositório escolhido é lembrado, e desconectar limpa os dados")
    func repositoryIsRememberedAndDisconnectClears() async throws {
        let (model, _) = try await make()
        model.gitHub.select(repository: "exemplo/outro")
        #expect(model.preferences.gitHubRepository == "exemplo/outro")
        model.gitHub.select(repository: "exemplo/simulado")
        await model.gitHub.load()
        #expect(!model.gitHub.issues.isEmpty)
        await model.connectors.run(.disconnect, on: Self.gitHub)
        #expect(model.gitHub.issues.isEmpty)
        #expect(!model.connectors.railItems.contains { $0.id == "github.main" })
    }
}
