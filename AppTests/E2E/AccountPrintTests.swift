import AppKit
import SwiftUI
import Testing
import Domain
import Application
import TestSupport

/// Gera imagens das contas por agente para revisão visual, com agentes e dados sintéticos. Só roda quando a pasta
/// de saída é informada em `TEST_RUNNER_MW_PRINTS`.
@MainActor
@Suite("Prints das contas", .serialized, .enabled(if: ProcessInfo.processInfo.environment["MW_PRINTS"] != nil))
struct AccountPrintTests {
    private struct Setup {
        let agents: [FakeAccountAgent]
        init() {
            func model(_ id: String, _ name: String, _ provider: String, _ vendor: String, _ isDefault: Bool = false) -> ModelDescriptor {
                ModelDescriptor(id: id, providerID: ConnectorID(provider), displayName: name, vendor: vendor, efforts: ["low", "high"],
                                defaultEffort: "high", speeds: [], isDefault: isDefault)
            }
            let claude = FakeAccountAgent(id: "claude-code", displayName: "Claude Code")
            claude.runtime.models = [model("opus", "Opus 5.6", "claude-code", "Anthropic", true), model("sonnet", "Sonnet 5.6", "claude-code", "Anthropic"),
                                     model("haiku", "Haiku 5.5", "claude-code", "Anthropic")]
            let codex = FakeAccountAgent(id: "codex", displayName: "Codex")
            codex.runtime.models = [model("gpt-5.5", "GPT-5.5", "codex", "OpenAI", true), model("gpt-5.5-mini", "GPT-5.5 Mini", "codex", "OpenAI")]
            let copilot = FakeAccountAgent(id: "github-copilot", displayName: "GitHub Copilot")
            copilot.runtime.models = [model("auto", "Automático", "github-copilot", "GitHub", true)]
            agents = [claude, codex, copilot]
            claude.signIn("pessoal@exemplo.test")
            codex.signIn("pessoal@exemplo.test")
            copilot.signIn("pessoa-exemplo")
        }
    }

    /// App com o Claude e o Codex em duas contas, ou com uma conta por agente, como ao atualizar o app.
    private func run(size: CGSize = CGSize(width: 1280, height: 860), several: Bool = true,
                     _ body: (HeadlessApp, AgentAccountRef, @MainActor (String) async throws -> Void) async throws -> Void) async throws {
        let output = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MW_PRINTS"]))
        let setup = Setup()
        try await HeadlessApp.run(size: size, agents: setup.agents) { app in
            let model = app.model
            for agent in setup.agents { await model.connectors.run(.connect, on: agent.providerID) }
            @MainActor func add(_ name: String, _ identity: String, to agent: FakeAccountAgent) async throws -> AgentAccountRef {
                let ref = try await model.accounts.add(to: agent.providerID, name: name)
                (model.accounts.connector(ref) as? FakeAccountAgent)?.signIn(identity)
                await model.accounts.run(.connect, on: ref)
                return ref
            }
            var work = AgentAccountRef(setup.agents[0].providerID, .main)
            if several {
                work = try await add("Empresa", "trabalho@exemplo.test", to: setup.agents[0])
                _ = try await add("Projeto X", "projeto@exemplo.test", to: setup.agents[1])
            }
            await model.reloadCatalog()
            @MainActor func shoot(_ name: String) async throws {
                for _ in 0..<10 { try await Task.sleep(for: .milliseconds(30)); app.window.contentView?.layoutSubtreeIfNeeded() }
                try app.snapshot(scale: 2).write(to: output.appendingPathComponent("contas-\(name).png"))
            }
            try await body(app, work, shoot)
        }
    }

    @Test func settings() async throws {
        try await run { app, work, shoot in
            app.model.connectors.navigate(to: .settings)
            app.model.settingsSection = .connectors
            // O Copilot tem uma conta só: a linha é a de sempre, com o botão de adicionar.
            try await app.press("Detalhes de GitHub Copilot")
            try await shoot("config-uma-conta")
            try await app.press("Detalhes de GitHub Copilot")
            try await app.press("Detalhes de Claude Code")
            try await shoot("config-lista")
            (app.model.accounts.connector(work) as? FakeAccountAgent)?.signIn("outra@exemplo.test")
            await app.model.accounts.recheck()
            try await shoot("config-login-mudou")
            try await app.press("Adicionar conta ao Claude Code")
            try await shoot("config-adicionar")
        }
    }

    @Test func tools() async throws {
        try await run { app, _, shoot in
            app.model.connectors.navigate(to: .settings)
            app.model.settingsSection = .tools
            try await shoot("ferramentas")
        }
    }

    @Test func composer() async throws {
        try await run { app, work, shoot in
            let model = app.model
            let id = try #require(model.sessions.selectedSessionID)
            model.connectors.navigate(to: .agents)
            model.sessions.setSelection(id, AgentSelection(providerID: work.providerID, accountID: work.accountID, modelID: "opus", effort: "high"))
            try await shoot("compositor")
            await model.runAccount(.disconnect, on: work)
            try await shoot("compositor-reconectar")
        }
    }

