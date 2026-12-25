import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Encerramento do agente ao apagar a sessão")
struct SessionRemovalTests {
    private func settle(_ condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(3)) }
    }

    @Test("apagar avisa todos os agentes que a sessão usou, uma vez, e nenhuma outra sessão")
    func deletingClosesEveryAgentOfTheSession() async {
        let a = FakeAgentRuntime(providerID: ConnectorID("a")), b = FakeAgentRuntime(providerID: ConnectorID("b"))
        let unused = FakeAgentRuntime(providerID: ConnectorID("c"))
        let runtimes = [a.providerID: a, b.providerID: b, unused.providerID: unused]
        let controller = SessionsController(runtimeResolver: { runtimes[$0] })
        let old = AgentSelection(providerID: a.providerID, modelID: "m"), current = AgentSelection(providerID: b.providerID, modelID: "m")
        // Começou no agente A e trocou para o B: os dois podem ter processo aberto.
        var session = AgentSession(title: "S", project: "P", selection: current)
        session.messages = [Message(role: .user, text: "oi", selection: old), Message(role: .user, text: "e agora", selection: current)]
        let other = AgentSession(title: "Outra", project: "P", selection: current)
        controller.restore(sessions: [session, other], selected: other.id, favorites: [])
        controller.deleteSession(session.id)
        await settle { !a.closed.isEmpty && !b.closed.isEmpty }
        #expect(a.closed == [session.id])
        #expect(b.closed == [session.id])
        #expect(unused.closed.isEmpty)
    }
}
