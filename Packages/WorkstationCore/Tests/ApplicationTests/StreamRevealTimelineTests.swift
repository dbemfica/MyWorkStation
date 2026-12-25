import Foundation
import Observation
import Testing
import Domain
@testable import Application

/// A conversa montada mostra a resposta em blocos, e a sessão continua com o texto inteiro.
@MainActor
@Suite("Resposta em blocos na conversa montada")
struct StreamRevealTimelineTests {
    /// Relógio parado, que só anda quando o teste manda. A espera confere o relógio a cada milissegundo real.
    @MainActor
    final class ManualClock {
        var now = Duration.zero
        var sleeps = 0

        var pacing: RevealPacing {
            RevealPacing(now: { self.now }, sleep: { deadline in
                self.sleeps += 1
                while self.now < deadline { try await Task.sleep(for: .milliseconds(1)) }
            })
        }
    }

    final class Counter: @unchecked Sendable { var count = 0 }

    private let clock = ManualClock()

    private func controller(_ text: String = "") -> (SessionsController, SessionID) {
        let selection = AgentSelection(providerID: ConnectorID("fake"), modelID: "m")
        var session = AgentSession(title: "Sessão", project: "P", selection: selection, status: .running)
        session.activeRunID = RunID("r")
        session.messages = [Message(role: .user, text: "Pergunta", runID: RunID("r")),
                            Message(role: .agent, text: text, state: .streaming, selection: selection, runID: RunID("r"))]
        let controller = SessionsController(runtimeResolver: { _ in nil })
        controller.revealPacing = clock.pacing
        controller.restore(sessions: [session], selected: session.id, favorites: [])
        return (controller, session.id)
    }

    private func node(_ controller: SessionsController, _ id: SessionID, _ timeline: SessionTimeline) throws -> MessageNode {
        let answer = try #require(controller.session(id)?.messages.last?.id)
        return try #require(timeline.message(answer))
    }

    private func append(_ text: String, to controller: SessionsController, _ id: SessionID) throws {
        let answer = try #require(controller.session(id)?.messages.last?.id)
        controller.mutate(id, .stream(message: answer, activities: [])) { $0.messages[$0.messages.count - 1].text += text }
    }

    private func wait(_ what: Comment, _ condition: () -> Bool) async throws {
        for _ in 0..<2_000 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(1))
        }
        try #require(condition(), what)
    }

    @Test("muitos trechos pequenos mudam o mostrado poucas vezes, com a mensagem sempre completa")
    func manyChunksFewUpdates() async throws {
        let (controller, id) = controller()
        let timeline = try #require(controller.projection(id)?.timeline)
        let node = try node(controller, id, timeline)
        let messageChanges = Counter(), shownChanges = Counter()
        let contentBefore = timeline.contentRevision, shownBefore = timeline.shownRevision
        var expected = ""
        var armed = 0
        for i in 0..<60 {
            clock.now += .milliseconds(33)
            withObservationTracking { _ = node.message } onChange: { messageChanges.count += 1 }
            // Um registro por mudança: os que não dispararam continuam valendo.
            if armed == shownChanges.count {
                armed += 1
                withObservationTracking { _ = node.shown } onChange: { shownChanges.count += 1 }
            }
            let chunk = i % 6 == 5 ? "fim \(i).\n\n" : "palavra\(i) "
            expected += chunk
            try append(chunk, to: controller, id)
            #expect(node.message.text == expected)
            #expect(expected.hasPrefix(node.shown.text))
        }
        #expect(messageChanges.count == 60)
        #expect(shownChanges.count > 0)
        #expect(shownChanges.count <= 5, "no máximo uma entrega a cada 400 ms em 2 s")
        #expect(timeline.contentRevision - contentBefore == 60)
        #expect(timeline.shownRevision - shownBefore == shownChanges.count)
        clock.now += .milliseconds(800)
        try await wait("o resto aparece") { node.shown == node.message }
    }

    @Test("sem texto novo por 800 ms, o que estava retido aparece")
    func idleRelease() async throws {
        let (controller, id) = controller()
        let timeline = try #require(controller.projection(id)?.timeline)
        let node = try node(controller, id, timeline)
        try append("Sem fim de bloco", to: controller, id)
        #expect(node.shown.text == "")
        let revision = timeline.shownRevision
        clock.now += .milliseconds(800)
        try await wait("texto à vista") { node.shown.text == "Sem fim de bloco" }
        #expect(timeline.shownRevision == revision + 1)
    }

    @Test("o bloco pronto dentro da janela aparece quando ela acaba, sem texto novo")
    func readyBlockAtTheEndOfTheWindow() async throws {
        let (controller, id) = controller()
        let timeline = try #require(controller.projection(id)?.timeline)
        let node = try node(controller, id, timeline)
        try append("Um\n\n", to: controller, id)
        #expect(node.shown.text == "Um\n\n")
        clock.now += .milliseconds(100)
        try append("Dois\n\nTr", to: controller, id)
        #expect(node.shown.text == "Um\n\n")
        clock.now += .milliseconds(300)
        try await wait("fim da janela") { node.shown.text == "Um\n\nDois\n\n" }
    }

    @Test("o fim da mensagem mostra tudo de uma vez, e o que não é texto chega na hora",
          arguments: [Message.State.completed, .cancelled, .failed])
    func finishReleasesAtOnce(state: Message.State) throws {
        let (controller, id) = controller()
        let timeline = try #require(controller.projection(id)?.timeline)
        let node = try node(controller, id, timeline)
        try append("Parcial", to: controller, id)
        #expect(node.shown.text == "")
        #expect(node.shown.state == .streaming)
        controller.mutate(id) { $0.messages[$0.messages.count - 1].state = state }
        #expect(node.shown == node.message)
        #expect(node.shown.text == "Parcial")
    }

    @Test("conversa aberta no meio da resposta mostra o que já havia e retém só o que vem depois")
    func openedMidStream() throws {
        let (controller, id) = controller("Já escrito sem fim")
        let timeline = try #require(controller.projection(id)?.timeline)
        let node = try node(controller, id, timeline)
        #expect(node.shown.text == "Já escrito sem fim")
        try append(" e mais", to: controller, id)
        #expect(node.shown.text == "Já escrito sem fim")
        #expect(node.message.text == "Já escrito sem fim e mais")
        let question = try #require(controller.session(id)?.messages.first?.id)
        #expect(timeline.message(question)?.shown.text == "Pergunta")
    }

    @Test("a espera não mantém a conversa montada viva, e há uma só por conversa")
    func timerDoesNotRetainTheTimeline() async throws {
        let (controller, id) = controller()
        weak var released: SessionTimeline?
        do {
            let timeline = try #require(controller.projection(id)?.timeline)
            released = timeline
            for _ in 0..<10 {
                clock.now += .milliseconds(10)
                try append("x", to: controller, id)
            }
            try await wait("espera armada") { clock.sleeps > 0 }
            #expect(clock.sleeps == 1, "os trechos seguintes só adiam o prazo")
        }
        #expect(released == nil)
    }
}
