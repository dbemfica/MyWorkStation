import Foundation
import Testing
import Domain

/// Ligação entre o cabeçalho, a folha de detalhes e a tela do Git. As regras estão em `SessionGitTests` e
/// `SessionDetailsTests`; aqui só entra o que depende da tela montada.
extension AppFlowTests {
    @Test("detalhes mostram os itens citados, e o número de arquivos leva à worktree na tela do Git")
    func detailsLeadToTheWorktree() async throws {
        try await HeadlessApp.run(git: WorktreeGit().port) { app in
            var session = WorktreeGit.session(edited: [WorktreeGit.worktree + "/Login.swift"])
            session.messages = [Message(role: .user, text: "Faça acme/loja#12 e AB#482"),
                                Message(role: .agent, text: "Abri https://github.com/acme/loja/pull/13")]
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [], projects: [])
            try await app.press("Agentes")
            try await app.press("Detalhes da sessão")
            try await app.wait("folha de detalhes") { app.element(id: "session-details") }
            try await app.wait("citados pelo agente") { app.text(containing: "Citados pelo agente") }
            #expect(app.button("Abrir #12 no navegador") != nil)
            #expect(app.button("Abrir #13 no navegador") != nil)
            // Sem o Azure conectado não se sabe a organização do card.
            #expect(app.button("Abrir AB#482 no navegador") == nil)
            app.expectInvisible()

            try await app.wait("arquivos") { app.button("2 arquivos modificados") }
            try await app.press("2 arquivos modificados")
            try await app.waitUntil("folha fechada") { app.element(id: "session-details") == nil }
            try await app.waitUntil("worktree no Git") { app.model.git.repository == WorktreeGit.worktree }
            try await app.wait("arquivo da worktree") { app.text(containing: "Login.swift") }
            #expect(app.model.connectors.destination == .git)
        }
    }
}
