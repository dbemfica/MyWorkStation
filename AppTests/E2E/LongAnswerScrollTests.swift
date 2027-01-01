import AppKit
@testable import Application
import Domain
import Testing

extension AppFlowTests {
    /// Só a tela montada tem a pilha preguiçosa, que decide quais linhas desenha. Com uma resposta muito mais alta que a
    /// janela, ela descartava a linha logo acima do fim: a conversa ficava vazia e a altura encolhia.
    @Test("a resposta longa continua desenhada no fim da conversa")
    func longAnswerStaysDrawn() async throws {
        try await HeadlessApp.run { app in
            let (session, answer) = try await app.openGrowingAnswer(pacing: RevealPacing(interval: .zero, idle: .seconds(60)))
            for step in 0..<12 {
                app.append((0..<8).map { paragraph("[\(step)-\($0)]") }.joined(), to: answer, in: session)
                // O texto longo é analisado em segundo plano: cada bloco é desenhado antes do seguinte.
                for _ in 0..<12 {
                    app.window.contentView?.layoutSubtreeIfNeeded()
                    try await Task.sleep(for: .milliseconds(20))
                }
            }
            try await app.expectFollowingEnd(showing: "[11-7]")
        }
    }

    /// Só a tela montada mede a rolagem. Com trechos miúdos e blocos espaçados, a altura mal estimada fazia a conversa
    /// concluir que o leitor tinha subido, e ela parava de acompanhar o fim sem ninguém rolar.
    @Test("a resposta longa em trechos miúdos é seguida até o fim")
    func longAnswerKeepsFollowing() async throws {
        try await HeadlessApp.run { app in
            let (session, answer) = try await app.openGrowingAnswer(pacing: RevealPacing(interval: .milliseconds(800), idle: .milliseconds(1600)))
            for step in 0..<18 {
                app.append((0..<6).map { paragraph("[\(step)-\($0)]") }.joined(), to: answer, in: session)
                try await Task.sleep(for: .milliseconds(250))
            }
            try await app.expectFollowingEnd(showing: "[17-5]")
        }
    }

    /// Só a tela montada tem a pilha preguiçosa. Um cartão curto abaixo da resposta que cresce também a fazia sumir.
    @Test("a resposta longa continua desenhada com um comando abaixo dela")
    func longAnswerStaysDrawnAboveACommand() async throws {
        try await HeadlessApp.run { app in
            let (session, answer) = try await app.openGrowingAnswer(pacing: RevealPacing(interval: .zero, idle: .seconds(60)))
            for step in 0..<12 {
                app.append((0..<8).map { paragraph("[\(step)-\($0)]") }.joined(), to: answer, in: session)
                if step == 3 {
                    app.model.sessions.updateDraft(session, "!eco")
                    #expect(app.model.shellCommands.runDraft(session))
                }
                for _ in 0..<12 {
                    app.window.contentView?.layoutSubtreeIfNeeded()
                    try await Task.sleep(for: .milliseconds(20))
                }
            }
            try await app.expectFollowingEnd(showing: "[11-7]")
        }
    }

    /// Só a tela montada mostra o que a pilha preguiçosa desenha ao abrir: com respostas longas no histórico, a conversa
    /// abria sem a última pergunta.
    @Test("conversa com respostas longas abre no fim, com a última pergunta à vista", arguments: [false, true])
    func longHistoryOpensAtTheEnd(inTurns: Bool) async throws {
        try await HeadlessApp.run { app in
            try await app.connect("Agente simulado")
            try await app.press("Agentes")
            var session = try #require(app.model.sessions.selectedSession)
            session.status = .completed
            session.messages = (0..<12).flatMap { turn -> [Message] in
                let run = inTurns ? RunID("turno-\(turn)") : nil
                return [Message(role: .user, text: "Pergunta \(turn)", runID: run),
                        Message(role: .agent, text: (0..<(turn % 3 == 0 ? 90 : 4)).map { paragraph("[h\(turn)-\($0)]") }.joined(), runID: run)]
            } + [Message(role: .user, text: "Última pergunta simulada"), Message(role: .agent, text: "Resposta curta final.")]
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            try await app.waitUntil("última pergunta à vista") { app.text(containing: "Última pergunta simulada") != nil }
            try await app.expectFollowingEnd(showing: "Resposta curta final.")
        }
    }
}

private func paragraph(_ mark: String) -> String { mark + String(repeating: " palavra de exemplo", count: 27) + "\n\n" }

private extension HeadlessApp {
    /// Abre uma conversa com uma única resposta em andamento, ainda vazia.
    func openGrowingAnswer(pacing: RevealPacing) async throws -> (session: SessionID, answer: UUID) {
        try await connect("Agente simulado")
        try await press("Agentes")
        var session = try #require(model.sessions.selectedSession)
        let answer = Message(role: .agent, text: "", state: .streaming, selection: session.selection)
        session.status = .running
        session.messages = [Message(role: .user, text: "Pergunta simulada"), answer]
        model.sessions.revealPacing = pacing
        model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
        try await waitUntil("conversa aberta") { text(containing: "Pergunta simulada") != nil }
        return (session.id, answer.id)
    }

    func append(_ text: String, to answer: UUID, in session: SessionID) {
        model.sessions.mutate(session, .stream(message: answer, activities: [])) { $0.messages[$0.messages.count - 1].text += text }
    }

    func expectFollowingEnd(showing last: String, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let history = try #require(history, sourceLocation: sourceLocation)
        try await waitUntil("fim da resposta desenhado e à vista", timeout: .seconds(8), sourceLocation: sourceLocation) {
            let height = history.documentView?.frame.height ?? 0
            return text(containing: last) != nil && height - history.contentView.bounds.maxY < ScrollFollow.tolerance
        }
        #expect(text(containing: "Ir para o fim") == nil, sourceLocation: sourceLocation)
    }
}
