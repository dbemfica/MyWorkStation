import AppKit
import Testing
import Domain
@testable import Application
import TestSupport

/// Gera imagens dos comandos personalizados para revisão visual, com agentes e dados sintéticos. Precisa da tela montada
/// porque mostra a janela inteira. Só roda quando a pasta de saída é informada em `TEST_RUNNER_MW_PRINTS`.
@MainActor
@Suite("Prints dos comandos personalizados", .serialized, .enabled(if: ProcessInfo.processInfo.environment["MW_PRINTS"] != nil))
struct CommandsPrintTests {
    private func shoot(_ app: HeadlessApp, _ name: String) async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MW_PRINTS"]))
        for _ in 0..<12 { try await Task.sleep(for: .milliseconds(40)); app.window.contentView?.layoutSubtreeIfNeeded() }
        try app.snapshot(scale: 2).write(to: folder.appendingPathComponent("comandos-\(name).png"))
    }

    private let clean = CustomCommand(name: "clean", prompt: "Remova arquivos temporários e confira se a árvore do Git está limpa.")
    private let summary = CustomCommand(name: "resumir", prompt: "Resuma o que foi feito em até cinco tópicos.\nTermine com os próximos passos.")
    private var review: CustomCommand {
        CustomCommand(name: "codereview", prompt: "Revise as mudanças desta branch.\nProcure erros de lógica, casos sem teste e riscos de segurança.",
                      before: [CommandStep(.app("context")), CommandStep(.custom(clean.id))],
                      after: [CommandStep(.agent(ConnectorID("claude-code"), "security-review"), arguments: "só os arquivos alterados"), CommandStep(.custom(summary.id))])
    }
    private var commands: [CustomCommand] { [clean, summary, review] }

    private func settings(width: Int = 1240, height: Int = 900, commands: [CustomCommand], language: InterfaceLanguage = .portuguese,
                          _ body: (HeadlessApp) async throws -> Void) async throws {
        let claude = FakeAccountAgent(id: "claude-code", displayName: "Claude Code")
        claude.signIn("pessoa@exemplo.test")
        try await HeadlessApp.run(size: CGSize(width: width, height: height), agents: [claude], language: language) { app in
            app.model.updatePreferences { $0.customCommands = commands }
            app.model.connectors.navigate(to: .settings)
            app.model.settingsSection = .commands
            try await body(app)
        }
    }

    @Test(arguments: [720, 1240])
    func section(width: Int) async throws {
        try await settings(width: width, commands: []) { try await shoot($0, "01-vazia-\(width)") }
        try await settings(width: width, commands: commands) { try await shoot($0, "02-lista-\(width)") }
        try await settings(width: width, commands: [CustomCommand(name: "restart", prompt: "Nome que o app passou a usar.")] + commands) {
            try await shoot($0, "03-conflito-\(width)")
        }
        try await settings(width: width, commands: commands, language: .english) { try await shoot($0, "04-ingles-\(width)") }
    }

    @Test func form() async throws {
        try await settings(commands: commands) { app in
            app.model.workspaceSheet = .customCommand(nil)
            try await shoot(app, "05-formulario-novo")
            try await app.fill("command-name", "Resumir")
            try await shoot(app, "06-formulario-erro-de-nome")
        }
        try await settings(commands: commands) { app in
            app.model.workspaceSheet = .customCommand(app.model.preferences.customCommands[2])
            try await shoot(app, "07-formulario-editando")
        }
        try await settings(commands: commands) { app in
            var summary = summary
            summary.before = [CommandStep(.custom(app.model.preferences.customCommands[2].id))]
            app.model.workspaceSheet = .customCommand(summary)
            try await shoot(app, "08-formulario-ciclo")
        }
    }

    @Test func removal() async throws {
        try await settings(commands: commands) { app in
            try await app.press("Remover o comando /codereview")
            try await shoot(app, "09-remover-confirmacao")
        }
        try await settings(commands: commands) { app in
            try await app.press("Remover o comando /resumir")
            try await shoot(app, "10-remover-em-uso")
        }
    }

    // MARK: Conversa

    private struct Stage {
        let app: HeadlessApp, agent: FakeAccountAgent, id: SessionID
        @MainActor var sessions: SessionsController { app.model.sessions }

        @MainActor func submit(_ text: String) {
            sessions.updateDraft(id, text)
            #expect(sessions.submit(id))
        }
        @MainActor func accept(_ n: Int) async throws {
            try await app.waitUntil("pedido \(n)") { agent.runtime.requests.count == n }
            agent.runtime.emit(.accepted(runID: RunID("turno-\(n)"), providerSessionRef: "sessao"))
            try await app.waitUntil("turno \(n)") { sessions.session(id)?.activeRunID == RunID("turno-\(n)") }
        }
        @MainActor func finish(_ n: Int, _ text: String) async throws {
            try await accept(n)
            agent.runtime.emit(.messageCompleted(text))
            agent.runtime.emit(.completed)
        }
    }

    private func conversation(_ body: (Stage) async throws -> Void) async throws {
        let claude = FakeAccountAgent(id: "claude-code", displayName: "Claude Code")
        claude.signIn("pessoa@exemplo.test")
        claude.runtime.capabilities.commands = true
        claude.runtime.models = [ModelDescriptor(id: "opus", providerID: ConnectorID("claude-code"), displayName: "Opus 5.6", vendor: "Anthropic",
                                                 efforts: ["low", "high"], defaultEffort: "high", speeds: [], isDefault: true)]
        try await HeadlessApp.run(size: CGSize(width: 1280, height: 900), agents: [claude], language: .portuguese) { app in
            await app.model.connectors.run(.connect, on: claude.providerID)
            await app.model.reloadCatalog()
            var review = review
            review.before.removeFirst()
            review.after.removeFirst()
            app.model.updatePreferences { $0.customCommands = [clean, summary, review] }
            app.model.connectors.navigate(to: .agents)
            let id = try #require(app.model.sessions.selectedSessionID)
            app.model.sessions.setSelection(id, AgentSelection(providerID: claude.providerID, modelID: "opus", effort: "high"))
            app.model.sessions.mutate(id) { $0.runtimeInfo = RuntimeSessionInfo(commands: ["security-review", "init", "pr-comments"]) }
            try await body(Stage(app: app, agent: claude, id: id))
        }
    }

    @Test func menu() async throws {
        try await conversation { s in
            s.sessions.updateDraft(s.id, "")
            try await s.app.type("/")
            try await shoot(s.app, "11-menu-inicio")
            try await s.app.key(.up)
            try await shoot(s.app, "12-menu-fim")
            try await s.app.key(.down)
            try await s.app.type("re")
            try await shoot(s.app, "13-menu-busca")
        }
    }

    @Test func sequence() async throws {
        try await conversation { s in
            s.submit("/codereview foque na autenticação")
            try await s.finish(1, "Nada a limpar: a árvore do Git já estava limpa.")
            try await s.accept(2)
            s.agent.runtime.emit(.textDelta("Revisei a autenticação e encontrei um caso sem teste: a sessão expirada durante o envio."))
            try await shoot(s.app, "14-conversa-em-andamento")
            s.submit("/codereview agora os testes")
            s.submit("Obrigado!")
            try await shoot(s.app, "15-sequencia-na-fila")
            for message in s.sessions.session(s.id)?.queuedMessages ?? [] { s.sessions.removeQueued(s.id, message.id) }
            s.agent.runtime.emit(.messageCompleted("Revisei a autenticação e encontrei um caso sem teste: a sessão expirada durante o envio."))
            s.agent.runtime.emit(.completed)
            try await s.finish(3, "- Árvore limpa\n- Um caso sem teste na autenticação\n\nPróximo passo: cobrir a sessão expirada.")
            try await s.app.waitUntil("fim") { s.sessions.session(s.id)?.status == .completed }
            try await shoot(s.app, "16-conversa-concluida")
        }
    }

    @Test func interrupted() async throws {
        try await conversation { s in
            s.submit("/codereview foque na autenticação")
            try await s.finish(1, "Nada a limpar: a árvore do Git já estava limpa.")
            try await s.accept(2)
            s.agent.runtime.emit(.failed(NormalizedError(code: "x", message: "O agente encerrou o turno antes do fim.")))
            try await s.app.waitUntil("parada") { s.sessions.session(s.id)?.status == .failed }
            try await shoot(s.app, "17-conversa-interrompida")
        }
    }

    @Test func simple() async throws {
        try await conversation { s in
            s.submit("/resumir só a última semana")
            try await s.finish(1, "- Exportação em CSV concluída\n- Testes do arquivo vazio incluídos")
            try await s.app.waitUntil("fim") { s.sessions.session(s.id)?.status == .completed }
            try await shoot(s.app, "18-comando-sem-etapas")
        }
    }
}
