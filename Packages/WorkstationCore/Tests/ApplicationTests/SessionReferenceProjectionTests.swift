import Foundation
import Observation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Referências da sessão na projeção")
struct SessionReferenceProjectionTests {
    @MainActor final class Counter { var count = 0 }

    private func observe(_ projection: SessionProjection, _ counter: Counter) {
        withObservationTracking { _ = projection.references } onChange: {
            MainActor.assumeIsolated {
                counter.count += 1
                // Volta a observar depois que o valor novo entra, para contar cada publicação.
                Task { @MainActor in self.observe(projection, counter) }
            }
        }
    }

    @Test("enviar publica uma vez; digitar e receber texto não publicam")
    func publishesOnlyOnMention() async throws {
        let runtime = FakeAgentRuntime(providerID: ConnectorID("codex"))
        let controller = SessionsController(runtimeResolver: { _ in runtime })
        controller.streamInterval = .milliseconds(1)
        let id = controller.createSession()
        let projection = try #require(controller.projection(id))
        let counter = Counter()
        observe(projection, counter)

        controller.updateDraft(id, "Faça AB#482")
        #expect(counter.count == 0 && projection.references.isEmpty)
        #expect(controller.send(id))
        await runtime.waitForRequests(1)
        #expect(projection.references.map(\.label) == ["AB#482"])
        #expect(counter.count == 1)

        runtime.emit(.accepted(runID: RunID("r"), providerSessionRef: nil))
        runtime.emit(.textDelta("Vi também AB#9"))
        for _ in 0..<400 where controller.session(id)?.messages.last?.text != "Vi também AB#9" { try await Task.sleep(for: .milliseconds(3)) }
        #expect(controller.session(id)?.messages.last?.text == "Vi também AB#9")
        controller.updateDraft(id, "AB#10")
        #expect(projection.references.map(\.label) == ["AB#482"])
        #expect(counter.count == 1)
        runtime.emit(.completed)
        await controller.waitUntilIdle(id)
        #expect(counter.count == 1)
    }

    @Test("sessão restaurada já traz as referências, e a issue de origem atualiza a lista")
    func restored() throws {
        var s = AgentSession(title: "T", project: "P", selection: AgentSelection(providerID: ConnectorID("codex"), modelID: "m"))
        s.messages = [Message(role: .user, text: "acme/loja#12")]
        let controller = SessionsController(runtimeResolver: { _ in nil })
        controller.restore(sessions: [s], selected: s.id, favorites: [])
        let projection = try #require(controller.projection(s.id))
        #expect(projection.references.map(\.label) == ["#12"])
        controller.setLinkedIssue(s.id, LinkedIssue(connector: RepositoryReference.gitHub, repository: "acme/loja", number: 3, title: "Origem"))
        #expect(projection.references.map(\.label) == ["#3", "#12"])
    }
}
