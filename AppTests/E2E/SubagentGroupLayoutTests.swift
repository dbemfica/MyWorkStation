@testable import Application
import Domain
import Foundation
import Testing

extension AppFlowTests {
    /// Abrir o grupo e a linha é estado da view montada, e só a árvore montada mostra o que é refeito.
    @Test("grupo de subagentes abre em dois níveis, e a saída que chega não refaz o resto da conversa")
    func subagentGroupExpandsAndStreams() async throws {
        try await HeadlessApp.run { app in
            defer { BodyCounter.counts = nil }
            let run = RunID("turno-sintetico")
            let start = Date(timeIntervalSince1970: 0)
            let selection = AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico")
            var session = AgentSession(title: "Subagentes", project: "Exemplo", selection: selection, status: .running)
            var prompt = Message(role: .user, text: "Divida", runID: run)
            prompt.turnTiming = TurnTiming(startedAt: start)
            session.messages = [prompt, Message(role: .agent, text: "Dividi", selection: selection, runID: run)]
            session.activeRunID = run
            session.trackSubagent(SubagentInfo(id: "a", title: "Mapear", status: .running), at: start)
            session.trackSubagent(SubagentInfo(id: "b", title: "Sem ações", status: .completed), at: start)
            session.startActivity(ActivityItem(id: "main", runID: run, kind: .command, title: "comando-principal", state: .completed))
            var action = ActivityItem(id: "sub", runID: run, kind: .command, title: "comando-do-subagente")
            action.subagentID = "a"
            session.startActivity(action)
            let sessions = app.model.sessions
            sessions.restore(sessions: [session], selected: session.id, favorites: [])
            try await app.press("Agentes")

            try await app.press("Ações do agente: 1 comando")
            try await app.wait("comando principal") { app.button("Comando: comando-principal") }
            #expect(app.button("Comando: comando-do-subagente") == nil)

            let group = "Subagentes: 2 subagentes · 1 em andamento"
            #expect(app.button("Subagente: Mapear") == nil)
            try await app.press(group)
            let row = try await app.wait("subagente") { app.button("Subagente: Mapear") }
            #expect(row.value == "Em execução, 1 ação, comando-do-subagente")
            #expect(app.button("Subagente: Sem ações") != nil)
            #expect(app.button("Comando: comando-do-subagente") == nil)
            try await app.press("Subagente: Mapear")
            try await app.wait("ação do subagente") { app.button("Comando: comando-do-subagente") }

            app.window.contentView?.layoutSubtreeIfNeeded()
            BodyCounter.counts = [:]
            for _ in 0..<10 {
                sessions.mutate(session.id, .stream(message: nil, activities: ["sub"])) {
                    $0.updateActivity(ActivityUpdate(id: "sub", outputDelta: "x"))
                }
                app.window.contentView?.layoutSubtreeIfNeeded()
            }
            #expect(BodyCounter.counts == [:])

            // O fim muda o título do grupo sem fechar o que está aberto.
            sessions.mutate(session.id) { $0.trackSubagent(SubagentInfo(id: "a", title: "Mapear", status: .completed), at: start) }
            try await app.wait("grupo concluído") { app.button("Subagentes: 2 subagentes") }
            #expect(app.button("Comando: comando-do-subagente") != nil)
            #expect((BodyCounter.counts?["SubagentActivityRow"] ?? 0) > 0, "a linha do subagente é contada")
        }
    }
}
