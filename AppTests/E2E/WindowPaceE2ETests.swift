import AppKit
@testable import Application
import Domain
import Testing

extension AppFlowTests {
    private func reading(_ app: HeadlessApp, status: SessionStatus = .running) -> AgentSession {
        let selection = AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico")
        var session = AgentSession(title: "Aberta", project: "Exemplo", selection: selection, status: status)
        for number in 1...5 {
            let run = RunID("turno-\(number)")
            session.messages.append(Message(role: .user, text: "Pergunta simulada \(number)", selection: selection, runID: run))
            session.messages.append(Message(role: .agent, text: String(repeating: "Parágrafo de exemplo na resposta.\n\n", count: 12),
                                            state: number == 5 ? .streaming : .completed, selection: selection, runID: run))
            session.activeRunID = run
        }
        app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
        return session
    }

    /// Só a tela montada mostra quais views são refeitas quando a janela troca de estado.
    @Test("com a janela encoberta ou oculta nada é refeito, e a volta mostra a resposta atual numa vez só")
    func returningDrawsOnce() async throws {
        try await HeadlessApp.run { app in
            defer { BodyCounter.counts = nil }
            let session = reading(app), sessions = app.model.sessions
            let answer = try #require(session.messages.last?.id)
            try await app.press("Agentes")
            try await app.waitUntil("conversa") { app.text(containing: "Pergunta simulada 5") != nil }

            @MainActor func refreshed(_ change: () -> Void) async throws -> [String: Int] {
                app.window.contentView?.layoutSubtreeIfNeeded()
                BodyCounter.counts = [:]
                change()
                for _ in 0..<5 {
                    app.window.contentView?.layoutSubtreeIfNeeded()
                    try await Task.sleep(for: .milliseconds(10))
                }
                return BodyCounter.counts ?? [:]
            }

            // O primeiro trecho depois de montar refaz a moldura uma vez, em qualquer estado da janela.
            _ = try await refreshed {
                sessions.mutate(session.id, .stream(message: answer, activities: [])) { $0.messages[$0.messages.count - 1].text += "Primeiro.\n\n" }
            }
            for away in [WindowActivity.covered, .hidden] {
                let leaving = try await refreshed { app.model.windows.simulate(away) }
                #expect(leaving == [:], "trocar de estado não refaz telas")
                let hidden = try await refreshed {
                    for i in 0..<20 {
                        sessions.mutate(session.id, .stream(message: answer, activities: [])) {
                            $0.messages[$0.messages.count - 1].text += "\(away) \(i).\n\n"
                        }
                    }
                }
                #expect(hidden == [:], "\(hidden)")
                let back = try await refreshed { app.model.windows.simulate(.focused) }
                #expect(back["MessageView"] == 1, "\(back)")
                // A posição da rolagem pode refazer a moldura da conversa, sem refazer as linhas.
                #expect(back.filter { $0.key != "MessageView" && $0.key != "ThreadView" } == [:])
                try await app.waitUntil("resposta atual") { app.text(containing: "\(away) 19.") != nil }
            }
        }
    }

    /// A posição depende da rolagem montada, com as alturas reais das linhas.
    @Test("na volta, quem lia acima do fim fica onde estava, e quem estava no fim continua no fim")
    func returningKeepsTheReadingPosition() async throws {
        try await HeadlessApp.run(size: CGSize(width: 760, height: 820)) { app in
            let session = reading(app), sessions = app.model.sessions
            let answer = try #require(session.messages.last?.id)
            try await app.press("Agentes")
            try await app.waitUntil("conversa no fim") { app.text(containing: "Pergunta simulada 5") != nil }
            let history = try #require(app.history)
            @MainActor func grow() {
                sessions.mutate(session.id, .stream(message: answer, activities: [])) {
                    $0.messages[$0.messages.count - 1].text += String(repeating: "Texto recebido fora da vista.\n\n", count: 20)
                }
            }
            @MainActor func distance() -> CGFloat {
                (history.documentView?.frame.height ?? 0) - history.contentView.bounds.maxY
            }
            app.model.windows.simulate(.hidden)
            grow()
            app.model.windows.simulate(.focused)
            try await app.waitUntil("continua no fim com o texto novo") {
                app.text(containing: "Texto recebido fora da vista") != nil && abs(distance()) < 40
            }

            history.contentView.scroll(to: NSPoint(x: 0, y: history.contentView.bounds.minY - 900))
            history.reflectScrolledClipView(history.contentView)
            try await Task.sleep(for: .milliseconds(100))
            app.window.contentView?.layoutSubtreeIfNeeded()
            let position = history.contentView.bounds.minY
            app.model.windows.simulate(.hidden)
            grow()
            app.model.windows.simulate(.focused)
            try await app.wait("aviso de que há novidades") { app.text(containing: "Ir para o fim") }
            #expect(abs(history.contentView.bounds.minY - position) < 1)
        }
    }
}
