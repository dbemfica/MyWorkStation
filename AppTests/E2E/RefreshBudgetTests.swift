import AppKit
@testable import Application
import Domain
import Testing

extension AppFlowTests {
    /// Trava de desempenho: só a árvore montada mostra quais telas são refeitas quando a sessão muda.
    /// Se falhar, alguma tela passou a ler a sessão inteira. Veja "Desempenho" em AGENTS.md antes de mexer nos limites.
    @Test("digitar não refaz a conversa, e a resposta em andamento só refaz a própria mensagem")
    func typingAndStreamingRefreshOnlyWhatChanged() async throws {
        try await HeadlessApp.run { app in
            defer { BodyCounter.counts = nil }
            let sessions = app.model.sessions
            let selection = AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico")
            var open = AgentSession(title: "Aberta", project: "Exemplo", selection: selection, status: .running)
            let other = AgentSession(title: "Outra", project: "Exemplo", selection: selection)
            for i in 0..<10 {
                let run = RunID("turno-\(i)")
                open.messages.append(Message(role: .user, text: "Pergunta \(i)", selection: selection, runID: run))
                open.messages.append(Message(role: .agent, text: "Resposta \(i)", state: i == 9 ? .streaming : .completed,
                                             selection: selection, runID: run))
                open.activeRunID = run
            }
            let card = RefinementCardReference(source: ConnectorID("github"), kind: .issue, number: 7, scope: "exemplo/app", title: "Card", link: nil)
            var refinement = RequirementRefinement(card: card, account: nil, wasPlanning: false)
            refinement.startMessageID = open.messages.first?.id
            refinement.move(to: .refining)
            open.refinement = refinement
            open.isPlanning = true
            sessions.restore(sessions: [open, other], selected: open.id, favorites: [])
            app.model.panels.open(.linkedItems, in: open.id)
            app.model.panels.open(.refinement, in: open.id)
            BodyCounter.counts = [:]
            try await app.press("Agentes")
            try await app.waitUntil("editor e conversa") { app.composer != nil && app.text(containing: "Resposta 9") != nil }
            // Os contadores existem e funcionam: a montagem passou por todas estas telas.
            for view in ["RootView", "WorkspaceView", "SessionsSidebar", "ConversationView", "ThreadView", "MessageView", "ComposerView", "SidePanelView",
                         "RefinementCardView", "RefinementPanel"] {
                #expect((BodyCounter.counts?[view] ?? 0) > 0, "\(view) não foi contada")
            }

            /// Repete a mudança dez vezes, com o layout em dia, e devolve o que foi refeito.
            @MainActor func refreshed(_ change: @MainActor () async throws -> Void) async throws -> [String: Int] {
                app.window.contentView?.layoutSubtreeIfNeeded()
                BodyCounter.counts = [:]
                for _ in 0..<10 {
                    try await change()
                    app.window.contentView?.layoutSubtreeIfNeeded()
                }
                return BodyCounter.counts ?? [:]
            }

            // A primeira tecla muda o botão Enviar; as seguintes só mudam o texto.
            try await app.type("a")
            #expect(try await refreshed { try await app.type("a") } == [:])
            #expect(sessions.session(open.id)?.draft == String(repeating: "a", count: 11))

            #expect(try await refreshed { sessions.updateDraft(other.id, (sessions.session(other.id)?.draft ?? "") + "x") } == [:])

            let answer = try #require(open.messages.last?.id)
            let streaming = try await refreshed {
                sessions.mutate(open.id, .stream(message: answer, activities: [])) { $0.messages[$0.messages.count - 1].text += " x" }
            }
            try await app.waitUntil("texto novo à vista") { app.text(containing: "Resposta 9 x x") != nil }
            #expect((streaming["MessageView"] ?? 0) <= 10, "só a mensagem em andamento, uma vez por trecho")
            // A posição da rolagem pode refazer a moldura da conversa, sem refazer as linhas.
            #expect(streaming.filter { $0.key != "MessageView" && $0.key != "ThreadView" } == [:])
        }
    }
}
