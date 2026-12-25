import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Projetos locais")
struct LocalProjectsTests {
    @Test func sessionsShareProjectDirectoryAndStandaloneSessionsStayIndependent() async throws {
        let runtime = FakeAgentRuntime(providerID: ConnectorID("codex"))
        let controller = SessionsController(runtimeResolver: { _ in runtime })
        let directory = "/synthetic/Portal"
        let project = controller.createProject(directory: URL(fileURLWithPath: directory, isDirectory: true))
        #expect(project.name == "Portal")
        let first = try #require(controller.createSession(in: project.id))
        let second = try #require(controller.createSession(in: project.id))
        let standalone = controller.createSession()

        #expect(controller.session(first)?.projectID == project.id)
        #expect(controller.session(second)?.workingDirectory == directory)
        #expect(controller.session(standalone)?.projectID == nil)
        #expect(controller.session(standalone)?.workingDirectory == nil)

        controller.updateDraft(first, "Tarefa de exemplo")
        guard controller.send(first) else {
            Issue.record("O envio deveria usar o agente simulado.")
            return
        }
        await runtime.waitForRequests(1)
        #expect(runtime.requests.first?.workingDirectory == directory)
        runtime.emit(.accepted(runID: RunID("run"), providerSessionRef: nil))
        runtime.emit(.messageCompleted("Resposta de exemplo"))
        runtime.emit(.completed)
        await controller.waitUntilIdle(first)

        controller.updateDraft(first, "/fork")
        #expect(controller.send(first))
        #expect(controller.selectedSession?.id != first)
        #expect(controller.selectedSession?.projectID == project.id)
        #expect(controller.selectedSession?.workingDirectory == directory)
    }

    @Test func renameAndPersistenceUseProjectIdentityInsteadOfFolderName() throws {
        let controller = SessionsController(runtimeResolver: { _ in nil })
        let first = controller.createProject(directory: URL(fileURLWithPath: "/synthetic/one/Portal"))
        let second = controller.createProject(directory: URL(fileURLWithPath: "/synthetic/two/Portal"))
        let firstSession = try #require(controller.createSession(in: first.id))
        let secondSession = try #require(controller.createSession(in: second.id))
        controller.renameProject(first.id, name: "  Portal Interno  ")
        controller.renameProject(first.id, name: "  ")

        let state = PersistedState(sessions: controller.sessions, selectedSessionID: secondSession,
                                   preferences: Preferences(), projects: controller.projects)
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(PersistedState.self, from: data)
        let restored = SessionsController(runtimeResolver: { _ in nil })
        restored.restore(sessions: decoded.sessions, selected: decoded.selectedSessionID,
                         favorites: [], projects: decoded.projects)

        #expect(restored.projects.first { $0.id == first.id }?.name == "Portal Interno")
        #expect(restored.session(firstSession)?.project == "Portal Interno")
        #expect(restored.session(firstSession)?.workingDirectory == "/synthetic/one/Portal")
        #expect(restored.session(secondSession)?.project == "Portal")
        let newSession = try #require(restored.createSession(in: first.id))
        #expect(restored.session(newSession)?.project == "Portal Interno")
    }

    @Test func olderStateCanLoadWithoutProjects() throws {
        let state = try JSONDecoder().decode(PersistedState.self, from: Data(#"{"schemaVersion":2,"sessions":[]}"#.utf8))
        #expect(state.projects.isEmpty)
    }
}
