import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// Passos comuns dos testes de troca.
@MainActor
protocol AgentReturnSupport {}

extension AgentReturnSupport {
    func switchTo(_ f: AccountsFixture, _ id: SessionID, _ provider: ConnectorID) {
        f.sessions.setSelection(id, AgentSelection(providerID: provider, modelID: provider == f.other ? "o" : "m"))
    }

    /// Um turno inteiro no agente: devolve o que ele recebeu.
    @discardableResult
    func turn(_ f: AccountsFixture, _ id: SessionID, _ agent: FakeAccountAgent, _ text: String, reply: String, run: String,
                      ref: String) async throws -> AgentTurnRequest {
        let before = agent.runtime.requests.count
        f.sessions.updateDraft(id, text)
        #expect(f.sessions.send(id))
        await agent.runtime.waitForRequests(before + 1)
        let request = try #require(agent.runtime.requests.last)
        agent.runtime.emit(.accepted(runID: RunID(run), providerSessionRef: ref))
        agent.runtime.emit(.messageCompleted(reply))
        agent.runtime.emit(.completed)
        await f.sessions.waitUntilIdle(id)
        return request
    }
}

/// Ida e volta entre agentes na mesma conversa: cada um retoma a sessão dele e recebe só o que ainda não viu.
@MainActor
@Suite("Volta a um agente da conversa")
struct AgentReturnTests: AgentReturnSupport {
    @Test("seis turnos entre dois agentes: cada volta retoma a sessão e leva só a novidade")
    func theSixTurnExample() async throws {
        let f = await AccountsFixture()
        let id = f.session(f.mainRef)
        try await turn(f, id, f.main, "pergunta um", reply: "resposta um", run: "a1", ref: "sessao-a")
        let second = try await turn(f, id, f.main, "pergunta dois", reply: "resposta dois", run: "a2", ref: "sessao-a")
        #expect(second.providerSessionRef == "sessao-a" && second.text == "pergunta dois")

        switchTo(f, id, f.other)
        let third = try await turn(f, id, f.second, "pergunta tres", reply: "resposta tres", run: "b1", ref: "sessao-b")
        #expect(third.providerSessionRef == nil)
        for text in ["pergunta um", "resposta um", "pergunta dois", "resposta dois"] { #expect(third.text.contains(text)) }
        let fourth = try await turn(f, id, f.second, "pergunta quatro", reply: "resposta quatro", run: "b2", ref: "sessao-b")
        #expect(fourth.providerSessionRef == "sessao-b" && fourth.text == "pergunta quatro")

        switchTo(f, id, f.agent)
        let fifth = try await turn(f, id, f.main, "pergunta cinco", reply: "resposta cinco", run: "a3", ref: "sessao-a")
        #expect(fifth.providerSessionRef == "sessao-a")
        for text in ["pergunta tres", "resposta tres", "pergunta quatro", "resposta quatro"] { #expect(fifth.text.contains(text)) }
        #expect(!fifth.text.contains("pergunta um") && !fifth.text.contains("resposta dois"))
        #expect(fifth.text.hasSuffix("pergunta cinco"))

        switchTo(f, id, f.other)
        let sixth = try await turn(f, id, f.second, "pergunta seis", reply: "resposta seis", run: "b3", ref: "sessao-b")
        #expect(sixth.providerSessionRef == "sessao-b")
        #expect(sixth.text.contains("pergunta cinco") && sixth.text.contains("resposta cinco"))
        #expect(!sixth.text.contains("pergunta quatro") && !sixth.text.contains("resposta tres"))

        let texts = f.sessions.session(id)?.messages.filter { $0.role == .user }.map(\.text)
        #expect(texts == ["pergunta um", "pergunta dois", "pergunta tres", "pergunta quatro", "pergunta cinco", "pergunta seis"])
    }

    @Test("o que foi limpo não vai para o outro agente")
    func clearedHistoryStaysOut() async throws {
        let f = await AccountsFixture()
        let id = f.session(f.mainRef)
        try await turn(f, id, f.main, "assunto limpo", reply: "resposta limpa", run: "a1", ref: "sessao-a")
        f.sessions.updateDraft(id, "/clear")
        #expect(f.sessions.send(id))
        let after = try await turn(f, id, f.main, "assunto novo", reply: "resposta nova", run: "a2", ref: "sessao-a2")
        #expect(after.providerSessionRef == nil && after.text == "assunto novo")
        switchTo(f, id, f.other)
        let request = try await turn(f, id, f.second, "segue", reply: "ok", run: "b1", ref: "sessao-b")
        #expect(request.text.contains("assunto novo"))
        #expect(!request.text.contains("assunto limpo") && !request.text.contains("resposta limpa"))
    }

    @Test("limpar encerra o processo do agente, e a sessão limpa não volta por outro agente")
    func clearingForgetsEverySession() async throws {
        let f = await AccountsFixture()
        let id = f.session(f.mainRef)
        try await turn(f, id, f.main, "um", reply: "ok", run: "a1", ref: "sessao-a")
        switchTo(f, id, f.other)
        try await turn(f, id, f.second, "dois", reply: "ok", run: "b1", ref: "sessao-b")
        f.sessions.updateDraft(id, "/clear")
        #expect(f.sessions.send(id))
        await f.settle { f.main.runtime.closed == [id] && f.second.runtime.closed == [id] }
        switchTo(f, id, f.agent)
        #expect(f.sessions.session(id)?.pendingHandoff == false)
        let request = try await turn(f, id, f.main, "recomeça", reply: "ok", run: "a2", ref: "sessao-c")
        #expect(request.providerSessionRef == nil && request.text == "recomeça")
    }

    @Test("um comando logo depois da troca sai como comando, e o histórico vai na mensagem seguinte")
    func aCommandPostponesTheHistory() async throws {
        let f = await AccountsFixture()
        f.second.runtime.capabilities = AgentRuntimeCapabilities(commands: true, compact: true)
        let id = f.session(f.mainRef)
        try await turn(f, id, f.main, "decisão antiga", reply: "anotado", run: "a1", ref: "sessao-a")
        switchTo(f, id, f.other)
        let review = try await turn(f, id, f.second, "/review o diff", reply: "revisado", run: "b1", ref: "sessao-b")
        #expect(review.text == "/review o diff")
        let compact = try await turn(f, id, f.second, "/compact", reply: "compactado", run: "b2", ref: "sessao-b")
        #expect(compact.command == .compact && !compact.text.contains("decisão antiga"))
        #expect(f.sessions.session(id)?.pendingHandoff == true)
        let next = try await turn(f, id, f.second, "agora sim", reply: "ok", run: "b3", ref: "sessao-b")
        #expect(next.providerSessionRef == "sessao-b")
        #expect(next.text.contains("decisão antiga") && next.text.hasSuffix("agora sim"))
        #expect(!next.text.contains("revisado"))
        #expect(f.sessions.session(id)?.pendingHandoff == false)
    }

    @Test("editar uma mensagem não usa o ponto de retorno de outro agente")
    func editingIgnoresAnotherAgentsCheckpoint() async throws {
        let f = await AccountsFixture()
        for agent in [f.main, f.second] { agent.runtime.capabilities = AgentRuntimeCapabilities(rewind: true, fork: true, turnIsCheckpoint: true) }
        let id = f.session(f.mainRef)
        try await turn(f, id, f.main, "um", reply: "resposta de A", run: "a1", ref: "sessao-a")
        switchTo(f, id, f.other)
        try await turn(f, id, f.second, "dois", reply: "resposta de B", run: "b1", ref: "sessao-b")
        let message = try #require(f.sessions.session(id)?.messages.first { $0.text == "dois" })
        #expect(f.sessions.editFromMessage(id, messageID: message.id))
        let request = try await turn(f, id, f.second, "dois, melhor", reply: "ok", run: "b2", ref: "sessao-b2")
        #expect(request.forkThroughRunID != RunID("a1"))
        #expect(request.forkFromRef == nil && request.providerSessionRef == nil)
        #expect(request.text.contains("resposta de A") && !request.text.contains("resposta de B"))
    }
}
