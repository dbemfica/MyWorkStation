import Foundation
import Testing
import Domain
import Application

@MainActor
@Suite("Cor e edição de projetos")
struct ProjectEditingTests {
    private func url(_ name: String) -> URL { URL(fileURLWithPath: "/simulado/\(name)") }

    @Test("criar guarda a cor escolhida")
    func creatingKeepsTheColor() async {
        let model = await TestModel.make()
        #expect(model.createProject(ProjectDraft(name: "Portal", folder: url("portal"), color: .red)))
        #expect(model.sessions.projects.first?.color == .red)
    }

    @Test("editar salva, avisa e leva junto o filtro da lista e a pasta do Git", .timeLimit(.minutes(1)))
    func editingUpdatesDependents() async throws {
        let model = await TestModel.make()
        let project = model.sessions.createProject(directory: url("antiga"), name: "Portal")
        model.newSession(in: project.id)
        model.newSession()
        model.sessionFilter.project = "Portal"
        await model.git.selectProject(project.workingDirectory)
        var draft = ProjectDraft(project: project)
        draft.name = "Portal novo"
        draft.choose(url("nova"))
        #expect(model.updateProject(project.id, with: draft) == .saved)
        #expect(model.toast == "Projeto Portal novo atualizado.")
        #expect(model.sessionFilter.project == "Portal novo")
        while model.git.projectDirectory != "/simulado/nova" { await Task.yield() }
    }

    @Test("o filtro continua no nome antigo se outro projeto ainda o usa, e o Git de outra pasta não muda")
    func unrelatedStateIsKept() async {
        let model = await TestModel.make()
        let first = model.sessions.createProject(directory: url("a"), name: "Portal")
        let second = model.sessions.createProject(directory: url("b"), name: "Portal")
        model.newSession(in: first.id)
        model.newSession(in: second.id)
        model.sessionFilter.project = "Portal"
        await model.git.selectProject("/simulado/b")
        var draft = ProjectDraft(project: first)
        draft.name = "Outro"
        draft.choose(url("c"))
        #expect(model.updateProject(first.id, with: draft) == .saved)
        #expect(model.sessionFilter.project == "Portal")
        #expect(model.git.projectDirectory == "/simulado/b")
    }

    @Test("edição recusada não avisa que salvou")
    func refusedEditIsSilent() async {
        let model = await TestModel.make()
        let project = model.sessions.createProject(directory: url("a"))
        var draft = ProjectDraft(project: project)
        draft.name = " "
        #expect(model.updateProject(project.id, with: draft) == .invalid)
        #expect(model.toast == nil)
    }

    @Test("cada cor tem nome e tom próprios")
    func colorsAreDistinct() {
        #expect(Set(ProjectColor.allCases.map(\.label)).count == ProjectColor.allCases.count)
        #expect(Set(ProjectColor.allCases.map(\.color)).count == ProjectColor.allCases.count)
    }
}
