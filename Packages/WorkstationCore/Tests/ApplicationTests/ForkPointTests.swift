import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Ponto da bifurcação")
struct ForkPointTests {
    private func conversation(checkpoints: Bool) async -> (SessionsController, SessionID) {
        let runtime = FakeAgentRuntime(providerID: ConnectorID("a"))
        runtime.capabilities = AgentRuntimeCapabilities(fork: true)
        let c = SessionsController(runtimeResolver: { $0 == runtime.providerID ? runtime : nil })
        let id = c.createSession(project: "P", workingDirectory: "/tmp/p")
        c.setSelection(id, AgentSelection(providerID: runtime.providerID, modelID: "m"))
        for turn in 1...2 {
            c.updateDraft(id, "pergunta \(turn)")
            #expect(c.submit(id))
            await runtime.waitForRequests(turn)
            runtime.emit(.accepted(runID: RunID("r\(turn)"), providerSessionRef: "ref"))
            runtime.emit(.messageCompleted("resposta \(turn)"))
            if checkpoints { runtime.emit(.checkpoint("p\(turn)")) }
            runtime.emit(.completed)
            await c.waitUntilIdle(id)
        }
        return (c, id)
    }

    private func fork(_ c: SessionsController, _ id: SessionID, reply: Int) throws -> AgentSession {
        let message = try #require(c.session(id)?.messages.first { $0.text == "resposta \(reply)" })
        #expect(c.fork(id, from: message.id))
        return try #require(c.selectedSession)
    }

    /// Sem ponto de retorno, o provedor copiaria também o que veio depois da resposta escolhida.
    @Test func olderReplyWithoutCheckpointUsesTheSummary() async throws {
        let (c, id) = await conversation(checkpoints: false)
        let copy = try fork(c, id, reply: 1)
        #expect(copy.forkSourceRef == nil)
        #expect(copy.pendingHandoff)
    }

    @Test func lastReplyOrCheckpointKeepsTheProviderFork() async throws {
        let (c, id) = await conversation(checkpoints: false)
        #expect(try fork(c, id, reply: 2).forkSourceRef == "ref")
        let (d, other) = await conversation(checkpoints: true)
        let copy = try fork(d, other, reply: 1)
        #expect(copy.forkSourceRef == "ref")
        #expect(copy.forkSourceRunID == RunID("p1"))
    }
}
