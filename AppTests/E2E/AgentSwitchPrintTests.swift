import AppKit
import SwiftUI
import Testing
import Domain
import Application
import TestSupport

/// Gera imagens da troca de agente para revisão visual, com agentes e dados sintéticos. Precisa da tela montada porque
/// mostra a conversa inteira. Só roda quando a pasta de saída é informada em `TEST_RUNNER_MW_PRINTS`.
@MainActor
@Suite("Prints da troca de agente", .serialized, .enabled(if: ProcessInfo.processInfo.environment["MW_PRINTS"] != nil))
struct AgentSwitchPrintTests {
    @MainActor
    private final class Stage {
        let app: HeadlessApp
        let codex: FakeAccountAgent, claude: FakeAccountAgent
        let output: URL
        let id: SessionID
        private var run = 0

        init(app: HeadlessApp, codex: FakeAccountAgent, claude: FakeAccountAgent, output: URL, id: SessionID) {
            (self.app, self.codex, self.claude, self.output, self.id) = (app, codex, claude, output, id)
        }

        var sessions: SessionsController { app.model.sessions }

        func use(_ agent: FakeAccountAgent, account: AccountID? = nil) {
            sessions.setSelection(id, AgentSelection(providerID: agent.providerID, accountID: account,
                                                     modelID: agent === codex ? "gpt-5.5" : "opus", effort: "high"))
        }

        /// Envia e espera o pedido chegar ao agente.
        func say(_ text: String, to agent: FakeAccountAgent) async throws {
            let count = agent.runtime.requests.count
            sessions.updateDraft(id, text)
            #expect(sessions.send(id))
            try await app.waitUntil("pedido no agente") { agent.runtime.requests.count > count }
        }

        func accept(_ agent: FakeAccountAgent) {
            run += 1
            agent.runtime.emit(.accepted(runID: RunID("turno-\(run)"), providerSessionRef: agent === codex ? "sessao-codex" : "sessao-claude"))
        }

        func reply(_ agent: FakeAccountAgent, _ text: String) async {
            accept(agent)
            agent.runtime.emit(.delivery(.received))
            agent.runtime.emit(.messageCompleted(text))
            agent.runtime.emit(.completed)
            await sessions.waitUntilIdle(id)
        }

        func turn(_ agent: FakeAccountAgent, _ text: String, _ reply: String) async throws {
            try await say(text, to: agent)
            await self.reply(agent, reply)
        }

        func shoot(_ name: String) async throws {
            for _ in 0..<20 { try await Task.sleep(for: .milliseconds(50)); app.window.contentView?.layoutSubtreeIfNeeded() }
            try app.snapshot(scale: 2).write(to: output.appendingPathComponent("troca-\(name).png"))
        }
    }

    private func run(height: CGFloat = 860, account: Bool = false, _ body: (Stage) async throws -> Void) async throws {
        let output = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MW_PRINTS"]))
        func agent(_ id: String, _ name: String, _ model: String, _ title: String, _ vendor: String) -> FakeAccountAgent {
            let agent = FakeAccountAgent(id: id, displayName: name)
            agent.runtime.models = [ModelDescriptor(id: model, providerID: ConnectorID(id), displayName: title, vendor: vendor,
                                                    efforts: ["low", "high"], defaultEffort: "high", speeds: [], isDefault: true)]
            agent.signIn("pessoal@exemplo.test")
            return agent
        }
        let codex = agent("codex", "Codex", "gpt-5.5", "GPT-5.5", "OpenAI")
        let claude = agent("claude-code", "Claude Code", "opus", "Opus 5.6", "Anthropic")
        try await HeadlessApp.run(size: CGSize(width: 1280, height: height), agents: [codex, claude]) { app in
            for agent in [codex, claude] { await app.model.connectors.run(.connect, on: agent.providerID) }
            if account { _ = try await app.model.accounts.add(to: claude.providerID, name: "Empresa") }
            await app.model.reloadCatalog()
            app.model.connectors.navigate(to: .agents)
            let id = try #require(app.model.sessions.selectedSessionID)
            let stage = Stage(app: app, codex: codex, claude: claude, output: output, id: id)
            stage.use(codex)
            try await body(stage)
        }
    }

    private let plan = "Defina o formato de exportação dos relatórios"
    private let decision = "Sugiro CSV com separador `;` e datas em ISO 8601."

