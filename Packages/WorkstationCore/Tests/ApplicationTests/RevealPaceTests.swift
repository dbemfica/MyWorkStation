import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// O ritmo da resposta na conversa já montada, conforme a janela que a mostra.
@MainActor
@Suite("Resposta em blocos conforme a visibilidade")
struct RevealPaceTests {
    /// Relógio que só anda quando o teste manda. As esperas dormem de verdade até lá, sem ocupar a thread principal.
    @MainActor
    private final class Clock {
        private var waiters: [Int: (deadline: Duration, wake: CheckedContinuation<Void, any Error>)] = [:]
        private(set) var sleeps = 0
        var waiting: Int { waiters.count }
        /// O controlador não segura a conversa montada; aqui, quem segura é o teste.
        var timeline: SessionTimeline?
        var now = Duration.zero {
            didSet {
                for (id, waiter) in waiters where waiter.deadline <= now {
                    waiters[id] = nil
                    waiter.wake.resume()
                }
            }
        }

        var pacing: RevealPacing {
            RevealPacing(now: { self.now }, sleep: { try await self.sleep(until: $0) })
        }

        private func sleep(until deadline: Duration) async throws {
            sleeps += 1
            let id = sleeps
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (wake: CheckedContinuation<Void, any Error>) in
                    if Task.isCancelled {
                        wake.resume(throwing: CancellationError())
                    } else if deadline <= now {
                        wake.resume()
                    } else {
                        waiters[id] = (deadline, wake)
                    }
                }
            } onCancel: {
                Task { @MainActor in self.waiters.removeValue(forKey: id)?.wake.resume(throwing: CancellationError()) }
            }
        }
    }

    private let clock = Clock()
    private let sessions = SessionsController(runtimeResolver: { _ in nil })
    private let id: SessionID
    private let answer: UUID

    init() {
        let selection = AgentSelection(providerID: ConnectorID("fake"), modelID: "m")
        var session = AgentSession(title: "Sessão", project: "P", selection: selection, status: .running)
        session.activeRunID = RunID("r")
        session.messages = [Message(role: .user, text: "Pergunta", runID: RunID("r")),
                            Message(role: .agent, text: "", state: .streaming, selection: selection, runID: RunID("r"))]
        id = session.id
        answer = session.messages[1].id
        sessions.revealPacing = clock.pacing
        sessions.restore(sessions: [session], selected: id, favorites: [])
    }

    private func mounted(_ activity: WindowActivity) throws -> (SessionTimeline, MessageNode) {
        let timeline = try #require(sessions.projection(id)?.timeline)
        clock.timeline = timeline
        sessions.setActivity(activity, threads: [id: activity])
        return (timeline, try #require(timeline.message(answer)))
    }

    private func append(_ text: String) {
        sessions.mutate(id, .stream(message: answer, activities: [])) { $0.messages[$0.messages.count - 1].text += text }
    }

    private func settle() async { for _ in 0..<30 { await Task.yield() } }

    @Test("os dois lados do prazo de bloco e do silêncio", arguments: [(WindowActivity.focused, 400, 800), (.visible, 800, 1600)])
    func bounds(activity: WindowActivity, block: Int, idle: Int) async throws {
        let (_, node) = try mounted(activity)
        append("Um\n\n")
        #expect(node.shown.text == "Um\n\n", "o primeiro bloco pronto sai na hora")
        append("Dois\n\n")
        clock.now = .milliseconds(block - 1)
        await settle()
        #expect(node.shown.text == "Um\n\n")
        clock.now = .milliseconds(block)
        await settle()
        #expect(node.shown.text == "Um\n\nDois\n\n")
        clock.now = .seconds(10)
        append("Parcial")
        clock.now = .seconds(10) + .milliseconds(idle - 1)
        await settle()
        #expect(!node.shown.text.hasSuffix("Parcial"))
        clock.now = .seconds(10) + .milliseconds(idle)
        await settle()
        #expect(node.shown.text.hasSuffix("Parcial"))
    }

    @Test("sem janela à vista nada acorda, e a volta mostra tudo numa mudança", arguments: [WindowActivity.covered, .hidden], [WindowActivity.visible, .focused])
    func suspended(away: WindowActivity, back: WindowActivity) async throws {
        let (timeline, node) = try mounted(away)
        let sleeps = clock.sleeps, revision = timeline.shownRevision
        for i in 0..<60 {
            append("bloco \(i)\n\n")
            clock.now += .seconds(10)
            await settle()
        }
        append("**incompleto")
        #expect(clock.sleeps == sleeps && clock.waiting == 0)
        #expect(node.shown.text == "" && timeline.shownRevision == revision)
        sessions.setActivity(back, threads: [id: back])
        #expect(node.shown == node.message)
        #expect(timeline.shownRevision == revision + 1)
        sessions.setActivity(back, threads: [id: back])
        #expect(timeline.shownRevision == revision + 1)
    }

    @Test("diminuir o ritmo recalcula o prazo; voltar ao foco mostra o que esperava")
    func midAnswer() async throws {
        let (timeline, node) = try mounted(.focused)
        append("Um\n\n")
        append("Dois\n\n")
        await settle()
        sessions.setActivity(.visible, threads: [id: .visible])
        clock.now = .milliseconds(400)
        await settle()
        #expect(node.shown.text == "Um\n\n")
        #expect(clock.waiting == 1)
        clock.now = .milliseconds(800)
        await settle()
        #expect(node.shown.text == "Um\n\nDois\n\n")
        append("três")
        let revision = timeline.shownRevision
        sessions.setActivity(.focused, threads: [id: .focused])
        #expect(node.shown == node.message && timeline.shownRevision == revision + 1)
    }

    @Test("terminar ou reescrever o texto fora da vista vale na hora do fim e na volta")
    func finishAndRewrite() throws {
        let (_, node) = try mounted(.hidden)
        append("rascunho")
        sessions.mutate(id) { $0.messages[$0.messages.count - 1].text = "outro texto" }
        #expect(node.shown.text == "")
        sessions.setActivity(.visible, threads: [id: .visible])
        #expect(node.shown.text == "outro texto")
        sessions.setActivity(.hidden, threads: [id: .hidden])
        append(" e fim")
        sessions.mutate(id) { $0.messages[$0.messages.count - 1].state = .completed }
        #expect(node.shown == node.message)
    }

    @Test("a conversa oculta espera mesmo com outra janela em foco")
    func ownWindow() throws {
        let (_, node) = try mounted(.focused)
        sessions.setActivity(.focused, threads: [id: .hidden])
        append("Um\n\n")
        #expect(node.message.text == "Um\n\n" && node.shown.text == "")
        sessions.setActivity(.focused, threads: [id: .visible])
        #expect(node.shown.text == "Um\n\n")
    }

    @Test("mudar só a outra janela não prende o texto desta conversa")
    func otherWindowChanges() async throws {
        let (_, node) = try mounted(.visible)
        append("Um\n\n")
        append("Dois\n\n")
        sessions.setActivity(.focused, threads: [id: .visible])
        #expect(node.shown.text == "Um\n\n")
        clock.now = .milliseconds(800)
        await settle()
        #expect(node.shown.text == "Um\n\nDois\n\n")
    }
}
