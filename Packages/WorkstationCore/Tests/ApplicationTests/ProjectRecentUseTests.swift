import Foundation
import Observation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Uso recente dos projetos")
struct ProjectRecentUseTests {
    @MainActor final class Clock { var now = Date(timeIntervalSince1970: 1_800_000_000) }
    @MainActor final class Counter { var value = 0 }

    private let runtime = FakeAgentRuntime(providerID: ConnectorID("codex"))
    private let clock = Clock()

    private func controller() -> SessionsController {
        let runtime = runtime, clock = clock
        runtime.capabilities.planMode = true
        let controller = SessionsController(runtimeResolver: { _ in runtime })
        // Cada leitura avança o relógio: dois usos nunca empatam.
        controller.now = { clock.now += 1; return clock.now }
        return controller
    }

    private func project(_ controller: SessionsController, _ name: String) -> LocalProject {
        controller.createProject(directory: URL(fileURLWithPath: "/sintetico/\(name)"))
    }

    private func order(_ controller: SessionsController) -> [String] { controller.projects.byRecentUse.map(\.name) }

    /// ABC com uma sessão e, depois dele, EFG como o último usado.
    private func pair() throws -> (SessionsController, LocalProject, LocalProject, SessionID) {
        let controller = controller()
        let abc = project(controller, "ABC"), efg = project(controller, "EFG")
        let id = try #require(controller.createSession(in: abc.id))
        controller.createSession(in: efg.id)
        #expect(order(controller) == ["EFG", "ABC"])
        return (controller, abc, efg, id)
    }

    private func start(_ controller: SessionsController, _ id: SessionID, _ text: String = "Pergunta sintética") async {
        let count = runtime.requests.count + 1
        controller.updateDraft(id, text)
        #expect(controller.submit(id))
        await runtime.waitForRequests(count)
        runtime.emit(.accepted(runID: RunID("run-\(count)"), providerSessionRef: nil))
    }

    @Test("criar projeto ou sessão põe o projeto em primeiro, sem mudar a ordem guardada")
    func creating() throws {
        let controller = controller()
        let abc = project(controller, "ABC")
        _ = project(controller, "EFG")
        #expect(order(controller) == ["EFG", "ABC"])
        _ = try #require(controller.createSession(in: abc.id))
        #expect(order(controller) == ["ABC", "EFG"])
        controller.createSession()
        #expect(order(controller) == ["ABC", "EFG"])
        #expect(controller.projects.map(\.name) == ["ABC", "EFG"])
    }

    @Test("enviar mensagem conta, também com o agente trabalhando")
    func sending() async throws {
        let (controller, _, efg, id) = try pair()
        await start(controller, id)
        #expect(order(controller) == ["ABC", "EFG"])
        controller.createSession(in: efg.id)
        controller.updateDraft(id, "Outra mensagem")
        #expect(controller.submit(id))
        #expect(order(controller) == ["ABC", "EFG"])
    }

    @Test("resposta do agente, fila automática, rascunho, abrir a sessão e renomear não contam")
    func passiveChanges() async throws {
        let (controller, abc, efg, id) = try pair()
        await start(controller, id)
        controller.updateDraft(id, "Na fila")
        #expect(controller.submit(id))
        controller.createSession(in: efg.id)
        runtime.emit(.messageCompleted("Resposta sintética"))
        runtime.emit(.completed)
        await runtime.waitForRequests(2)
        runtime.emit(.accepted(runID: RunID("run-2"), providerSessionRef: nil))
        runtime.emit(.completed)
        await controller.waitUntilIdle(id)
        controller.updateDraft(id, "Rascunho")
        controller.selectedSessionID = id
        controller.renameProject(abc.id, name: "ABC novo")
        #expect(order(controller) == ["EFG", "ABC novo"])
    }

    @Test("envio recusado não conta")
    func rejectedSend() throws {
        let (controller, _, _, id) = try pair()
        #expect(!controller.submit(id))
        #expect(order(controller) == ["EFG", "ABC"])
    }

    @Test("responder a uma aprovação conta")
    func approval() async throws {
        let (controller, _, efg, id) = try pair()
        await start(controller, id)
        let request = ApprovalRequest(id: "a", runID: RunID("run-1"), summary: "Executar", detail: nil)
        runtime.emit(.approvalRequested(request))
        await controller.waitForStatus(id, .awaitingAction)
        controller.createSession(in: efg.id)
        await controller.respond(id, approval: request, decision: .approve)
        #expect(order(controller) == ["ABC", "EFG"])
    }

