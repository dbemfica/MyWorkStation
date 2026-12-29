import AppKit
@testable import Application
import Domain
import Testing

extension AppFlowTests {
    /// Só a árvore montada mostra o que é refeito quando algo surge. O surgimento é desenho: não pode refazer a conversa.
    @Test("o surgimento das etapas do plano não refaz a conversa")
    func planStepsEnterWithoutRefreshing() async throws {
        try await HeadlessApp.run { app in
            defer { BodyCounter.counts = nil }
            let selection = AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico")
            let run = RunID("turno")
            var session = AgentSession(title: "Plano", project: "Exemplo", selection: selection, status: .running)
            session.activeRunID = run
            session.messages = [Message(role: .user, text: "Pergunta", selection: selection, runID: run),
                                Message(role: .agent, text: "Resposta sintética", state: .streaming, selection: selection, runID: run)]
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            try await app.press("Agentes")
            try await app.waitUntil("conversa") { app.text(containing: "Resposta sintética") != nil }
            app.window.contentView?.layoutSubtreeIfNeeded()
            BodyCounter.counts = [:]
            for count in 1...6 {
                app.model.sessions.mutate(session.id) {
                    $0.plan = AgentPlan(steps: (1...count).map { .init(text: "Etapa \($0)", status: .pending) }, runID: run)
                }
                try await app.waitUntil("etapa \(count)") { app.text(containing: "Etapa \(count), pendente") != nil }
            }
            // Cada atualização do plano refaz a pergunta uma vez, porque o menu dela lê o mesmo contexto da conversa.
            let arrived = BodyCounter.counts ?? [:]
            #expect((arrived["MessageView"] ?? 0) <= 6)
            #expect(arrived["ConversationTurnView"] == nil)
            // Durante a cascata, nada é refeito: a animação é só desenho.
            BodyCounter.counts = [:]
            try await Task.sleep(for: .seconds(Tokens.Motion.entrance + Tokens.Motion.staggerMax))
            #expect(BodyCounter.counts == [:])
        }
    }

    /// O aviso aparece a qualquer hora, inclusive durante uma resposta: só ele pode ser desenhado de novo.
    @Test("mostrar e trocar um aviso não refaz a raiz nem a conversa")
    func toastRefreshesOnlyItself() async throws {
        try await HeadlessApp.run { app in
            defer { BodyCounter.counts = nil }
            try await app.press("Agentes")
            try await app.waitUntil("sem aviso") { app.model.toast == nil }
            app.window.contentView?.layoutSubtreeIfNeeded()
            BodyCounter.counts = [:]
            app.model.showToast("Primeiro aviso sintético")
            try await app.waitUntil("primeiro aviso") { app.text(containing: "Primeiro aviso sintético") != nil }
            app.model.showToast("Segundo aviso sintético")
            try await app.waitUntil("segundo aviso") { app.text(containing: "Segundo aviso sintético") != nil }
            #expect(BodyCounter.counts == [:])
        }
    }

    /// Quem muda de seção surge no novo lugar; o surgimento não pode refazer a barra nem a conversa.
    @Test("abrir painéis e mover uma sessão de seção não refaz nada depois da mudança")
    func panelsEnterWithoutRefreshing() async throws {
        try await HeadlessApp.run { app in
            defer { BodyCounter.counts = nil }
            let selection = AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico")
            let open = AgentSession(title: "Aberta", project: "Exemplo", selection: selection)
            let other = AgentSession(title: "Outra", project: "Exemplo", selection: selection)
            app.model.sessions.restore(sessions: [open, other], selected: open.id, favorites: [])
            try await app.press("Agentes")
            app.model.panels.open(.linkedItems, in: open.id)
            app.model.sessions.mutate(other.id) { $0.status = .running }
            try await app.waitUntil("painel e seção à vista") {
                app.element(id: "side-panel") != nil && app.text(containing: "Trabalhando") != nil
            }
            app.window.contentView?.layoutSubtreeIfNeeded()
            BodyCounter.counts = [:]
            try await Task.sleep(for: .seconds(Tokens.Motion.entrance * 2))
            app.window.contentView?.layoutSubtreeIfNeeded()
            #expect(BodyCounter.counts == [:])
            #expect(app.first { $0.isButton && $0.label.hasPrefix("Outra,") } != nil)
        }
    }
}