    /// O popover cria uma janela própria, então o seletor é desenhado no lugar dele, sobre a tela real.
    private func show(_ session: SessionID, in app: HeadlessApp) {
        app.window.contentView = NSHostingView(rootView: ZStack(alignment: .bottom) {
            RootView()
            ModelPickerView(sessionID: session)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: Size.radiusSurface))
                .overlay { RoundedRectangle(cornerRadius: Size.radiusSurface).strokeBorder(Palette.border) }
                .padding(.bottom, 90)
        }.environment(app.model).preferredColorScheme(.dark))
    }

    /// Uma conta por agente: o que vê quem atualiza o app.
    @Test func singleAccount() async throws {
        try await run(several: false) { app, main, shoot in
            let model = app.model
            model.connectors.navigate(to: .settings)
            model.settingsSection = .connectors
            try await app.press("Detalhes de Claude Code")
            try await shoot("uma-conta-conectores")
            let id = try #require(model.sessions.selectedSessionID)
            model.connectors.navigate(to: .agents)
            model.sessions.setSelection(id, AgentSelection(providerID: main.providerID, modelID: "opus", effort: "high"))
            show(id, in: app)
            try await app.press("Codex")
            try await shoot("uma-conta-seletor-codex")
            try await app.press("Claude Code")
            try await shoot("uma-conta-seletor")
        }
    }

    @Test func picker() async throws {
        try await run { app, work, shoot in
            let model = app.model
            let id = try #require(model.sessions.selectedSessionID)
            model.connectors.navigate(to: .agents)
            model.sessions.setSelection(id, AgentSelection(providerID: work.providerID, accountID: work.accountID, modelID: "opus", effort: "high"))
            show(id, in: app)
            try await shoot("seletor")
            // Com um turno enviado, a conversa fica presa à conta.
            let runtime = try #require(model.accounts.connector(work) as? FakeAccountAgent).runtime
            model.sessions.updateDraft(id, "Resuma o projeto")
            model.sessions.send(id)
            try await app.waitUntil("turno enviado") { !runtime.requests.isEmpty }
            runtime.emit(.textDelta("Projeto de exemplo com três módulos."))
            runtime.emit(.completed)
            await model.sessions.waitUntilIdle(id)
            show(id, in: app)
            try await app.press("Claude Code, Principal")
            try await shoot("seletor-conta-fixa")
        }
    }

    @Test func usage() async throws {
        try await run(size: CGSize(width: 1280, height: 1500)) { app, work, shoot in
            let model = app.model
            func windows(_ session: Double, _ week: Double) -> [UsageLimitWindow] {
                [UsageLimitWindow(id: "5h", label: "Sessão (5 horas)", usedFraction: session, resetsAt: Date().addingTimeInterval(2.5 * 3_600)),
                 UsageLimitWindow(id: "7d", label: "Semana", usedFraction: week, resetsAt: Date().addingTimeInterval(3.2 * 86_400))]
            }
            let setups = model.accounts.accounts(of: ConnectorID("codex")).map(\.ref)
            (model.accounts.connector(AgentAccountRef(work.providerID, .main)) as? FakeAccountAgent)?.setUsage(windows: windows(0.30, 0.18))
            (model.accounts.connector(work) as? FakeAccountAgent)?.setUsage(windows: windows(0.70, 0.91))
            (model.accounts.connector(AgentAccountRef(ConnectorID("codex"), .main)) as? FakeAccountAgent)?.setUsage(windows: windows(0.05, 0.42))
            (model.accounts.connector(setups[1]) as? FakeAccountAgent)?.setUsage(windows: windows(0, 0.12))
            (model.accounts.connector(AgentAccountRef(ConnectorID("github-copilot"), .main)) as? FakeAccountAgent)?.setUsage(windows: [
                UsageLimitWindow(id: "dia", label: "Dia", usedFraction: 0.24, resetsAt: Date().addingTimeInterval(9 * 3_600)),
                UsageLimitWindow(id: "mes", label: "Requisições no mês", usedFraction: 0.56, resetsAt: Date().addingTimeInterval(12 * 86_400))])
            // Dois turnos sintéticos, um em cada conta do Claude.
            for (ref, title, tokens) in [(AgentAccountRef(work.providerID, .main), "Organizar anotações", 1_200),
                                         (work, "Revisar relatório de exemplo", 800)] {
                let agent = try #require(model.accounts.connector(ref) as? FakeAccountAgent)
                let id = model.sessions.createSession()
                model.sessions.setSelection(id, AgentSelection(providerID: ref.providerID, accountID: ref.accountID, modelID: ref.isMain ? "opus" : "sonnet"))
                model.sessions.updateDraft(id, title)
                #expect(model.sessions.send(id))
                try await app.waitUntil("turno enviado") { !agent.runtime.requests.isEmpty }
                agent.runtime.emit(.usageUpdated(TokenUsage(inputTokens: tokens - 100, outputTokens: 100, costUSD: 0.01)))
                agent.runtime.emit(.completed)
                await model.sessions.waitUntilIdle(id)
            }
            model.connectors.navigate(to: .usage)
            await model.refreshUsage()
            try await shoot("uso-todas")
            app.window.contentView = NSHostingView(rootView: UsageView(padding: 24, filter: .account(work))
                .background(Palette.canvas).environment(model).preferredColorScheme(.dark))
            try await shoot("uso-filtro-empresa")
        }
    }
}