    @Test("responder a uma pergunta conta, com o agente esperando ou não", arguments: [true, false])
    func question(isBlocking: Bool) async throws {
        let (controller, _, efg, id) = try pair()
        await start(controller, id)
        let request = QuestionRequest(id: "q", runID: RunID("run-1"), questions: [
            UserQuestion(id: "p", header: "Banco", text: "Qual banco?", options: [.init(id: "sqlite", label: "SQLite")]),
        ], acceptsReply: true, isBlocking: isBlocking)
        runtime.emit(.questionRequested(request))
        if !isBlocking { runtime.emit(.completed); await controller.waitUntilIdle(id) }
        else { await controller.waitForStatus(id, .awaitingAction) }
        controller.createSession(in: efg.id)
        await controller.respond(id, question: request, response: .reply("SQLite"))
        #expect(order(controller) == ["ABC", "EFG"])
    }

    @Test("mandar implementar o plano e bifurcar a conversa contam")
    func planAndFork() async throws {
        let (controller, _, efg, id) = try pair()
        await start(controller, id, "/plan corrigir a soma")
        runtime.emit(.planProposed("1. Ler"))
        runtime.emit(.completed)
        await controller.waitUntilIdle(id)
        controller.createSession(in: efg.id)
        #expect(controller.implementPlan(id))
        #expect(order(controller) == ["ABC", "EFG"])
        await runtime.waitForRequests(2)
        runtime.emit(.accepted(runID: RunID("run-2"), providerSessionRef: nil))
        runtime.emit(.messageCompleted("Pronto"))
        runtime.emit(.completed)
        await controller.waitUntilIdle(id)
        controller.createSession(in: efg.id)
        let answer = try #require(controller.session(id)?.messages.last { $0.role == .agent })
        #expect(controller.fork(id, from: answer.id))
        #expect(order(controller) == ["ABC", "EFG"])
    }

    @Test("a ordem sobrevive à exclusão das sessões e ao reinício")
    func persistence() throws {
        let (controller, abc, _, _) = try pair()
        let id = try #require(controller.createSession(in: abc.id))
        controller.deleteSession(id)
        #expect(order(controller) == ["ABC", "EFG"])
        let data = try JSONEncoder().encode(PersistedState(sessions: [], selectedSessionID: nil, preferences: Preferences(),
                                                           projects: controller.projects))
        let state = try JSONDecoder().decode(PersistedState.self, from: data)
        let restored = self.controller()
        restored.restore(sessions: state.sessions, selected: nil, favorites: [], projects: state.projects)
        #expect(restored.projects == controller.projects)
    }

    @Test("o estado antigo recebe a data das sessões; a data já gravada fica")
    func migration() {
        let selection = AgentSelection(providerID: ConnectorID("codex"), modelID: "fake")
        let date = clock.now
        var projects = ["nunca", "antigo", "recente", "gravado"].map { LocalProject(directory: URL(fileURLWithPath: "/sintetico/\($0)")) }
        projects[3].lastUsedAt = date
        let sessions = [(1, 10.0), (2, 20.0), (3, 30.0)].map { index, offset in
            var session = AgentSession(title: "Sintética", project: "", selection: selection, projectID: projects[index].id)
            session.createdAt = date.addingTimeInterval(offset)
            return session
        }
        let controller = controller()
        controller.restore(sessions: sessions, selected: nil, favorites: [], projects: projects)
        #expect(order(controller) == ["recente", "antigo", "gravado", "nunca"])
    }

    @Test("digitar e receber texto não publicam os projetos")
    func publications() async throws {
        let (controller, _, _, id) = try pair()
        await start(controller, id)
        let counter = Counter()
        withObservationTracking { _ = controller.projects } onChange: { MainActor.assumeIsolated { counter.value += 1 } }
        controller.updateDraft(id, "a")
        controller.updateDraft(id, "ab")
        runtime.emit(.textDelta("Trecho"))
        runtime.emit(.messageCompleted("Trecho sintético"))
        runtime.emit(.completed)
        await controller.waitUntilIdle(id)
        #expect(counter.value == 0)
        controller.updateDraft(id, "Outra")
        #expect(controller.submit(id))
        #expect(counter.value == 1)
    }
}
