import AppKit
import Domain
import Testing

extension AppFlowTests {
    /// Só a tela montada tem a pilha preguiçosa, que estima a altura das linhas que não montou. Com uma linha nova bem
    /// na borda da área visível, o layout alternava entre duas alturas sem terminar e o app congelava.
    @Test("conversa no fim acompanha a resposta, e quem lê mais acima não é movido")
    func followsTheAnswerOnlyFromTheEnd() async throws {
        try await HeadlessApp.run(size: CGSize(width: 760, height: 820)) { app in
            try await app.connect("Agente simulado")
            try await app.press("Agentes")
            var session = try #require(app.model.sessions.selectedSession)
            session.status = .completed
            session.messages = (1...5).flatMap { number in
                [
                    Message(role: .user, text: "Pergunta simulada \(number)"),
                    Message(role: .agent, text: String(repeating: "Parágrafo de exemplo na resposta anterior.\n\n", count: 12)),
                ]
            }
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            try await app.waitUntil("conversa no fim") { app.text(containing: "Pergunta simulada 5") != nil }
            let history = try #require(app.history)

            // Compositor alto encolhe a conversa, que continua no fim.
            try await app.type(String(repeating: "Texto de exemplo no rascunho. ", count: 12))
            try await app.press("Enviar")
            try await app.wait("resposta à vista") { app.text(containing: "Nenhum serviço real") }
            await app.model.sessions.waitUntilIdle(session.id)
            #expect(app.text(containing: "Ir para o fim") == nil)

            history.contentView.scroll(to: NSPoint(x: 0, y: history.contentView.bounds.minY - 900))
            history.reflectScrolledClipView(history.contentView)
            try await app.waitUntil("mensagem anterior à vista") { app.text(containing: "Pergunta simulada 5") != nil }
            let reading = history.contentView.bounds.minY
            app.model.sessions.updateDraft(session.id, "Outra pergunta")
            app.model.sessions.send(session.id)
            try await app.wait("aviso de que há novidades") { app.text(containing: "Ir para o fim") }
            await app.model.sessions.waitUntilIdle(session.id)
            #expect(abs(history.contentView.bounds.minY - reading) < 1)
        }
    }
}

extension HeadlessApp {
    /// Rolagem da conversa: a de conteúdo mais largo fora do compositor.
    var history: NSScrollView? {
        var found: [NSScrollView] = []
        func collect(_ view: NSView) {
            if let scroll = view as? NSScrollView, !(scroll.documentView is NSTextView) { found.append(scroll) }
            view.subviews.forEach(collect)
        }
        if let root = window.contentView { collect(root) }
        return found.max { $0.frame.width < $1.frame.width }
    }
}
