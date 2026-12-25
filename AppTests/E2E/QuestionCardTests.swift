import AppKit
@testable import Application
import Domain
import Testing

/// A ligação entre o cartão, o compositor e a sessão só existe na tela montada; as regras têm testes no pacote.
extension AppFlowTests {
    @Test("um clique na opção responde a pergunta do agente")
    func tappingAnOptionAnswersTheQuestion() async throws {
        try await HeadlessApp.run { app in
            try await app.connect("Agente simulado")
            try await app.press("Agentes")
            try await app.type("perguntar o banco")
            try await app.key(.enter)
            try await app.wait("pergunta") { app.text(containing: "Qual banco simulado usar?") }
            try await app.wait("orientação no compositor") { app.text(containing: "Escolha uma opção ou escreva") }
            try await app.press("SQLite")
            try await app.wait("registro da escolha") { app.text(containing: "Qual banco simulado usar? → SQLite") }
            #expect(app.button("Postgres") == nil)
        }
    }

    @Test("o texto do compositor responde a pergunta do agente")
    func composerAnswersTheQuestion() async throws {
        try await HeadlessApp.run { app in
            try await app.connect("Agente simulado")
            try await app.press("Agentes")
            try await app.type("perguntar o banco")
            try await app.key(.enter)
            try await app.wait("opção") { app.button("Postgres") }
            try await app.type("DuckDB")
            try await app.key(.enter)
            try await app.wait("registro da resposta") { app.text(containing: "Qual banco simulado usar? → DuckDB") }
        }
    }

    @Test("várias perguntas só são enviadas completas, e digitar não refaz os cartões")
    func severalQuestionsAreSentTogether() async throws {
        try await HeadlessApp.run { app in
            defer { BodyCounter.counts = nil }
            try await app.connect("Agente simulado")
            let sessions = app.model.sessions
            var session = AgentSession(title: "Aberta", project: "Exemplo",
                                       selection: AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico"), status: .awaitingAction)
            let run = RunID("turno")
            session.activeRunID = run
            session.messages = [Message(role: .user, text: "Crie o app", runID: run)]
            session.plan = AgentPlan(explanation: "Vou criar o app.", steps: [.init(text: "Escolher", status: .completed),
                                                                              .init(text: "Criar", status: .inProgress)], runID: run)
            session.pendingQuestions = [QuestionRequest(id: "q", runID: run, questions: [
                UserQuestion(id: "a", text: "Quais telas?", options: [.init(id: "1", label: "Início"), .init(id: "2", label: "Ajustes")], allowsMultiple: true),
                UserQuestion(id: "b", text: "Qual nome?", textFormat: .text),
            ])]
            sessions.restore(sessions: [session], selected: session.id, favorites: [])
            try await app.press("Agentes")
            try await app.wait("cartões") { app.text(containing: "Quais telas?") }
            #expect(app.text(containing: "Criar, em andamento") != nil)

            try await app.type("a")
            app.window.contentView?.layoutSubtreeIfNeeded()
            BodyCounter.counts = [:]
            for _ in 0..<5 {
                try await app.type("a")
                app.window.contentView?.layoutSubtreeIfNeeded()
            }
            #expect(BodyCounter.counts == [:])

            try await app.press("Início")
            try await app.press("Ajustes")
            #expect(sessions.session(session.id)?.pendingQuestions.count == 1)
            try await app.fill("question-text-b", "Agenda")
            try await app.press("Enviar resposta")
            try await app.waitUntil("respostas registradas") {
                sessions.session(session.id)?.messages.last?.text == "Quais telas? → Início, Ajustes\nQual nome? → Agenda"
            }
        }
    }

    @Test("plano concluído recolhe e pode ser reaberto")
    func finishedPlanCollapses() async throws {
        try await HeadlessApp.run { app in
            var session = AgentSession(title: "Pronta", project: "Exemplo",
                                       selection: AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico"), status: .completed)
            let run = RunID("turno")
            session.messages = [Message(role: .user, text: "Crie o app", runID: run)]
            session.plan = AgentPlan(steps: [.init(text: "Escolher", status: .completed)], runID: run)
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            try await app.press("Agentes")
            try await app.wait("plano") { app.button("Plano do agente, 1 de 1 concluídos") }
            #expect(app.text(containing: "Escolher, concluído") == nil)
            try await app.press("Plano do agente, 1 de 1 concluídos")
            try await app.wait("passo") { app.text(containing: "Escolher, concluído") }
        }
    }
}
