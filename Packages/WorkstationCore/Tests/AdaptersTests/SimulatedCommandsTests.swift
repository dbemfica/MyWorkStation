import Foundation
import Testing
import Domain
import Application
@testable import Adapters

/// `/clear`, `/fork`, `/compact` e `/goal` de ponta a ponta com o agente simulado.
@MainActor
@Suite("Agente simulado: comandos")
struct SimulatedCommandsTests {
    func make() -> (SessionsController, SessionID) {
        let agent = SimulatedAgentConnector()
        let c = SessionsController(runtimeResolver: { $0 == agent.providerID ? agent : nil })
        let id = c.createSession(project: "P")
        c.setSelection(id, AgentSelection(providerID: agent.providerID, modelID: "sim-rapido"))
        return (c, id)
    }

    func send(_ c: SessionsController, _ id: SessionID, _ text: String) async {
        c.updateDraft(id, text)
        #expect(c.submit(id))
        await c.waitUntilIdle(id)
    }

    @Test func simulatedAgentDeclaresCommands() {
        let caps = SimulatedAgentConnector().runtimeCapabilities
        #expect(caps.commands && caps.compact && caps.goal && caps.goalPause && caps.fork)
        #expect(caps.skillMention == .dollar)
    }

    @Test func clearThenSendStartsAFreshProviderSession() async {
        let (c, id) = make()
        await send(c, id, "oi")
        #expect(c.session(id)?.providerSessionRef != nil)
        await send(c, id, "/clear")
        #expect(c.session(id)?.providerSessionRef == nil)
        await send(c, id, "de novo")
        #expect(c.session(id)?.providerSessionRef != nil)
        #expect(c.session(id)?.messages.contains { $0.marker == .newProviderSession } == true)
    }

    @Test func forkContinuesFromTheSourceSession() async {
        let (c, id) = make()
        await send(c, id, "oi")
        let source = c.session(id)?.providerSessionRef
        await send(c, id, "/fork")
        let fork = try! #require(c.selectedSessionID)
        #expect(fork != id)
        await send(c, fork, "continue")
        let reply = c.session(fork)?.messages.last { $0.role == .agent }?.text ?? ""
        #expect(reply.contains("continuação de \(source ?? "?")"))
        #expect(c.session(fork)?.providerSessionRef != source)
    }

    @Test func compactAndGoalWork() async {
        let (c, id) = make()
        await send(c, id, "/compact")
        #expect(c.session(id)?.messages.contains { $0.text.contains("Contexto compactado") } == true)
        await send(c, id, "/goal testes passam")
        #expect(c.session(id)?.goal == SessionGoal(objective: "testes passam", status: .complete))
        await send(c, id, "/goal clear")
        #expect(c.session(id)?.goal == nil)
    }

    @Test func simulatedAgentAnnouncesACommandAndASkill() async {
        let (c, id) = make()
        await send(c, id, "oi")
        #expect(c.commandSuggestions(id, query: "rev").map(\.name) == ["revisar-simulado"])
        #expect(c.session(id)?.runtimeInfo?.skills == ["revisar-simulado"])
    }

    @Test func planModeProposesAndThenImplements() async {
        let (c, id) = make()
        #expect(SimulatedAgentConnector().runtimeCapabilities.planMode)
        await send(c, id, "/plan rodar o comando")
        #expect(c.session(id)?.planText?.contains("rodar o comando") == true)
        // Planejar não executa nada.
        #expect(c.session(id)?.activities.isEmpty == true)
        #expect(c.implementPlan(id))
        await c.waitUntilIdle(id)
        #expect(c.session(id)?.planProposal?.isPending == false)
        #expect(c.session(id)?.status == .completed)
    }
}
