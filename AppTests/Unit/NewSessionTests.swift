import Foundation
import Testing
import Domain
import Application

@MainActor
@Suite("Nova sessão e novo projeto")
struct NewSessionTests {
    @Test("pedir uma sessão abre a escolha do projeto sem criar nada")
    func requestingASessionOnlyOpensTheSheet() async {
        let model = await TestModel.make()
        let before = model.sessions.sessionIDs
        model.requestNewSession()
        #expect(model.workspaceSheet?.id == WorkspaceSheet.newSession.id)
        #expect(model.sessions.sessionIDs == before)
    }

    @Test("a sessão nasce no projeto escolhido ou sem projeto")
    func sessionIsCreatedInTheChosenProject() async throws {
        let model = await TestModel.make()
        let project = model.sessions.createProject(directory: URL(fileURLWithPath: "/simulado/portal"), name: "Portal")
        model.newSession(in: project.id)
        #expect(model.sessions.selectedInfo?.projectID == project.id)
        #expect(model.sessions.selectedInfo?.project == "Portal")
        model.newSession()
        #expect(model.sessions.selectedInfo?.projectID == nil)
        #expect(model.sessions.selectedInfo?.project == "Sem projeto")
    }

    @Test("o projeto precisa de nome e pasta, e a pasta sugere o nome sem trocar o que foi escrito")
    func projectDraftNeedsNameAndFolder() {
        var draft = ProjectDraft()
        #expect(!draft.isComplete)
        draft.choose(URL(fileURLWithPath: "/simulado/portal"))
        #expect(draft.name == "portal" && draft.isComplete)
        draft.choose(URL(fileURLWithPath: "/simulado/site"))
        #expect(draft.name == "site")
        draft.name = "Meu site"
        draft.choose(URL(fileURLWithPath: "/simulado/outro"))
        #expect(draft.name == "Meu site")
        draft.name = "  "
        #expect(!draft.isComplete)
        #expect(!ProjectDraft(name: "Só nome").isComplete)
    }

    @Test("criar o projeto guarda nome e pasta e avisa; incompleto não cria")
    func creatingAProjectConfirmsWithAToast() async {
        let model = await TestModel.make()
        #expect(!model.createProject(ProjectDraft(name: "Portal")))
        #expect(model.sessions.projects.isEmpty)
        #expect(model.createProject(ProjectDraft(name: "Portal", folder: URL(fileURLWithPath: "/simulado/portal"))))
        #expect(model.sessions.projects.map(\.name) == ["Portal"])
        #expect(model.sessions.projects.first?.workingDirectory == "/simulado/portal")
        #expect(model.toast == "Projeto Portal criado.")
    }

    @Test("o leitor de tela ouve a duração ou o status do card")
    func cardStatusIsDescribed() {
        #expect(SessionCardStatus.duration(250, isNew: false).label == "Concluída em 4m")
        #expect(SessionCardStatus.badge(SessionBadge(kind: .approval)).label == "Aprovação")
    }
}
