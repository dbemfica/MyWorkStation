import Domain
import Foundation
import Testing

extension AppFlowTests {
    /// A posição de textos e grupos, e o grupo que continua aberto, só existem na tela montada.
    @Test("cada texto é seguido pelas próprias ações, e o total fecha o turno")
    func activitiesFollowTheirText() async throws {
        try await HeadlessApp.run(size: CGSize(width: 1000, height: 1100)) { app in
            let run = RunID("turno-sintetico")
            let selection = AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico")
            let start = Date(timeIntervalSince1970: 1000)
            var session = AgentSession(title: "Cronologia", project: "Exemplo", selection: selection, status: .running)
            var prompt = Message(role: .user, text: "Corrija", runID: run)
            prompt.turnTiming = TurnTiming(startedAt: start)
            session.activeRunID = run
            let texts = ["Vou verificar.", "Encontrei os arquivos.", "Pronto."].map {
                Message(role: .agent, text: $0, selection: selection, runID: run)
            }
            func item(_ id: String, _ kind: ActivityItem.Kind, _ order: Double, after text: Int) -> ActivityItem {
                let patch = "diff --git a/\(id) b/\(id)\n@@ -0,0 +1 @@\n+x"
                return ActivityItem(id: id, runID: run, kind: kind, title: id, output: kind == .fileChange ? patch : "", state: .completed,
                                    startedAt: start.addingTimeInterval(order), afterMessageID: texts[text].id)
            }
            @MainActor func show() { app.model.sessions.restore(sessions: [session], selected: session.id, favorites: []) }

            session.messages = [prompt, texts[0]]
            session.activities = [item("c1", .command, 1, after: 0), item("c2", .command, 2, after: 0)]
            show()
            try await app.press("Agentes")
            try await app.press("Ações do agente: 2 comandos")
            try await app.wait("comandos abertos") { app.button("Comando: c1") }

            session.messages += [texts[1]]
            session.activities += [item("f1", .fileChange, 3, after: 1), item("f2", .fileChange, 4, after: 1),
                                   item("c3", .command, 5, after: 1), item("c4", .command, 6, after: 1), item("c5", .command, 7, after: 1)]
            show()
            try await app.wait("segundo trecho") { app.button("Ações do agente: 3 comandos") }
            #expect(app.button("Comando: c1") != nil, "o primeiro grupo continua aberto")
            #expect(app.button("Comando: c3") == nil)
            #expect(app.first { $0.value.contains("Total do turno") } == nil, "sem total durante a execução")

            session.messages += [texts[2]]
            session.activities += [item("f3", .fileChange, 8, after: 2)]
            session.messages[0].turnTiming?.finish(.completed, at: start.addingTimeInterval(9))
            session.status = .completed
            session.activeRunID = nil
            show()
            let total = try await app.wait("total do turno") { app.first { $0.isButton && $0.value.contains("Total do turno") } }
            #expect(total.label == "Arquivos alterados: 3 arquivos")
            let shown = [app.text(containing: "Vou verificar."), app.button("Ações do agente: 2 comandos"),
                         app.text(containing: "Encontrei os arquivos."), app.button("Arquivos alterados: 2 arquivos"),
                         app.button("Ações do agente: 3 comandos"), app.text(containing: "Pronto."),
                         app.button("Arquivos alterados: 1 arquivo"), total]
            let tops = try shown.map { try #require($0).frame.maxY }
            // Na tela do macOS, o eixo vertical cresce para cima.
            #expect(tops == tops.sorted(by: >))
            #expect(Set(tops).count == tops.count)
        }
    }
}