    @Test func firstTrip() async throws {
        try await run { s in
            try await s.turn(s.codex, plan, decision)
            try await s.turn(s.codex, "Pode ser. Anote também o limite de linhas", "Anotado: até 50 mil linhas por arquivo.")
            s.use(s.claude)
            try await s.shoot("1-ida-antes-do-envio")
            try await s.turn(s.claude, "Escreva os testes da exportação", "Criei os testes com o separador `;`, as datas em ISO 8601 e o limite de 50 mil linhas.")
            try await s.shoot("2-ida-depois-do-envio")
            s.use(s.codex)
            try await s.shoot("3-volta-antes-do-envio")
            try await s.turn(s.codex, "Implemente para os testes passarem", "Implementei a exportação e os testes escritos pelo Claude Code passaram.")
            try await s.shoot("4-volta-depois-do-envio")
        }
    }

    @Test func omissions() async throws {
        try await run { s in
            for n in 1...9 {
                try await s.turn(s.codex, "Revise a parte \(n)", "Parte \(n): " + String(repeating: "observação sintética sobre o relatório. ", count: 40))
            }
            s.use(s.claude)
            try await s.turn(s.claude, "Resuma as decisões", "Resumi as decisões que recebi.")
            try await s.shoot("5-itens-omitidos")
        }
    }

    /// O exemplo da issue, com a conversa salva e reaberta no fim.
    @Test func sixTurns() async throws {
        try await run(height: 1700) { s in
            try await s.turn(s.codex, plan, decision)
            try await s.turn(s.codex, "Qual o limite de linhas?", "50 mil linhas por arquivo.")
            s.use(s.claude)
            try await s.turn(s.claude, "Escreva os testes", "Criei os testes com as decisões acima.")
            try await s.turn(s.claude, "Cubra o arquivo vazio", "Acrescentei o caso do arquivo vazio.")
            s.use(s.codex)
            try await s.turn(s.codex, "Implemente", "Implementei, inclusive o arquivo vazio.")
            s.use(s.claude)
            try await s.turn(s.claude, "Revise a implementação", "Revisei: segue o formato combinado.")
            let saved = PersistedState(sessions: s.sessions.sessions, selectedSessionID: s.id, preferences: Preferences())
            let state = try JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(saved)).preparedForRestore()
            s.sessions.restore(sessions: state.sessions, selected: s.id, favorites: [])
            try await s.shoot("6-seis-turnos-apos-reabrir")
        }
    }

    @Test func queue() async throws {
        try await run { s in
            try await s.turn(s.codex, plan, decision)
            try await s.say("Implemente a exportação", to: s.codex)
            s.accept(s.codex)
            s.codex.runtime.emit(.textDelta("Começando pela leitura dos relatórios."))
            try await s.app.waitUntil("turno em andamento") { s.sessions.session(s.id)?.activeRunID != nil }
            s.sessions.updateDraft(s.id, "Depois, rode os testes")
            #expect(s.sessions.submit(s.id))
            s.use(s.claude)
            s.sessions.updateDraft(s.id, "Revise o que o Codex fez")
            #expect(s.sessions.submit(s.id))
            try await s.shoot("7-fila-com-outro-agente")
            for message in s.sessions.session(s.id)?.queuedMessages ?? [] { s.sessions.removeQueued(s.id, message.id) }
            s.codex.runtime.emit(.completed)
            await s.sessions.waitUntilIdle(s.id)
        }
    }

    @Test func refusedResume() async throws {
        try await run { s in
            try await s.turn(s.codex, plan, decision)
            s.use(s.claude)
            try await s.turn(s.claude, "Escreva os testes", "Criei os testes.")
            s.use(s.codex)
            try await s.say("Implemente", to: s.codex)
            let count = s.codex.runtime.requests.count
            s.codex.runtime.emit(.delivery(.resumeRefused))
            s.codex.runtime.emit(.failed(NormalizedError(code: "x", message: "Sessão inexistente")))
            try await s.app.waitUntil("sessão nova") { s.codex.runtime.requests.count > count }
            await s.reply(s.codex, "Implementei a partir do histórico recebido.")
            try await s.shoot("8-retomada-recusada")
        }
    }

    @Test func uncertainDelivery() async throws {
        try await run { s in
            try await s.turn(s.codex, plan, decision)
            s.use(s.claude)
            try await s.say("Escreva os testes", to: s.claude)
            s.accept(s.claude)
            s.claude.runtime.emit(.delivery(.sending))
            s.claude.runtime.emit(.failed(NormalizedError(code: "claude-closed", message: "O processo do Claude Code foi encerrado.",
                                                          recovery: "Teste a conexão em Configurações.")))
            await s.sessions.waitUntilIdle(s.id)
            try await s.shoot("9-entrega-incerta")
        }
    }

    @Test func severalAccounts() async throws {
        try await run(account: true) { s in
            try await s.turn(s.codex, plan, decision)
            s.use(s.claude)
            try await s.turn(s.claude, "Escreva os testes", "Criei os testes.")
            try await s.shoot("10-duas-contas")
        }
    }
}
