import AppKit
import Domain
import Testing

extension AppFlowTests {
    /// Só a tela montada exercita as mudanças de layout da barra e a atualização do editor nativo.
    @Test("parar o ditado e clicar em Enviar mantém o compositor responsivo", arguments: [760, 920, 1280])
    func sendsTheDictatedDraftWithTheButton(width: Int) async throws {
        try await HeadlessApp.run(size: CGSize(width: width, height: 820)) { app in
            try await app.connect("Agente simulado")
            try await app.press("Agentes")
            var session = try #require(app.model.sessions.selectedSession)
            session.status = .completed
            session.contextUsage = TokenUsage(contextTokens: 8000, contextWindow: 100_000)
            session.messages = (1...5).flatMap { number in
                [
                    Message(role: .user, text: "Pergunta simulada \(number)"),
                    Message(role: .agent, text: String(repeating: "Parágrafo de exemplo na resposta anterior.\n\n", count: 12)),
                ]
            }
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            let prefix = String(repeating: "Texto de exemplo no rascunho. ", count: 12)
            try await app.type(prefix)

            try await app.press("Ditar")
            try await app.press("Parar ditado")
            let transcript = prefix + "[ditado simulado pt-BR]"
            try await app.waitUntil("transcrição no editor") { app.composer?.string == transcript }

            try await app.press("Enviar")
            try await app.wait("resposta simulada") { app.text(containing: "Nenhum serviço real") }
            try await app.waitUntil("editor liberado") { app.composer?.string == "" }
            #expect(app.model.sessions.session(session.id)?.messages.last { $0.role == .user }?.text == transcript)

            try await app.type("Segunda mensagem")
            #expect(app.composer?.string == "Segunda mensagem")
        }
    }
}
