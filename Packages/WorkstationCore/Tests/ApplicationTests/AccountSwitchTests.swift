import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// Troca entre contas do mesmo agente na mesma conversa: cada conta tem a própria sessão nativa e recebe só o que não viu.
@MainActor
@Suite("Troca entre contas do mesmo agente")
struct AccountSwitchTests: AgentReturnSupport {
    private func select(_ f: AccountsFixture, _ id: SessionID, _ ref: AgentAccountRef) {
        f.sessions.setSelection(id, AgentSelection(providerID: ref.providerID, accountID: ref.accountID, modelID: ref.providerID == f.other ? "o" : "m"))
    }
    private func notices(_ f: AccountsFixture, _ id: SessionID) -> [String] {
        f.sessions.session(id)?.messages.filter { $0.role == .system }.map(\.text) ?? []
    }

    @Test("ida e volta, também depois de reabrir o app: a outra conta recebe o histórico, e a primeira retoma a sessão dela com a novidade",
          arguments: [false, true])
    func roundTrip(reopens: Bool) async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let id = f.session(f.mainRef)
        try await turn(f, id, f.main, "pergunta um", reply: "resposta um", run: "a1", ref: "sessao-a")
        select(f, id, b)
        let second = try await turn(f, id, child, "pergunta dois", reply: "resposta dois", run: "b1", ref: "sessao-b")
        // A sessão da primeira conta fica na pasta dela: a outra começa a própria.
        #expect(second.providerSessionRef == nil && second.selection.account == b)
        #expect(second.history?.entries.map(\.text) == ["pergunta um", "resposta um"])
        #expect(second.text.hasSuffix("pergunta dois"))
        if reopens {
            let saved = PersistedState(sessions: f.sessions.sessions, selectedSessionID: id, preferences: Preferences())
            let state = try JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(saved)).preparedForRestore()
            f.sessions.restore(sessions: state.sessions, selected: id, favorites: [])
            #expect(f.sessions.session(id)?.selection.account == b)
        }
        select(f, id, f.mainRef)
        let third = try await turn(f, id, f.main, "pergunta tres", reply: "resposta tres", run: "a2", ref: "sessao-a")
        #expect(third.providerSessionRef == "sessao-a")
        #expect(third.history?.entries.map(\.text) == ["pergunta dois", "resposta dois"])
        select(f, id, b)
        let fourth = try await turn(f, id, child, "pergunta quatro", reply: "resposta quatro", run: "b2", ref: "sessao-b")
        #expect(fourth.providerSessionRef == "sessao-b")
        #expect(fourth.history?.entries.map(\.text) == ["pergunta tres", "resposta tres"])
        #expect(f.sessions.session(id)?.handoffs.allSatisfy { $0.state == .delivered } == true)
        #expect(f.sessions.session(id)?.handoffs.map(\.account) == [b, f.mainRef, b])
    }

    @Test("se a conta perdeu a sessão, outra começa nela com a conversa inteira, sem usar a outra conta")
    func lostSession() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let id = f.session(f.mainRef)
        try await turn(f, id, f.main, "pergunta um", reply: "resposta um", run: "a1", ref: "sessao-a")
        select(f, id, b)
        try await turn(f, id, child, "pergunta dois", reply: "resposta dois", run: "b1", ref: "sessao-b")
        select(f, id, f.mainRef)
        f.sessions.updateDraft(id, "pergunta tres")
        #expect(f.sessions.send(id))
        await f.main.runtime.waitForRequests(2)
        f.main.runtime.emit(.delivery(.resumeRefused))
        f.main.runtime.emit(.failed(NormalizedError(code: "x", message: "Falhou")))
        await f.main.runtime.waitForRequests(3)
        let request = try #require(f.main.runtime.requests.last)
        #expect(request.providerSessionRef == nil)
        #expect(request.history?.entries.map(\.text) == ["pergunta um", "resposta um", "pergunta dois", "resposta dois"])
        #expect(child.runtime.requests.count == 1)
        await f.finish(id, f.main.runtime, run: "a3")
    }

    @Test("os avisos dizem que a conta mudou e quem recebeu; ir e voltar sem enviar nada remove o aviso")
    func noticesNameTheAccount() async throws {
        let f = await AccountsFixture()
        f.sessions.agentName = { _ in "Agente" }
        let (b, child) = try await f.add()
        let id = f.session(f.mainRef)
        try await turn(f, id, f.main, "um", reply: "ok", run: "a1", ref: "sessao-a")
        select(f, id, b)
        #expect(notices(f, id) == ["Conta trocada: o próximo turno começa outra sessão, com um resumo do histórico, na conta “Empresa”."])
        // Passar por outro agente sem enviar não muda de onde a conversa veio.
        select(f, id, AgentAccountRef(f.other, .main))
        #expect(notices(f, id).count == 1 && notices(f, id).last?.hasPrefix("Agente trocado:") == true)
        select(f, id, b)
        #expect(notices(f, id).count == 1 && notices(f, id).last?.hasPrefix("Conta trocada:") == true)
        select(f, id, f.mainRef)
        #expect(notices(f, id).isEmpty)
        select(f, id, b)
        try await turn(f, id, child, "dois", reply: "ok", run: "b1", ref: "sessao-b")
        #expect(notices(f, id) == ["Conta trocada: Agente recebeu 2 mensagens do histórico, na conta “Empresa”."])
        select(f, id, f.mainRef)
        #expect(notices(f, id).last == "Conta trocada: o próximo turno retoma a sessão que esta conta já tinha aqui e leva só o que ela ainda não viu, na conta “Principal”.")
    }

    @Test("ao voltar ao agente, vale a última conta dele na conversa, também em paralelo")
    func returningToTheAgent() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let id = f.session(f.mainRef)
        try await turn(f, id, f.main, "um", reply: "ok", run: "a1", ref: "sessao-a")
        select(f, id, b)
        // A escolha vale antes mesmo do primeiro turno nela.
        #expect(f.sessions.preferredAccount(for: f.agent, in: id) == b.accountID)
        #expect(f.sessions.parallelAccount(f.agent, in: id) == b)
        try await turn(f, id, child, "dois", reply: "ok", run: "b1", ref: "sessao-b")
        select(f, id, AgentAccountRef(f.other, .main))
        try await turn(f, id, f.second, "tres", reply: "ok", run: "c1", ref: "sessao-c")
        #expect(f.sessions.preferredAccount(for: f.agent, in: id) == b.accountID)
        #expect(f.sessions.parallelAccount(f.agent, in: id) == b)
    }

    @Test("trocar durante um turno vale para o próximo: o que está em andamento termina na conta dele")
    func switchingWhileRunning() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let id = f.session(f.mainRef)
        f.sessions.updateDraft(id, "um")
        #expect(f.sessions.send(id))
        await f.main.runtime.waitForRequests(1)
        select(f, id, b)
        #expect(child.runtime.requests.isEmpty)
        await f.finish(id, f.main.runtime, run: "a1", text: "feito")
        #expect(f.sessions.session(id)?.binding(f.mainRef)?.ref == "ref-a1")
        #expect(f.sessions.session(id)?.binding(b) == nil)
        let next = try await turn(f, id, child, "dois", reply: "ok", run: "b1", ref: "sessao-b")
        #expect(next.providerSessionRef == nil && next.history?.entries.map(\.text) == ["um", "feito"])
    }

    @Test("a mensagem atual diminui o espaço do histórico")
    func currentMessageReservesSpace() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let id = f.session(f.mainRef)
        for n in 1...4 { try await turn(f, id, f.main, "pergunta \(n)", reply: String(repeating: "r", count: 3_000), run: "a\(n)", ref: "sessao-a") }
        select(f, id, b)
        let text = String(repeating: "x", count: 380_000)
        let request = try await turn(f, id, child, text, reply: "ok", run: "b1", ref: "sessao-b")
        #expect(request.text.hasSuffix(text) && request.text.count - text.count < 3_000)
    }

    @Test("um envio que falhou ou foi cancelado na outra conta não conta como conta usada", arguments: [Message.State.failed, .cancelled])
    func undeliveredTurnsDoNotCount(state: Message.State) async throws {
        let f = await AccountsFixture()
        let (b, _) = try await f.add()
        let id = f.session(f.mainRef)
        try await turn(f, id, f.main, "um", reply: "ok", run: "a1", ref: "sessao-a")
        select(f, id, b)
        var s = try #require(f.sessions.session(id))
        s.messages.append(Message(role: .user, text: "dois", state: state, selection: s.selection))
        f.sessions.restore(sessions: [s], selected: id, favorites: [])
        #expect(f.sessions.movesAccount(id, to: b) && !f.sessions.movesAccount(id, to: f.mainRef))
        select(f, id, AgentAccountRef(f.other, .main))
        #expect(f.sessions.preferredAccount(for: f.agent, in: id) == .main)
        #expect(f.sessions.parallelAccount(f.agent, in: id) == f.mainRef)
        // Em envio, a conta já está em uso.
        s.messages[s.messages.count - 1].state = .sending
        f.sessions.restore(sessions: [s], selected: id, favorites: [])
        #expect(!f.sessions.movesAccount(id, to: b))
    }

    @Test("depois do /clear não há histórico para levar, mas o agente continua na conta da conversa")
    func clearedConversation() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let id = f.session(b)
        try await turn(f, id, child, "um", reply: "ok", run: "b1", ref: "sessao-b")
        #expect(f.sessions.movesAccount(id, to: f.mainRef))
        f.sessions.updateDraft(id, "/clear")
        #expect(f.sessions.send(id))
        #expect(!f.sessions.movesAccount(id, to: f.mainRef) && !f.sessions.movesAccount(id, to: b))
        select(f, id, AgentAccountRef(f.other, .main))
        #expect(f.sessions.preferredAccount(for: f.agent, in: id) == b.accountID)
    }

    @Test("o filtro vale em todo o caminho até o pedido, no texto e nos itens, e a conversa local não muda", arguments: [false, true])
    func protectedDataStaysOut(otherAgent: Bool) async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let id = f.session(f.mainRef)
        try await turn(f, id, f.main, "um", reply: "ok", run: "a1", ref: "sessao-a")
        // Montado em memória; só booleanos no `#expect`, para a falha não revelar o valor.
        let value = "ghp_" + String(repeating: "a1", count: 12)
        var s = try #require(f.sessions.session(id))
        s.messages[0].contextSnapshot = [.quote("trecho útil \(value)", comment: "comentário útil \(value)")]
        func command(_ name: String, _ outputs: [String]) {
            s.startActivity(ActivityItem(id: name, kind: .command, title: name))
            for output in outputs { s.updateActivity(ActivityUpdate(id: name, outputDelta: output)) }
            s.updateActivity(ActivityUpdate(id: name, exitCode: 1, state: .failed))
        }
        command("inteira", ["erro inteiro \(value)"])
        command("partes", ["erro em partes ghp_", String(value.dropFirst(4))])
        command("longa", [String(repeating: "linha\n", count: 12_000), "erro longo \(value)"])
        let saved = PersistedState(sessions: [s], selectedSessionID: id, preferences: Preferences())
        let restored = try JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(saved)).preparedForRestore()
        f.sessions.restore(sessions: restored.sessions, selected: id, favorites: [])
        if otherAgent { switchTo(f, id, f.other) } else { select(f, id, b) }
        let request = try await turn(f, id, otherAgent ? f.second : child, "segue", reply: "ok", run: "b1", ref: "sessao-b")
        let items = request.history?.entries.map(\.text).joined(separator: "\n") ?? ""
        for text in [request.text, items] {
            let leaks = text.contains(value) || text.contains(value.dropFirst(4))
            #expect(!leaks)
            for useful in ["trecho útil", "comentário útil", "erro inteiro", "erro em partes", "erro longo"] { #expect(text.contains(useful), "\(useful)") }
        }
        let keeps = f.sessions.session(id)?.messages[0].contextSnapshot.first?.scope?.contains(value) == true
        #expect(keeps)
    }
}
