import AppKit
import Testing
import Domain
import Application
import TestSupport

/// Ligação do app com a troca de agente: gravação antes do envio, textos ocultados, nomes e fila.
@MainActor
@Suite("Troca de agente no app", .timeLimit(.minutes(1)))
struct AgentSwitchTests {
    private struct Setup {
        let store = GatedPersistence()
        let claude = FakeAccountAgent(id: "claude-code", displayName: "Claude Code")
        let codex = FakeAccountAgent(id: "codex", displayName: "Codex")
        let model: AppModel
        let id: SessionID

        @MainActor init() async throws {
            NSApplication.shared.setActivationPolicy(.prohibited)
            for (agent, name) in [(claude, "opus"), (codex, "gpt")] {
                agent.runtime.models = [ModelDescriptor(id: name, providerID: agent.providerID, displayName: name, vendor: "V", efforts: [],
                                                        defaultEffort: nil, speeds: [], isDefault: true)]
                agent.signIn("pessoa@exemplo.test")
            }
            model = AppModel(options: LaunchOptions(uiTesting: true, simulated: true, store: store, agents: [claude, codex]))
            await model.start()
            for agent in [claude, codex] { await model.connectors.run(.connect, on: agent.providerID) }
            await model.reloadCatalog()
            id = try #require(model.sessions.selectedSessionID)
            model.sessions.setSelection(id, AgentSelection(providerID: codex.providerID, modelID: "gpt"))
        }

        @MainActor func finish(_ agent: FakeAccountAgent, _ run: String) async {
            agent.runtime.emit(.accepted(runID: RunID(run), providerSessionRef: "ref-\(run)"))
            agent.runtime.emit(.messageCompleted("Pronto"))
            agent.runtime.emit(.completed)
            await model.sessions.waitUntilIdle(id)
        }

        @MainActor func say(_ text: String, to agent: FakeAccountAgent, count: Int) async {
            model.sessions.updateDraft(id, text)
            model.send()
            await agent.runtime.waitForRequests(count)
        }

        @MainActor func switchToClaude() { model.sessions.setSelection(id, AgentSelection(providerID: claude.providerID, modelID: "opus")) }
    }

    @Test("o envio com histórico já está gravado quando o agente recebe o pedido, e o aviso usa o nome do agente")
    func savedBeforeSending() async throws {
        let s = try await Setup()
        await s.say("primeira", to: s.codex, count: 1)
        await s.finish(s.codex, "a1")
        s.switchToClaude()
        await s.say("segunda", to: s.claude, count: 1)
        #expect(s.store.saved.last?.sessions.first { $0.id == s.id }?.handoffs.last?.state == .sending)
        await s.finish(s.claude, "b1")
        let notice = s.model.sessions.session(s.id)?.messages.last { $0.role == .system }?.text
        #expect(notice == "Agente trocado: Claude Code recebeu 2 mensagens do histórico.")
    }

    @Test("sem espaço para gravar, nada sai e o texto continua no compositor")
    func savingFails() async throws {
        let s = try await Setup()
        await s.say("primeira", to: s.codex, count: 1)
        await s.finish(s.codex, "a1")
        s.switchToClaude()
        s.store.failNext(20)
        s.model.sessions.updateDraft(s.id, "segunda")
        s.model.send()
        // Sem a ligação, o pedido sairia e o turno não terminaria: a espera tem limite.
        try await TestModel.waitUntil("fim do turno") {
            !s.model.sessions.isRunning(s.id) && s.model.sessions.session(s.id)?.lastError?.code == "handoff-not-saved"
        }
        #expect(s.claude.runtime.requests.isEmpty)
        #expect(s.model.sessions.session(s.id)?.draft == "segunda")
        s.store.failNext(0)
    }

    @Test("segredo num comando do histórico não vai para o outro agente")
    func commandsAreRedacted() async throws {
        let s = try await Setup()
        await s.say("primeira", to: s.codex, count: 1)
        s.codex.runtime.emit(.accepted(runID: RunID("a1"), providerSessionRef: "ref"))
        // Valor sintético montado em memória.
        let secret = "ghp_" + String(repeating: "a1", count: 18)
        s.codex.runtime.emit(.activityStarted(ActivityItem(id: "c", runID: RunID("a1"), kind: .command, title: "enviar --token \(secret)")))
        s.codex.runtime.emit(.activityCompleted(ActivityUpdate(id: "c", state: .completed)))
        s.codex.runtime.emit(.messageCompleted("Pronto"))
        s.codex.runtime.emit(.completed)
        await s.model.sessions.waitUntilIdle(s.id)
        s.switchToClaude()
        await s.say("segunda", to: s.claude, count: 1)
        let text = try #require(s.claude.runtime.requests.last?.text)
        let leaked = text.contains(secret)
        #expect(text.contains("executou enviar") && !leaked)
        await s.finish(s.claude, "b1")
    }

    @Test("a fila mostra o agente só da mensagem presa a outro")
    func queueLabel() async throws {
        let s = try await Setup()
        await s.say("primeira", to: s.codex, count: 1)
        s.codex.runtime.emit(.accepted(runID: RunID("a1"), providerSessionRef: "ref"))
        s.model.sessions.updateDraft(s.id, "para o Codex")
        s.model.send()
        var session = try #require(s.model.sessions.session(s.id))
        let queued = try #require(session.queuedMessages.first)
        #expect(s.model.queuedAgentLabel(queued, in: session) == nil)
        s.switchToClaude()
        session = try #require(s.model.sessions.session(s.id))
        #expect(s.model.queuedAgentLabel(queued, in: session) == "Codex")
        s.model.sessions.removeQueued(s.id, queued.id)
        s.codex.runtime.emit(.completed)
        await s.model.sessions.waitUntilIdle(s.id)
    }
}
