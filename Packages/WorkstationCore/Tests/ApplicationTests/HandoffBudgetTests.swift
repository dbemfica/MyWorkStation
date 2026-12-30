import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// Conta o que a troca lê e envia. Digitar e receber texto não podem depender do tamanho da conversa.
/// A conversa é a menor que passa do limite: uma maior segura a thread principal e atrasa os outros testes.
@MainActor
@Suite("Custo da troca de agente")
struct HandoffBudgetTests: AgentReturnSupport {
    /// Conversa sintética já terminada em A, com `turns` turnos.
    private func long(_ f: AccountsFixture, turns: Int, length: Int) throws -> SessionID {
        let id = f.session(f.mainRef)
        var s = try #require(f.sessions.session(id))
        s.draft = ""
        for n in 1...turns {
            s.messages.append(Message(role: .user, text: "pergunta \(n)"))
            s.messages.append(Message(role: .agent, text: String(repeating: "r", count: length)))
            var action = ActivityItem(id: "a\(n)", kind: n.isMultiple(of: 10) ? .fileChange : .command, title: "comando \(n) " + String(repeating: "sintético ", count: 12),
                                      input: "/simulado/arquivo-\(n).swift")
            action.state = .completed
            action.afterMessageID = s.messages.last?.id
            s.activities.append(action)
        }
        s.status = .completed
        f.sessions.restore(sessions: [s], selected: id, favorites: [])
        return id
    }

    @Test("digitar e receber texto não montam histórico, mesmo com uma troca pendente")
    func typingAndStreaming() async throws {
        let f = await AccountsFixture()
        let id = try long(f, turns: 50, length: 400)
        var texts = 0
        f.sessions.historyRedactor = { texts += 1; return $0 }
        switchTo(f, id, f.other)
        #expect(texts == 0)
        for n in 1...50 { f.sessions.updateDraft(id, String(repeating: "x", count: n)) }
        #expect(texts == 0)
        #expect(f.sessions.send(id))
        await f.second.runtime.waitForRequests(1)
        let sent = texts
        #expect(sent > 0)
        f.second.runtime.emit(.accepted(runID: RunID("b1"), providerSessionRef: "sessao-b"))
        for _ in 1...200 { f.second.runtime.emit(.textDelta("t")) }
        f.second.runtime.emit(.completed)
        await f.sessions.waitUntilIdle(id)
        #expect(texts == sent)
    }

    @Test("a primeira ida prepara só o que pode caber; a volta, só a novidade", arguments: [20, 100, 400])
    func workFollowsTheBudget(turns: Int) async throws {
        let f = await AccountsFixture()
        let id = try long(f, turns: turns, length: 1_000)
        var texts = 0
        f.sessions.historyRedactor = { texts += 1; return $0 }
        switchTo(f, id, f.other)
        let first = try await turn(f, id, f.second, "segue", reply: "feito", run: "b1", ref: "sessao-b")
        let record = try #require(f.sessions.session(id)?.handoffs.last)
        #expect(first.text.count <= HandoffPlanner.budget + "segue".count + 10)
        #expect(record.included.count + record.omittedCount == turns * 2)
        // Cada ação passa pelo redator: só as que ainda podem caber.
        #expect(texts <= min(turns, 150), "ações preparadas: \(texts)")

        texts = 0
        switchTo(f, id, f.agent)
        // A conversa em A foi restaurada sem sessão nativa: ela leva um resumo, e a próxima volta é só a novidade.
        try await turn(f, id, f.main, "de volta", reply: "ok", run: "a1", ref: "sessao-a")
        texts = 0
        switchTo(f, id, f.other)
        let back = try await turn(f, id, f.second, "outra", reply: "ok", run: "b2", ref: "sessao-b")
        #expect(back.history?.entries.map(\.text) == ["de volta", "ok"])
        #expect(texts == 0, "ações preparadas: \(texts)")
        #expect(back.text.count < 600)
        #expect(first.history?.entries.contains { $0.role == .record } == true)
    }
}
