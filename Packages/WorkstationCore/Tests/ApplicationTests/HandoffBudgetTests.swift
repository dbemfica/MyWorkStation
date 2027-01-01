import Foundation
import Synchronization
import Testing
import Domain
import TestSupport
@testable import Application

/// Contador usado pelo redator, que roda fora da thread principal.
private final class Counter: Sendable {
    private let count = Mutex(0)
    var value: Int { count.withLock { $0 } }
    func add() { count.withLock { $0 += 1 } }
    func reset() { count.withLock { $0 = 0 } }
}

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
        let texts = Counter()
        f.sessions.historyRedactor = { texts.add(); return $0 }
        switchTo(f, id, f.other)
        #expect(texts.value == 0)
        for n in 1...50 { f.sessions.updateDraft(id, String(repeating: "x", count: n)) }
        #expect(texts.value == 0)
        #expect(f.sessions.send(id))
        await f.second.runtime.waitForRequests(1)
        let sent = texts.value
        #expect(sent > 0)
        f.second.runtime.emit(.accepted(runID: RunID("b1"), providerSessionRef: "sessao-b"))
        for _ in 1...200 { f.second.runtime.emit(.textDelta("t")) }
        f.second.runtime.emit(.completed)
        await f.sessions.waitUntilIdle(id)
        #expect(texts.value == sent)
    }

    @Test("a primeira ida prepara só o que pode caber; a volta, só a novidade", arguments: [20, 100, 400])
    func workFollowsTheBudget(turns: Int) async throws {
        let f = await AccountsFixture()
        let id = try long(f, turns: turns, length: 1_000)
        let texts = Counter()
        f.sessions.historyRedactor = { texts.add(); return $0 }
        switchTo(f, id, f.other)
        let first = try await turn(f, id, f.second, "segue", reply: "feito", run: "b1", ref: "sessao-b")
        let record = try #require(f.sessions.session(id)?.handoffs.last)
        #expect(first.text.count <= HandoffPlanner.budget + "segue".count + 10)
        #expect(record.included.count + record.omittedCount == turns * 2)
        // Cada ação passa pelo redator: só as que ainda podem caber.
        #expect(texts.value <= min(turns, 150), "ações preparadas: \(texts.value)")

        texts.reset()
        switchTo(f, id, f.agent)
        // A conversa em A foi restaurada sem sessão nativa: ela leva um resumo, e a próxima volta é só a novidade.
        try await turn(f, id, f.main, "de volta", reply: "ok", run: "a1", ref: "sessao-a")
        texts.reset()
        switchTo(f, id, f.other)
        let back = try await turn(f, id, f.second, "outra", reply: "ok", run: "b2", ref: "sessao-b")
        #expect(back.history?.entries.map(\.text) == ["de volta", "ok"])
        #expect(texts.value == 0, "ações preparadas: \(texts.value)")
        #expect(back.text.count < 600)
        #expect(first.history?.entries.contains { $0.role == .record } == true)
    }

    /// Segura o preparo até `open`, com um limite para um erro não prender a suíte.
    private final class Gate: Sendable {
        private let semaphore = DispatchSemaphore(value: 0)
        let calls = Counter(), callsOnMain = Counter()
        func pass(_ text: String) -> String {
            if Thread.isMainThread { callsOnMain.add() }
            calls.add()
            if calls.value == 1 { _ = semaphore.wait(timeout: .now() + 5) }
            return text
        }
        func open() { semaphore.signal() }
    }

    /// Um preparo por vez: cada um ocupa uma thread enquanto espera.
    @Test("com o preparo em andamento, interromper ou mudar a pasta não envia nada, e trocar a seleção não muda o destino")
    func changesDuringThePreparation() async throws {
        enum Change: CaseIterable { case cancel, moveFolder, switchAgent }
        for change in Change.allCases {
            let f = await AccountsFixture(), gate = Gate()
            let id = try long(f, turns: 2, length: 100)
            f.sessions.historyRedactor = { gate.pass($0) }
            switchTo(f, id, f.other)
            f.sessions.updateDraft(id, "segue")
            #expect(f.sessions.send(id))
            await f.settle { gate.calls.value == 1 }
            #expect(gate.callsOnMain.value == 0 && f.second.runtime.requests.isEmpty, "\(change)")
            // Se o pedido já saiu, o turno esperaria o agente para sempre.
            guard f.second.runtime.requests.isEmpty else { continue }
            switch change {
            case .cancel: await f.sessions.cancel(id)
            case .moveFolder: f.sessions.setProject(id, project: "Outro", workingDirectory: "/simulado/outro")
            case .switchAgent: switchTo(f, id, f.agent)
            }
            gate.open()
            if change == .switchAgent {
                await f.second.runtime.waitForRequests(1)
                #expect(f.second.runtime.requests.last?.selection.account == AgentAccountRef(f.other, .main))
                #expect(f.sessions.session(id)?.handoffs.map(\.account) == [AgentAccountRef(f.other, .main)])
                await f.finish(id, f.second.runtime, run: "b1")
                #expect(f.main.runtime.requests.isEmpty)
            } else {
                await f.settle { !f.sessions.isRunning(id) }
                #expect(f.second.runtime.requests.isEmpty && f.main.runtime.requests.isEmpty, "\(change)")
                #expect(f.sessions.session(id)?.draft == "segue", "\(change)")
                #expect(f.sessions.session(id)?.handoffs.contains { $0.state == .delivered || $0.state == .sending } == false)
            }
        }
    }
}
