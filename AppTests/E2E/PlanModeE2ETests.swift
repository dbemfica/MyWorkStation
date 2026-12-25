import AppKit
@testable import Application
import Domain
import Testing

/// O caminho entre a etiqueta do compositor, o cartão e a sessão só existe na tela montada; as regras têm testes unitários.
extension AppFlowTests {
    @Test("o plano pronto espera a decisão, pode ser ajustado e é implementado pelo cartão")
    func planIsAdjustedAndImplemented() async throws {
        try await HeadlessApp.run { app in
            try await app.connect("Agente simulado")
            let sessions = app.model.sessions
            try await app.press("Agentes")
            #expect(app.element(id: "composer-planning-badge") == nil)
            try await app.type("/plan Corrija a soma")
            try await app.key(.enter)
            try await app.wait("etiqueta") { app.element(id: "composer-planning-badge") }
            try await app.wait("cartão") { app.element(id: "plan-decision") }
            try await app.wait("estado na lista") { app.elements.first { $0.isButton && $0.label.contains("Plano pronto") || $0.value.contains("Plano pronto") } }

            try await app.press("Continuar planejando")
            try await app.type("Inclua testes")
            try await app.key(.enter)
            try await app.waitUntil("plano novo") {
                sessions.selectedSession?.awaitsPlanDecision == true && sessions.selectedSession?.planText?.contains("Inclua testes") == true
            }
            try await app.press("Implementar")
            try await app.waitUntil("implementação") { sessions.selectedSession?.planProposal?.isPending == false }
            try await app.waitUntil("fim") { sessions.selectedSession?.status == .completed }
            try await app.waitUntil("sem cartão nem etiqueta") {
                app.element(id: "plan-decision") == nil && app.element(id: "composer-planning-badge") == nil
            }
        }
    }

    @Test("a etiqueta do compositor desliga o planejamento")
    func badgeTurnsPlanningOff() async throws {
        try await HeadlessApp.run { app in
            try await app.connect("Agente simulado")
            try await app.press("Agentes")
            let id = try #require(app.model.sessions.selectedSessionID)
            #expect(app.model.sessions.setPlanning(id, true))
            try await app.press("Sair do planejamento")
            #expect(app.model.sessions.info(id)?.isPlanning == false)
        }
    }

    @Test("digitar não refaz o cartão do plano")
    func typingDoesNotRefreshThePlanCard() async throws {
        try await HeadlessApp.run { app in
            defer { BodyCounter.counts = nil }
            try await app.connect("Agente simulado")
            let selection = AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico")
            var session = AgentSession(title: "Planejada", project: "Exemplo", selection: selection, status: .completed)
            session.isPlanning = true
            session.proposePlan("1. Ler", selection: selection)
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            BodyCounter.counts = [:]
            try await app.press("Agentes")
            try await app.wait("cartão") { app.element(id: "plan-decision") }
            #expect((BodyCounter.counts?["PlanDecisionCard"] ?? 0) > 0)
            try await app.type("a")
            app.window.contentView?.layoutSubtreeIfNeeded()
            BodyCounter.counts = [:]
            for _ in 0..<5 {
                try await app.type("a")
                app.window.contentView?.layoutSubtreeIfNeeded()
            }
            #expect(BodyCounter.counts == [:])
        }
    }
}
