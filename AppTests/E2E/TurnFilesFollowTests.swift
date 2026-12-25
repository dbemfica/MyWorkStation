import AppKit
@testable import Application
import Domain
import Testing

/// Os arquivos do turno são lidos depois que ele termina, e a linha deles entra sem que a sessão mude. Só a tela montada
/// tem essa leitura, a altura da linha e a posição da rolagem.
extension AppFlowTests {
    /// Turno em andamento com uma pergunta pendente no fim da conversa. A pasta e os pontos são sintéticos.
    private func openTurn(in app: HeadlessApp) async throws -> (id: SessionID, prompt: UUID) {
        try await app.connect("Agente simulado")
        try await app.press("Agentes")
        var session = AgentSession(title: "Alterações", project: "Exemplo",
                                   selection: AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico"), status: .awaitingAction)
        let run = RunID("turno")
        var prompt = Message(role: .user, text: String(repeating: "Linha de exemplo do pedido.\n\n", count: 40), runID: run)
        prompt.turnTiming = TurnTiming(startedAt: Date(timeIntervalSinceNow: -60))
        session.activeRunID = run
        session.messages = [prompt, Message(role: .agent, text: "Resposta de exemplo.", runID: run)]
        session.pendingQuestions = [QuestionRequest(id: "q", runID: run, questions: [
            UserQuestion(id: "a", text: "Qual cor de exemplo?", options: [.init(id: "1", label: "Azul"), .init(id: "2", label: "Verde")]),
        ])]
        app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
        try await app.wait("pergunta à vista") { app.button("Dispensar pergunta") }
        return (session.id, prompt.id)
    }

    /// O turno termina e, em seguida, o ponto de restauração fecha, na mesma ordem do controlador.
    private func finishTurn(_ turn: (id: SessionID, prompt: UUID), in app: HeadlessApp) {
        app.model.sessions.mutate(turn.id) {
            $0.status = .completed
            $0.activeRunID = nil
            $0.messages[0].turnTiming?.finish(.completed, at: Date())
        }
        app.model.sessions.mutate(turn.id) {
            $0.recordCheckpoint(FileCheckpoint(messageID: turn.prompt, directory: "/sintetico", before: "antes"))
            $0.completeCheckpoint(messageID: turn.prompt, after: "depois")
        }
    }

    /// Espera a posição parar de mudar por algumas voltas do layout.
    private func settledOffset(_ history: NSScrollView, in app: HeadlessApp) async throws -> CGFloat {
        var last = CGFloat.infinity
        var steady = 0
        try await app.waitUntil("rolagem parada") {
            let now = history.contentView.bounds.minY
            steady = now == last ? steady + 1 : 0
            last = now
            return steady >= 10
        }
        return last
    }

    private func gapBelowQuestion(in app: HeadlessApp) throws -> CGFloat {
        let button = try #require(app.button("Dispensar pergunta"))
        let composer = try #require(app.composer)
        let top = app.window.convertToScreen(composer.convert(composer.bounds, to: nil)).maxY
        return button.frame.minY - top
    }

    @Test("quem está no fim continua no fim quando os arquivos do turno chegam")
    func turnFilesKeepTheEndInView() async throws {
        try await HeadlessApp.run(size: CGSize(width: 900, height: 700)) { app in
            let turn = try await openTurn(in: app)
            let history = try #require(app.history)
            _ = try await settledOffset(history, in: app)
            let before = try gapBelowQuestion(in: app)

            finishTurn(turn, in: app)
            try await app.wait("arquivos do turno") { app.button("Arquivos alterados: 2 arquivos") }
            _ = try await settledOffset(history, in: app)
            #expect(abs(try gapBelowQuestion(in: app) - before) < 1)
        }
    }

    @Test("quem lê mais acima não é movido quando os arquivos do turno chegam")
    func turnFilesLeaveTheReaderInPlace() async throws {
        try await HeadlessApp.run(size: CGSize(width: 900, height: 700)) { app in
            let turn = try await openTurn(in: app)
            let history = try #require(app.history)
            let end = try await settledOffset(history, in: app)
            history.contentView.scroll(to: NSPoint(x: 0, y: end - 300))
            history.reflectScrolledClipView(history.contentView)
            let reading = try await settledOffset(history, in: app)
            #expect(reading < end - 200)

            finishTurn(turn, in: app)
            try await app.waitUntil("arquivos do turno lidos") {
                app.model.workspace.loadedTurnFiles(turn.id, turn.prompt)?.isEmpty == false
            }
            #expect(abs(try await settledOffset(history, in: app) - reading) < 1)
        }
    }

    @Test("arquivos de um turno antigo, lidos quando ele volta à tela, não são novidade")
    func filesOfAnOldTurnAreNotNews() async throws {
        try await HeadlessApp.run(size: CGSize(width: 900, height: 700)) { app in
            try await app.connect("Agente simulado")
            try await app.press("Agentes")
            var session = AgentSession(title: "Antiga", project: "Exemplo",
                                       selection: AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico"), status: .completed)
            for number in 1...8 {
                let run = RunID("turno-\(number)")
                var prompt = Message(role: .user, text: "Pedido \(number)", runID: run)
                prompt.turnTiming = TurnTiming(startedAt: Date(timeIntervalSinceNow: -60))
                prompt.turnTiming?.finish(.completed, at: Date())
                session.messages += [prompt, Message(role: .agent, text: String(repeating: "Parágrafo de exemplo.\n\n", count: 20), runID: run)]
                session.recordCheckpoint(FileCheckpoint(messageID: prompt.id, directory: "/sintetico", before: "antes-\(number)"))
                session.completeCheckpoint(messageID: prompt.id, after: "depois-\(number)")
            }
            let first = session.messages[0].id
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            try await app.wait("fim da conversa") { app.text(containing: "Parágrafo de exemplo") }
            let history = try #require(app.history)
            _ = try await settledOffset(history, in: app)
            #expect(app.model.workspace.loadedTurnFiles(session.id, first) == nil, "o primeiro turno ainda não foi montado")

            history.contentView.scroll(to: .zero)
            history.reflectScrolledClipView(history.contentView)
            try await app.waitUntil("arquivos do primeiro turno lidos") {
                app.model.workspace.loadedTurnFiles(session.id, first)?.isEmpty == false
            }
            _ = try await settledOffset(history, in: app)
            #expect(app.text(containing: "Pedido 1") != nil, "o leitor continua no começo")
            #expect(app.text(containing: "Ir para o fim") == nil)
        }
    }
}
