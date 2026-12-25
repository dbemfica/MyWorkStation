import AppKit
import Domain
import Testing

/// A regra tem testes no pacote. Só a tela montada prova que a linha some com o cartão aberto e volta depois.
extension AppFlowTests {
    @Test("a pergunta não aparece duas vezes: o texto repetido some com o cartão aberto")
    func repeatedQuestionTextIsHiddenWhileTheCardIsOpen() async throws {
        try await HeadlessApp.run { app in
            try await app.connect("Agente simulado")
            let selection = AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico")
            let run = RunID("turno")
            var session = AgentSession(title: "Aberta", project: "Exemplo", selection: selection, status: .completed)
            session.messages = [Message(role: .user, text: "Crie o app", runID: run),
                                Message(role: .agent, text: "Preparei a pasta do projeto.", selection: selection, runID: run),
                                Message(role: .agent, text: "Qual banco você quer usar: SQLite ou Postgres?", selection: selection, runID: run)]
            session.pendingQuestions = [QuestionRequest(id: "q", runID: run, questions: [
                UserQuestion(id: "0", text: "Qual banco quer usar?", options: [.init(id: "s", label: "SQLite"), .init(id: "p", label: "Postgres")],
                             textFormat: .text),
            ], acceptsReply: true, isBlocking: false)]
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            try await app.press("Agentes")
            try await app.wait("cartão") { app.button("Postgres") }
            try await app.wait("outra mensagem do turno") { app.text(containing: "Preparei a pasta") }
            #expect(app.text(containing: "Qual banco você quer usar") == nil)

            try await app.press("Dispensar pergunta")
            try await app.wait("texto de volta") { app.text(containing: "Qual banco você quer usar") }
        }
    }
}
