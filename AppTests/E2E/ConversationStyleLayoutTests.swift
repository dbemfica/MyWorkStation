import AppKit
import Domain
import Testing

extension AppFlowTests {
    /// Larguras e alturas só existem com a tela montada: aqui a coluna, o balão e o cabeçalho disputam o mesmo espaço.
    @Test("coluna de leitura, balão e cabeçalho respeitam as medidas em janela estreita e ampla", arguments: [760, 1530])
    func conversationKeepsItsMeasures(width: Int) async throws {
        try await HeadlessApp.run(size: CGSize(width: width, height: 900)) { app in
            let selection = AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico")
            var session = AgentSession(title: String(repeating: "Título comprido ", count: 12), project: "Exemplo", selection: selection)
            let question = String(repeating: "pergunta comprida ", count: 60)
            let wide = (1...30).map { "coluna larga \($0)" }.joined(separator: " | ")
            let table = "| \(wide) |\n|" + String(repeating: "---|", count: 30) + "\n| \(wide) |"
            session.messages = [Message(role: .user, text: question),
                                Message(role: .agent, text: "\(table)\n\nTexto final da resposta.", selection: selection)]
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            try await app.press("Agentes")
            _ = try await app.wait("resposta") { app.text(containing: "Texto final da resposta.") }

            let composer = try #require(app.element(id: "composer-container")).frame
            #expect(composer.width <= 800)
            #expect(composer.width >= 340)
            let history = try #require(app.history)
            #expect(abs(history.frame.width - composer.width) <= 4)
            #expect((history.documentView?.frame.width ?? 0) <= history.frame.width + 1, "a tabela não alarga a conversa")

            let bubble = try await app.wait("pergunta") {
                app.first { $0.role != .button && $0.value.hasPrefix("pergunta comprida") || $0.label.hasPrefix("pergunta comprida") }
            }.frame
            #expect(bubble.width <= composer.width * 0.8)
            #expect(bubble.width > composer.width * 0.5)

            let details = try #require(app.button("Detalhes da sessão")).frame
            // O anel de foco soma 3 pt de cada lado ao quadro de acessibilidade.
            #expect(details.height >= 28 && details.height <= 32 + 6)
            let top = try #require(app.window.contentView).convert(history.bounds, from: history)
            #expect(top.minY - 28 <= 72, "cabeçalho com até 72 pt, sem contar a barra de título")
        }
    }
}
