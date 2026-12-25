import AppKit
import Domain
import Testing

extension AppFlowTests {
    /// Só a tela montada mostra o estilo que a `NSScrollView` criada pelo SwiftUI recebe.
    /// Num Mac que já prefere a barra fina, por não ter mouse, este teste passa mesmo sem o ajuste.
    @Test("a conversa usa a barra fina, que só aparece ao rolar")
    func conversationUsesOverlayScroller() async throws {
        try await HeadlessApp.run { app in
            try await app.connect("Agente simulado")
            try await app.press("Agentes")
            var session = try #require(app.model.sessions.selectedSession)
            session.messages = (1...10).map {
                Message(role: .user, text: "Pergunta simulada \($0)\n" + String(repeating: "Linha de exemplo.\n", count: 8))
            }
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            try await app.waitUntil("conversa no fim") { app.text(containing: "Pergunta simulada 10") != nil }
            #expect(try #require(app.history).scrollerStyle == .overlay)
        }
    }
}
