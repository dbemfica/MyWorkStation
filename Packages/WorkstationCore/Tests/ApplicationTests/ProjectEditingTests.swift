import Foundation
import Observation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Edição de projetos")
struct ProjectEditingTests {
    private let runtime = FakeAgentRuntime(providerID: ConnectorID("codex"))
    private func controller() -> SessionsController {
        let runtime = runtime
        return SessionsController(runtimeResolver: { _ in runtime })
    }
    private func url(_ name: String) -> URL { URL(fileURLWithPath: "/sintetico/\(name)") }

    /// Um turno concluído, com a referência da conversa no provedor.
    private func converse(_ controller: SessionsController, _ id: SessionID, requests: Int) async {
        controller.updateDraft(id, "Pergunta sintética")
        #expect(controller.send(id))
        await runtime.waitForRequests(requests)
        runtime.emit(.accepted(runID: RunID("run-\(requests)"), providerSessionRef: "ref-antiga"))
        runtime.emit(.messageCompleted("Resposta sintética"))
        runtime.emit(.completed)
        await controller.waitUntilIdle(id)
    }

    @Test("o projeto nasce com a cor escolhida ou com a primeira livre")
    func creationColors() {
        let controller = controller()
        #expect(controller.createProject(directory: url("a"), color: .red).color == .red)
        #expect(controller.createProject(directory: url("b")).color == ProjectColor.allCases[0])
        #expect(controller.createProject(directory: url("c")).color == ProjectColor.allCases[1])
        #expect(controller.projectColors.count == 3)
        #expect(controller.projectColors[controller.projects[0].id] == .red)
    }

    @Test("a cor é gravada, e projetos antigos recebem cores distintas ao restaurar")
    func restoringColors() throws {
        let old = [LocalProject(directory: url("a")), LocalProject(directory: url("b"), color: ProjectColor.allCases[0]),
                   LocalProject(directory: url("c"))]
        let data = try JSONEncoder().encode(PersistedState(sessions: [], selectedSessionID: nil, preferences: Preferences(), projects: old))
        let state = try JSONDecoder().decode(PersistedState.self, from: data)
        let controller = controller()
        controller.restore(sessions: [], selected: nil, favorites: [], projects: state.projects)
        #expect(controller.projects.map(\.color) == [ProjectColor.allCases[1], ProjectColor.allCases[0], ProjectColor.allCases[2]])
    }

    @Test("trocar a pasta leva as sessões do projeto, e o próximo turno começa outra conversa com um resumo")
    func movingTheFolder() async throws {
        let controller = controller()
        let project = controller.createProject(directory: url("antiga"), name: "Portal")
        let other = controller.createProject(directory: url("outro"))
        let used = try #require(controller.createSession(in: project.id))
        let unused = try #require(controller.createSession(in: project.id))
        let outside = try #require(controller.createSession(in: other.id))
        await converse(controller, used, requests: 1)
        await converse(controller, outside, requests: 2)
        controller.mutate(used) { $0.runtimeInfo = RuntimeSessionInfo(workingDirectory: "/sintetico/antiga") }

        var draft = ProjectDraft(project: project)
        draft.name = "  Portal novo "
        draft.color = .red
        draft.choose(url("nova"))
        #expect(controller.updateProject(project.id, with: draft) == .saved)

        let saved = try #require(controller.projects.first { $0.id == project.id })
        #expect(saved.name == "Portal novo" && saved.color == .red && saved.workingDirectory == "/sintetico/nova")
        for id in [used, unused] {
            #expect(controller.info(id)?.project == "Portal novo")
            #expect(controller.info(id)?.workingDirectory == "/sintetico/nova")
        }
        let moved = try #require(controller.session(used))
        #expect(moved.providerSessionRef == nil && moved.pendingHandoff && moved.runtimeInfo?.workingDirectory == nil)
        #expect(moved.messages.last?.role == .system)
        #expect(controller.session(unused)?.messages.isEmpty == true)
        #expect(controller.session(unused)?.pendingHandoff == false)
        #expect(controller.session(outside)?.workingDirectory == "/sintetico/outro")
        #expect(controller.session(outside)?.providerSessionRef == "ref-antiga")

        await converse(controller, used, requests: 3)
        let request = try #require(runtime.requests.last)
        #expect(request.workingDirectory == "/sintetico/nova")
        #expect(request.providerSessionRef == nil && request.forkFromRef == nil)
        #expect(request.text.contains("Resposta sintética"), "o turno leva o resumo da conversa")
        #expect(runtime.closed.contains(used) && !runtime.closed.contains(outside))
    }

    @Test("mudar só nome ou cor preserva a conversa do agente")
    func renamingKeepsTheConversation() async throws {
        let controller = controller()
        let project = controller.createProject(directory: url("portal"))
        let id = try #require(controller.createSession(in: project.id))
        await converse(controller, id, requests: 1)
        let messages = controller.session(id)?.messages
        var draft = ProjectDraft(project: project)
        draft.name = "Outro nome"
        draft.color = .gray
        #expect(controller.updateProject(project.id, with: draft) == .saved)
        #expect(controller.session(id)?.providerSessionRef == "ref-antiga")
        #expect(controller.session(id)?.messages == messages)
        #expect(controller.info(id)?.project == "Outro nome")
    }

    @Test("com sessão em execução, a troca de pasta é recusada sem mudar nada; nome e cor podem mudar")
    func runningSessionBlocksTheFolder() async throws {
        let controller = controller()
        let project = controller.createProject(directory: url("antiga"), name: "Portal", color: .blue)
        let id = try #require(controller.createSession(in: project.id))
        controller.updateDraft(id, "Pergunta sintética")
        #expect(controller.send(id))
        await runtime.waitForRequests(1)

        var draft = ProjectDraft(project: project)
        draft.name = "Outro"
        draft.color = .red
        #expect(controller.updateProject(project.id, with: draft) == .saved)
        let before = controller.projects
        draft.name = "Terceiro"
        draft.choose(url("nova"))
        #expect(controller.updateProject(project.id, with: draft) == .sessionActive)
        #expect(controller.projects == before)
        #expect(controller.session(id)?.workingDirectory == "/sintetico/antiga")
        #expect(controller.session(id)?.project == "Outro")

        runtime.emit(.completed)
        await controller.waitUntilIdle(id)
        #expect(controller.updateProject(project.id, with: draft) == .saved)
    }

    @Test("formulário incompleto ou projeto inexistente não salva")
    func invalidEdits() {
        let controller = controller()
        let project = controller.createProject(directory: url("portal"))
        var draft = ProjectDraft(project: project)
        #expect(controller.updateProject(ProjectID(), with: draft) == .invalid)
        draft.name = "  "
        #expect(controller.updateProject(project.id, with: draft) == .invalid)
        #expect(controller.projects == [project])
    }

    @Test("digitar não avisa quem lê as cores dos projetos")
    func typingDoesNotPublishColors() throws {
        let controller = controller()
        let project = controller.createProject(directory: url("portal"))
        let id = try #require(controller.createSession(in: project.id))
        @MainActor final class Counter { var value = 0 }
        let counter = Counter()
        withObservationTracking { _ = controller.projectColors } onChange: { MainActor.assumeIsolated { counter.value += 1 } }
        controller.updateDraft(id, "a")
        controller.appendSystemMessage(id, "Aviso sintético")
        #expect(counter.value == 0)
        var draft = ProjectDraft(project: project)
        draft.color = .gray
        _ = controller.updateProject(project.id, with: draft)
        #expect(counter.value == 1)
    }
}
