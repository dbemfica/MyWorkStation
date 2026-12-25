import Foundation
import Testing
import Domain
@testable import Application

/// Com o cartão da pergunta aberto, a mensagem que só a repete sai da conversa montada. A sessão guarda tudo.
@MainActor
@Suite("Repetição da pergunta na conversa montada")
struct QuestionRestatementTimelineTests {
    static let run = RunID("r")
    static let request = QuestionRequest(id: "q", runID: run, questions: [
        UserQuestion(id: "0", text: "Qual banco usar?", options: [.init(id: "s", label: "SQLite"), .init(id: "p", label: "Postgres")], textFormat: .text),
    ], acceptsReply: true, isBlocking: false)
    static let repeated = "Qual banco usar: SQLite ou Postgres?"

    private func controller(_ text: String, state: Message.State = .completed, run: RunID = run,
                            asked: Bool = true) throws -> (SessionsController, SessionID, SessionTimeline, MessageNode) {
        let selection = AgentSelection(providerID: ConnectorID("fake"), modelID: "m")
        var session = AgentSession(title: "Sessão", project: "P", selection: selection, status: .running)
        session.activeRunID = run
        session.messages = [Message(role: .user, text: "Crie o app", runID: run),
                            Message(role: .agent, text: text, state: state, selection: selection, runID: run)]
        if asked { session.pendingQuestions = [Self.request] }
        let controller = SessionsController(runtimeResolver: { _ in nil })
        controller.restore(sessions: [session], selected: session.id, favorites: [])
        let timeline = try #require(controller.projection(session.id)?.timeline)
        return (controller, session.id, timeline, try #require(timeline.message(session.messages[1].id)))
    }

    @Test func hiddenOnlyWhileTheCardIsOpen() async throws {
        let (c, id, timeline, node) = try controller(Self.repeated)
        #expect(node.repeatsQuestion)
        #expect(c.session(id)?.messages.last?.text == Self.repeated)
        let revision = timeline.shownRevision
        await c.respond(id, question: Self.request, response: .dismissed)
        #expect(!node.repeatsQuestion)
        #expect(timeline.shownRevision > revision)
    }

    @Test func questionArrivingLaterHidesTheText() throws {
        let (c, id, timeline, node) = try controller(Self.repeated, asked: false)
        defer { withExtendedLifetime(timeline) {} } // A projeção guarda a conversa montada por referência fraca.
        #expect(!node.repeatsQuestion)
        c.mutate(id) { $0.pendingQuestions = [Self.request] }
        #expect(node.repeatsQuestion)
    }

    @Test func otherTextAndOtherTurnsStay() throws {
        #expect(try !controller("Criei a tela inicial.").3.repeatsQuestion)
        #expect(try !controller(Self.repeated, run: RunID("outro")).3.repeatsQuestion)
    }

    @Test func streamedTextAppearsOnceItSaysSomethingElse() throws {
        let (c, id, timeline, node) = try controller("", state: .streaming)
        defer { withExtendedLifetime(timeline) {} } // A projeção guarda a conversa montada por referência fraca.
        func append(_ text: String) {
            c.mutate(id, .stream(message: node.id, activities: [])) { $0.messages[1].text += text }
        }
        append("Qual banco usar: SQL")
        #expect(node.repeatsQuestion)
        append("ite ou Postgres?")
        #expect(node.repeatsQuestion)
        append(" Sigo com SQLite.")
        #expect(!node.repeatsQuestion)
    }

    /// Um começo de texto que parou ali não é repetição: aparece ao terminar.
    @Test func unfinishedStartIsShownWhenTheMessageEnds() throws {
        let (c, id, timeline, node) = try controller("Vou começar", state: .streaming)
        defer { withExtendedLifetime(timeline) {} } // A projeção guarda a conversa montada por referência fraca.
        #expect(node.repeatsQuestion)
        c.mutate(id) { $0.messages[1].state = .completed }
        #expect(!node.repeatsQuestion)
    }
}
