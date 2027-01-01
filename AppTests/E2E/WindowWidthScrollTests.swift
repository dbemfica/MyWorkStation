import AppKit
@testable import Application
import Domain
import Testing

/// Só a tela montada refaz as linhas do texto e tem a pilha preguiçosa, que estima a altura das linhas que não montou.
extension AppFlowTests {
    @Test("mudar a largura da janela mantém no fim quem está no fim", arguments: WidthChange.all)
    func widthChangeKeepsTheEnd(change: WidthChange) async throws {
        try await HeadlessApp.run(size: CGSize(width: change.from, height: 820)) { app in
            let history = try await app.openLongConversation(change.conversation)
            try await app.change(change, in: history)
            try await app.expectAtTheEnd(history, "\(change)")
            app.addAnswer("[novidade]")
            try await app.waitUntil("novidade à vista") { app.text(containing: "[novidade]") != nil }
            try await app.settle(history)
            try await app.expectAtTheEnd(history, "\(change), com novidade", showing: "[novidade]")
        }
    }

    @Test("mudar a largura da janela não leva ao fim quem lê mais acima", arguments: WidthChange.idle)
    func widthChangeLeavesTheReaderAbove(change: WidthChange) async throws {
        try await HeadlessApp.run(size: CGSize(width: change.from, height: 820)) { app in
            let history = try await app.openLongConversation(change.conversation)
            let end = history.contentView.bounds.minY
            history.contentView.scroll(to: NSPoint(x: 0, y: (end / 2).rounded()))
            history.reflectScrolledClipView(history.contentView)
            try await app.settle(history)
            #expect(history.distanceFromEnd > 2000)
            try await app.change(change, in: history)
            #expect(history.distanceFromEnd > 2000, "\(change): \(history.place)")
            let reading = history.contentView.bounds.minY
            app.addAnswer("[novidade]")
            try await app.wait("aviso de que há novidades") { app.text(containing: "Ir para o fim") }
            try await app.settle(history)
            #expect(abs(history.contentView.bounds.minY - reading) < 1, "\(change), com novidade: \(history.place)")
        }
    }
}

struct WidthChange: CustomTestStringConvertible, Sendable {
    enum Conversation { case oneAnswer, runningAnswer, manyTurns }

    let conversation: Conversation
    let from: CGFloat
    let to: CGFloat
    let step: CGFloat?

    var testDescription: String { "\(conversation), de \(Int(from)) para \(Int(to)) pt, \(step.map { "em passos de \(Int($0))" } ?? "de uma vez")" }

    static let all = idle + [nil, 10].map { WidthChange(conversation: .runningAnswer, from: 1280, to: 1000, step: $0) }

    static let idle = [Conversation.oneAnswer, .manyTurns].flatMap { conversation in
        [(1280, 1000), (1000, 1280)].flatMap { from, to in
            [nil, 10].map { WidthChange(conversation: conversation, from: from, to: to, step: $0) }
        }
    }
}

private extension NSScrollView {
    var distanceFromEnd: CGFloat { (documentView?.frame.height ?? 0) - contentView.bounds.maxY }
    var place: String { "posição \(contentView.bounds.minY), altura \(documentView?.frame.height ?? 0), a \(distanceFromEnd) do fim" }
}

private extension HeadlessApp {
    static let lastMark = "[fim-da-resposta]"

    func openLongConversation(_ kind: WidthChange.Conversation) async throws -> NSScrollView {
        try await connect("Agente simulado")
        try await press("Agentes")
        var session = try #require(model.sessions.selectedSession)
        func answer(bytes: Int, last: String) -> String {
            var text = "", number = 0
            while text.utf8.count < bytes {
                text += "[\(number)]" + String(repeating: " palavra de exemplo", count: 27) + "\n\n"
                number += 1
            }
            return text + last
        }
        let running = kind == .runningAnswer
        session.status = running ? .running : .completed
        if kind == .manyTurns {
            session.messages = (0..<12).flatMap { turn -> [Message] in
                let text = answer(bytes: turn % 3 == 0 ? 20_000 : 2_000, last: turn == 11 ? Self.lastMark : "Até aqui.")
                return [Message(role: .user, text: "Pergunta \(turn)"), Message(role: .agent, text: text)]
            }
        } else {
            let text = answer(bytes: 60_000, last: Self.lastMark)
            session.messages = [Message(role: .user, text: "Pergunta simulada"),
                                running ? Message(role: .agent, text: text, state: .streaming) : Message(role: .agent, text: text)]
        }
        model.sessions.revealPacing = RevealPacing(interval: .zero, idle: .seconds(60))
        model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
        try await waitUntil("fim da resposta à vista") { text(containing: Self.lastMark) != nil }
        let history = try #require(history)
        try await settle(history)
        #expect(history.distanceFromEnd < ScrollFollow.tolerance, "abre no fim: \(history.place)")
        return history
    }

    func addAnswer(_ text: String) {
        guard let session = model.sessions.selectedSession else { return }
        model.sessions.mutate(session.id) { $0.messages.append(Message(role: .agent, text: text)) }
    }

    func change(_ change: WidthChange, in history: NSScrollView) async throws {
        var width = window.frame.width
        while width != change.to {
            let left = change.to - width
            width += change.step.map { min(abs(left), $0) * (left < 0 ? -1 : 1) } ?? left
            window.setContentSize(NSSize(width: width, height: 820))
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        // O que está longe da janela pode ser medido de novo só depois que a largura para de mudar.
        try await settle(history, steps: 40)
    }

    /// Espera a altura e a posição pararem de mudar.
    func settle(_ history: NSScrollView, steps: Int = 15) async throws {
        var last = "", steady = 0
        try await waitUntil("conversa em repouso") {
            steady = history.place == last ? steady + 1 : 0
            last = history.place
            return steady >= steps
        }
    }

    func expectAtTheEnd(_ history: NSScrollView, _ what: String, showing mark: String = lastMark) async throws {
        #expect(abs(history.distanceFromEnd) < ScrollFollow.tolerance, "\(what): \(history.place)")
        #expect(text(containing: mark) != nil, "\(what): o fim está desenhado")
        #expect(text(containing: "Ir para o fim") == nil, "\(what)")
    }
}
