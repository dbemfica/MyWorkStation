import Foundation
import Domain
import Testing

extension AppFlowTests {
    /// Aberto ou recolhido é estado da view montada: só a tela mostra se ele resiste à chegada de novos comandos.
    @Test("grupo de comandos só abre e fecha pelo clique, e o de arquivos fica separado")
    func activityGroupsKeepTheirExpansion() async throws {
        try await HeadlessApp.run { app in
            let run = RunID("turno-sintetico")
            let selection = AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico")
            var session = AgentSession(title: "Comandos sintéticos", project: "Exemplo", selection: selection)
            session.messages = [Message(role: .user, text: "Rode"),
                                Message(role: .agent, text: "Resposta sintética", selection: selection, runID: run)]
            let start = Date(timeIntervalSince1970: 0)
            func command(_ index: Int, _ state: ActivityItem.State) -> ActivityItem {
                ActivityItem(id: "c\(index)", runID: run, kind: .command, title: "comando-\(index)", state: state,
                             startedAt: start.addingTimeInterval(Double(index)))
            }
            let patch = "diff --git a/a.swift b/a.swift\n--- a/a.swift\n+++ b/a.swift\n@@ -1 +1 @@\n-a\n+b\n"
            let change = ActivityItem(id: "f", runID: run, kind: .fileChange, title: "a.swift", output: patch,
                                      state: .completed, startedAt: start)
            @MainActor func show(_ items: [ActivityItem]) {
                session.activities = items
                app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            }
            @MainActor func group(_ prefix: String) -> Element? { app.first { $0.isButton && $0.label.hasPrefix(prefix) } }
            @MainActor func row(_ index: Int) -> Element? { app.button("Comando: comando-\(index)") }

            show([change, command(1, .running)])
            try await app.press("Agentes")
            let running = try await app.wait("grupo de comandos") { group("Ações do agente") }
            #expect(running.value == "Recolhido, comando-1")
            #expect(row(1) == nil)

            show([change, command(1, .completed), command(2, .running)])
            try await app.waitUntil("título no novo comando") { group("Ações do agente")?.value == "Recolhido, comando-2" }
            #expect(row(2) == nil)

            // Abrir os arquivos não abre os comandos.
            try await app.press("Arquivos alterados: 1 arquivo")
            try await app.wait("arquivo do turno") { app.button("Abrir diff de a.swift") }
            #expect(row(1) == nil)

            try await app.press("Ações do agente: 2 comandos")
            try await app.wait("comandos expandidos") { row(2) }
            show([change, command(1, .completed), command(2, .completed)])
            try await app.waitUntil("comando 2 concluído") { row(2)?.value.hasPrefix("Concluído") == true }
            show([change, command(1, .completed), command(2, .completed), command(3, .running)])
            try await app.wait("comando 3 na lista aberta") { row(3) }
            #expect(group("Ações do agente")?.value == "Expandido, comando-3")
            #expect(app.button("Abrir diff de a.swift") != nil)
        }
    }
}
