import Foundation
import Testing
import Domain

@Suite("Cor do projeto")
struct ProjectColorTests {
    private func project(_ name: String, _ color: ProjectColor?) -> LocalProject {
        LocalProject(directory: URL(fileURLWithPath: "/sintetico/\(name)"), color: color)
    }

    @Test("são 16 cores")
    func palette() {
        #expect(ProjectColor.allCases.count == 16)
    }

    @Test("a sugestão é a primeira cor livre; com todas em uso, a menos usada")
    func suggestion() {
        let all = ProjectColor.allCases
        #expect(ProjectColor.suggested(for: []) == all[0])
        #expect(ProjectColor.suggested(for: [project("a", all[0]), project("b", all[2]), project("c", nil)]) == all[1])
        let everyColor = all.map { project($0.rawValue, $0) }
        #expect(ProjectColor.suggested(for: everyColor) == all[0])
        #expect(ProjectColor.suggested(for: everyColor + [project("x", all[0])]) == all[1])
    }

    @Test("cor ausente ou desconhecida não impede a leitura do projeto")
    func decodingToleratesMissingAndUnknownColors() throws {
        let id = UUID().uuidString
        for extra in ["", #","color":"cor-do-futuro""#, #","color":7"#, #","color":null"#] {
            let json = #"{"id":{"rawValue":"\#(id)"},"name":"Portal","workingDirectory":"/sintetico/portal"\#(extra)}"#
            let project = try JSONDecoder().decode(LocalProject.self, from: Data(json.utf8))
            #expect(project.name == "Portal" && project.workingDirectory == "/sintetico/portal" && project.color == nil)
        }
        let saved = project("portal", ProjectColor.allCases[3])
        #expect(try JSONDecoder().decode(LocalProject.self, from: JSONEncoder().encode(saved)) == saved)
    }

    @Test("ao editar, trocar a pasta não troca o nome")
    func editingKeepsTheName() {
        var draft = ProjectDraft(project: project("portal", ProjectColor.allCases[4]))
        #expect(draft.name == "portal" && draft.color == ProjectColor.allCases[4] && draft.folder?.path == "/sintetico/portal")
        draft.choose(URL(fileURLWithPath: "/sintetico/outra"))
        #expect(draft.name == "portal" && draft.folder?.path == "/sintetico/outra")
        #expect(draft.isComplete)
    }
}
