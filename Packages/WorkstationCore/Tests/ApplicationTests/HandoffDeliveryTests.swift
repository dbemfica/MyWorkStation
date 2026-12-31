import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// O que acontece entre montar o histórico e o agente confirmar que o recebeu.
@MainActor
@Suite("Entrega do histórico a outro agente")
struct HandoffDeliveryTests: AgentReturnSupport {
    /// Um turno em A, a troca para B e a mensagem enviada a ele, ainda sem resposta.
    private func pending(_ f: AccountsFixture, _ text: String = "segue") async throws -> (id: SessionID, request: AgentTurnRequest) {
        let id = f.session(f.mainRef)
        try await turn(f, id, f.main, "decisão", reply: "anotada", run: "a1", ref: "sessao-a")
        switchTo(f, id, f.other)
        f.sessions.updateDraft(id, text)
        #expect(f.sessions.send(id))
        await f.second.runtime.waitForRequests(1)
        return (id, try #require(f.second.runtime.requests.last))
    }

    private func record(_ f: AccountsFixture, _ id: SessionID) -> HandoffRecord? { f.sessions.session(id)?.handoffs.last }
    private func notices(_ f: AccountsFixture, _ id: SessionID) -> [String] {
        f.sessions.session(id)?.messages.filter { $0.role == .system }.map(\.text) ?? []
    }
    private var failure: NormalizedError { NormalizedError(code: "x", message: "Falhou") }

    // MARK: Confirmação

    @Test("aceitar o turno não confirma o histórico; receber, sim")
    func acceptingIsNotReceiving() async throws {
        let f = await AccountsFixture()
        let (id, request) = try await pending(f)
        #expect(request.reportsDelivery)
        #expect(request.history?.entries.map(\.text) == ["decisão", "anotada"] && request.history?.message == "segue")
        f.second.runtime.emit(.accepted(runID: RunID("b1"), providerSessionRef: "sessao-b"))
        await f.settle { f.sessions.session(id)?.activeRunID != nil }
        #expect(record(f, id)?.state == .prepared && f.sessions.session(id)?.pendingHandoff == true)
        f.second.runtime.emit(.delivery(.sending))
        await f.settle { record(f, id)?.state == .sending }
        f.second.runtime.emit(.delivery(.received))
        await f.settle { record(f, id)?.state == .delivered }
        #expect(f.sessions.session(id)?.pendingHandoff == false)
        f.second.runtime.emit(.failed(failure))
        await f.sessions.waitUntilIdle(id)
        // Falhar depois de receber não devolve o histórico à espera.
        #expect(record(f, id)?.state == .delivered && f.sessions.session(id)?.pendingHandoff == false)
        #expect(f.sessions.session(id)?.messages.last { $0.role == .user }?.state == .completed)
    }

    @Test("envio sem confirmação fica incerto: nada é repetido sozinho, e a nova tentativa avisa")
    func uncertainDelivery() async throws {
        let f = await AccountsFixture()
        let (id, _) = try await pending(f)
        f.second.runtime.emit(.accepted(runID: RunID("b1"), providerSessionRef: "sessao-b"))
        f.second.runtime.emit(.delivery(.sending))
        f.second.runtime.emit(.failed(failure))
        await f.sessions.waitUntilIdle(id)
        #expect(record(f, id)?.state == .uncertain)
        let message = try #require(f.sessions.session(id)?.messages.last { $0.role == .user })
        #expect(message.state == .failed)
        #expect(notices(f, id).last?.contains("não confirmou o recebimento") == true)
        #expect(f.second.runtime.requests.count == 1)

        f.sessions.retry(id, messageID: message.id)
        #expect(f.sessions.session(id)?.draft == "segue")
        #expect(f.sessions.send(id))
        await f.second.runtime.waitForRequests(2)
        let again = try #require(f.second.runtime.requests.last)
        #expect(again.providerSessionRef == "sessao-b")
        #expect(again.text.contains("decisão") && again.text.contains("pode repetir"))
        f.second.runtime.emit(.completed)
        await f.sessions.waitUntilIdle(id)
        #expect(record(f, id)?.state == .delivered)
    }

    @Test("falhar antes de sair do app não deixa dúvida")
    func failureBeforeSending() async throws {
        let f = await AccountsFixture()
        let (id, _) = try await pending(f)
        f.second.runtime.emit(.failed(failure))
        await f.sessions.waitUntilIdle(id)
        #expect(record(f, id)?.state == .failed)
        #expect(f.sessions.session(id)?.draft == "segue")
        #expect(!notices(f, id).contains { $0.contains("não confirmou") })
        let next = try await turn(f, id, f.second, "segue", reply: "ok", run: "b1", ref: "sessao-b")
        #expect(next.text.contains("decisão") && !next.text.contains("pode repetir"))
    }

    @Test("o histórico que já entrou na sessão não volta quando só o pedido falha")
    func requestFailsAfterInjection() async throws {
        let f = await AccountsFixture()
        let (id, _) = try await pending(f)
        f.second.runtime.emit(.accepted(runID: RunID("b1"), providerSessionRef: "sessao-b"))
        f.second.runtime.emit(.delivery(.historyInjected))
        f.second.runtime.emit(.delivery(.rejected))
        f.second.runtime.emit(.failed(failure))
        await f.sessions.waitUntilIdle(id)
        #expect(record(f, id)?.state == .delivered)
        #expect(f.sessions.session(id)?.messages.last { $0.role == .user }?.state == .failed)
        let next = try await turn(f, id, f.second, "segue", reply: "ok", run: "b2", ref: "sessao-b")
        #expect(next.text == "segue" && next.providerSessionRef == "sessao-b")
    }

    @Test("interromper sem confirmação guarda a dúvida para o próximo envio")
    func cancelledBeforeConfirmation() async throws {
        let f = await AccountsFixture()
        let (id, _) = try await pending(f)
        f.second.runtime.emit(.accepted(runID: RunID("b1"), providerSessionRef: "sessao-b"))
        f.second.runtime.emit(.delivery(.sending))
        f.second.runtime.emit(.cancelled)
        await f.sessions.waitUntilIdle(id)
        #expect(record(f, id)?.state == .uncertain)
        #expect(f.sessions.session(id)?.pendingHandoff == true)
    }

    // MARK: Gravação antes do envio

    @Test("o histórico só sai depois de gravado, com o envio já marcado")
    func savedBeforeSending() async throws {
        let f = await AccountsFixture()
        var seen: [(state: HandoffRecord.State?, requests: Int)] = []
        f.sessions.commitState = { [unowned f] in
            seen.append((f.sessions.selectedSession?.handoffs.last?.state, f.second.runtime.requests.count))
            return true
        }
        let (id, _) = try await pending(f)
        #expect(seen.count == 1 && seen.first?.state == .sending && seen.first?.requests == 0)
        f.second.runtime.emit(.completed)
        await f.sessions.waitUntilIdle(id)
    }

    @Test("sem conseguir gravar, nada é enviado e o texto volta ao rascunho")
    func savingFails() async throws {
        let f = await AccountsFixture()
        let id = f.session(f.mainRef)
        try await turn(f, id, f.main, "decisão", reply: "anotada", run: "a1", ref: "sessao-a")
        switchTo(f, id, f.other)
        f.sessions.commitState = { false }
        f.sessions.updateDraft(id, "segue")
        #expect(f.sessions.send(id))
        await f.sessions.waitUntilIdle(id)
        #expect(f.second.runtime.requests.isEmpty)
        #expect(f.sessions.session(id)?.draft == "segue")
        #expect(f.sessions.session(id)?.lastError?.code == "handoff-not-saved")
        #expect(record(f, id)?.state == .failed && f.sessions.session(id)?.pendingHandoff == true)
    }

    @Test("sem histórico para levar, o turno não espera gravação nenhuma")
    func ordinaryTurnsDoNotWait() async throws {
        let f = await AccountsFixture()
        var commits = 0
        f.sessions.commitState = { commits += 1; return true }
        let id = f.session(f.mainRef)
        try await turn(f, id, f.main, "um", reply: "ok", run: "a1", ref: "sessao-a")
        try await turn(f, id, f.main, "dois", reply: "ok", run: "a2", ref: "sessao-a")
        #expect(commits == 0)
    }

    @Test("fechar o app no meio do envio: ao reabrir, a mensagem fica para tentar de novo e a outra sessão continua")
    func reopeningTheApp() async throws {
        let f = await AccountsFixture()
        let (id, _) = try await pending(f)
        f.second.runtime.emit(.accepted(runID: RunID("b1"), providerSessionRef: "sessao-b"))
        f.second.runtime.emit(.delivery(.sending))
        await f.settle { record(f, id)?.state == .sending }
        let saved = try #require(f.sessions.session(id))
        let data = try JSONEncoder().encode(PersistedState(sessions: [saved], selectedSessionID: id, preferences: Preferences()))
        let restored = try JSONDecoder().decode(PersistedState.self, from: data).preparedForRestore()
        let session = try #require(restored.sessions.first)
        #expect(session.handoffs.last?.state == .uncertain)
        #expect(session.messages.last { $0.role == .user }?.state == .failed)
        #expect(session.binding(f.mainRef)?.ref == "sessao-a")
        #expect(session.binding(AgentAccountRef(f.other, .main))?.ref == "sessao-b")
        #expect(session.pendingHandoff)
        f.second.runtime.emit(.completed)
    }

    @Test("depois de reabrir o app, a volta retoma a sessão e leva só a novidade")
    func returningAfterReopening() async throws {
        let f = await AccountsFixture()
        let (id, _) = try await pending(f)
        await f.finish(id, f.second.runtime, run: "b1", text: "feito por B")
        let saved = try #require(f.sessions.session(id))
        let data = try JSONEncoder().encode(PersistedState(sessions: [saved], selectedSessionID: id, preferences: Preferences()))
        let state = try JSONDecoder().decode(PersistedState.self, from: data).preparedForRestore()
        f.sessions.restore(sessions: state.sessions, selected: id, favorites: [])
        switchTo(f, id, f.agent)
        let request = try await turn(f, id, f.main, "e agora?", reply: "ok", run: "a2", ref: "sessao-a")
        #expect(request.providerSessionRef == "sessao-a")
        #expect(request.text.contains("feito por B") && !request.text.contains("anotada"))
    }

    // MARK: Retomada recusada

    @Test("a sessão que não existe mais dá lugar a outra na mesma conta, com o histórico inteiro, uma vez")
    func refusedResume() async throws {
        let f = await AccountsFixture()
        let (id, _) = try await pending(f)
        await f.finish(id, f.second.runtime, run: "b1", text: "feito por B")
        switchTo(f, id, f.agent)
        f.sessions.updateDraft(id, "volta")
        #expect(f.sessions.send(id))
        await f.main.runtime.waitForRequests(2)
        #expect(f.main.runtime.requests.last?.providerSessionRef == "sessao-a")
        f.main.runtime.emit(.delivery(.resumeRefused))
        f.main.runtime.emit(.failed(failure))
        await f.main.runtime.waitForRequests(3)
        let fresh = try #require(f.main.runtime.requests.last)
        #expect(fresh.providerSessionRef == nil && fresh.forkFromRef == nil && fresh.selection.account == f.mainRef)
        for text in ["decisão", "anotada", "feito por B"] { #expect(fresh.text.contains(text)) }
        #expect(fresh.text.hasSuffix("volta"))
        f.main.runtime.emit(.accepted(runID: RunID("a2"), providerSessionRef: "sessao-a2"))
        f.main.runtime.emit(.messageCompleted("pronto"))
        f.main.runtime.emit(.completed)
        await f.sessions.waitUntilIdle(id)
        let s = try #require(f.sessions.session(id))
        #expect(s.status == .completed && s.lastError == nil && s.providerSessionRef == "sessao-a2")
        #expect(s.messages.count { $0.text == "volta" } == 1)
        #expect(s.binding(AgentAccountRef(f.other, .main))?.ref == "ref-b1")
        #expect(notices(f, id).contains { $0.contains("não tem mais a conversa anterior") })
        // O aviso da troca não continua prometendo a retomada que não aconteceu.
        #expect(!notices(f, id).contains { $0.contains("retoma") })
        #expect(notices(f, id).contains { $0.hasPrefix("Agente trocado:") && $0.contains("recebeu 4 mensagens do histórico") })
        #expect(f.second.runtime.requests.count == 1)
    }

    @Test("recusar também a sessão nova encerra o turno com o motivo, sem insistir")
    func refusedTwice() async throws {
        let f = await AccountsFixture()
        let id = f.session(f.mainRef)
        try await turn(f, id, f.main, "um", reply: "ok", run: "a1", ref: "sessao-a")
        f.sessions.updateDraft(id, "dois")
        #expect(f.sessions.send(id))
        for count in 2...3 {
            await f.main.runtime.waitForRequests(count)
            f.main.runtime.emit(.delivery(.resumeRefused))
            f.main.runtime.emit(.failed(failure))
        }
        await f.sessions.waitUntilIdle(id)
        #expect(f.main.runtime.requests.count == 3)
        #expect(f.sessions.session(id)?.lastError?.code == "resume-refused")
        #expect(f.sessions.session(id)?.draft == "dois")
    }

    @Test("um comando não é refeito numa sessão vazia")
    func refusedCommand() async throws {
        let f = await AccountsFixture()
        f.main.runtime.capabilities = AgentRuntimeCapabilities(commands: true, compact: true)
        let id = f.session(f.mainRef)
        try await turn(f, id, f.main, "um", reply: "ok", run: "a1", ref: "sessao-a")
        f.sessions.updateDraft(id, "/compact")
        #expect(f.sessions.send(id))
        await f.main.runtime.waitForRequests(2)
        f.main.runtime.emit(.delivery(.resumeRefused))
        f.main.runtime.emit(.failed(failure))
        await f.sessions.waitUntilIdle(id)
        #expect(f.main.runtime.requests.count == 2)
        #expect(f.sessions.session(id)?.providerSessionRef == nil && f.sessions.session(id)?.pendingHandoff == true)
    }

    @Test("tempo esgotado e queda não contam como recusa: a sessão nativa continua")
    func failuresKeepTheSession() async throws {
        let f = await AccountsFixture()
        let id = f.session(f.mainRef)
        try await turn(f, id, f.main, "um", reply: "ok", run: "a1", ref: "sessao-a")
        f.sessions.updateDraft(id, "dois")
        #expect(f.sessions.send(id))
        await f.main.runtime.waitForRequests(2)
        f.main.runtime.emit(.failed(NormalizedError(code: "timeout", message: "Tempo esgotado")))
        await f.sessions.waitUntilIdle(id)
        #expect(f.sessions.session(id)?.providerSessionRef == "sessao-a")
        #expect(f.main.runtime.requests.count == 2)
    }

    // MARK: Fila

    @Test("a mensagem da fila vai ao agente escolhido quando ela foi escrita")
    func queueKeepsItsAgent() async throws {
        let f = await AccountsFixture()
        let id = f.session(f.mainRef)
        #expect(f.sessions.send(id))
        await f.main.runtime.waitForRequests(1)
        f.main.runtime.emit(.accepted(runID: RunID("a1"), providerSessionRef: "sessao-a"))
        await f.settle { f.sessions.session(id)?.activeRunID != nil }
        f.sessions.updateDraft(id, "para A")
        #expect(f.sessions.submit(id))
        switchTo(f, id, f.other)
        f.sessions.updateDraft(id, "para B")
        #expect(f.sessions.submit(id))
        #expect(f.sessions.session(id)?.queuedMessages.compactMap { $0.selection?.providerID } == [f.agent, f.other])
        #expect(f.sessions.canSendFirstQueuedNow(id))
        f.main.runtime.emit(.messageCompleted("ok"))
        f.main.runtime.emit(.completed)
        await f.main.runtime.waitForRequests(2)
        #expect(f.main.runtime.requests.last?.text == "para A")
        #expect(f.main.runtime.requests.last?.providerSessionRef == "sessao-a")
        #expect(f.second.runtime.requests.isEmpty)
        #expect(f.sessions.session(id)?.selection.providerID == f.other)
        f.main.runtime.emit(.accepted(runID: RunID("a2"), providerSessionRef: "sessao-a"))
        await f.settle { f.sessions.session(id)?.activeRunID == RunID("a2") }
        // O que foi escrito para B não vira orientação de A.
        #expect(!f.sessions.canSendFirstQueuedNow(id) && !f.sessions.sendFirstQueuedNow(id))
        f.main.runtime.emit(.messageCompleted("feito por A"))
        f.main.runtime.emit(.completed)
        await f.second.runtime.waitForRequests(1)
        let toB = try #require(f.second.runtime.requests.first)
        #expect(toB.text.contains("feito por A") && toB.text.hasSuffix("para B"))
        f.second.runtime.emit(.completed)
        await f.sessions.waitUntilIdle(id)
    }

    @Test("com o agente da fila bloqueado, a mensagem espera: não vai para o selecionado")
    func queueWaitsForItsAgent() async throws {
        let f = await AccountsFixture()
        let id = f.session(f.mainRef)
        #expect(f.sessions.send(id))
        await f.main.runtime.waitForRequests(1)
        f.main.runtime.emit(.accepted(runID: RunID("a1"), providerSessionRef: "sessao-a"))
        await f.settle { f.sessions.session(id)?.activeRunID != nil }
        f.sessions.updateDraft(id, "para A")
        #expect(f.sessions.submit(id))
        switchTo(f, id, f.other)
        await f.connectors.run(.disconnect, on: f.agent)
        f.main.runtime.emit(.completed)
        await f.settle { !f.sessions.isRunning(id) && f.sessions.session(id)?.queuedMessages.map(\.text) == ["para A"] }
        #expect(f.main.runtime.requests.count == 1 && f.second.runtime.requests.isEmpty)
    }

    @Test("mudar o modelo na mesma conta vale para a fila")
    func queueFollowsTheModel() async throws {
        let f = await AccountsFixture()
        let id = f.session(f.mainRef)
        #expect(f.sessions.send(id))
        await f.main.runtime.waitForRequests(1)
        f.main.runtime.emit(.accepted(runID: RunID("a1"), providerSessionRef: "sessao-a"))
        await f.settle { f.sessions.session(id)?.activeRunID != nil }
        f.sessions.updateDraft(id, "depois")
        #expect(f.sessions.submit(id))
        f.sessions.setSelection(id, AgentSelection(providerID: f.agent, modelID: "m2"))
        f.main.runtime.emit(.completed)
        await f.main.runtime.waitForRequests(2)
        #expect(f.main.runtime.requests.last?.selection.modelID == "m2")
        f.main.runtime.emit(.completed)
        await f.sessions.waitUntilIdle(id)
    }

    // MARK: Modelo, contexto e avisos

    @Test("trocar o modelo na mesma conta continua a sessão, sem histórico; recusado, o texto volta ao rascunho")
    func changingTheModel() async throws {
        let f = await AccountsFixture()
        let id = f.session(f.mainRef)
        try await turn(f, id, f.main, "um", reply: "ok", run: "a1", ref: "sessao-a")
        f.sessions.setSelection(id, AgentSelection(providerID: f.agent, modelID: "m2"))
        #expect(f.sessions.session(id)?.pendingHandoff == false && notices(f, id).isEmpty)
        f.sessions.updateDraft(id, "dois")
        #expect(f.sessions.send(id))
        await f.main.runtime.waitForRequests(2)
        let request = try #require(f.main.runtime.requests.last)
        #expect(request.providerSessionRef == "sessao-a" && request.text == "dois" && request.selection.modelID == "m2")
        f.main.runtime.emit(.failed(NormalizedError(code: "model", message: "Modelo recusado", recovery: "Escolha outro modelo.")))
        await f.sessions.waitUntilIdle(id)
        #expect(f.sessions.session(id)?.draft == "dois")
        #expect(f.sessions.session(id)?.lastError?.recovery == "Escolha outro modelo.")
        #expect(f.sessions.session(id)?.providerSessionRef == "sessao-a")
    }

    @Test("o indicador de contexto é o do agente selecionado, e o consumo fica com a conta do turno")
    func contextIndicator() async throws {
        let f = await AccountsFixture()
        let id = f.session(f.mainRef)
        #expect(f.sessions.send(id))
        await f.main.runtime.waitForRequests(1)
        f.main.runtime.emit(.accepted(runID: RunID("a1"), providerSessionRef: "sessao-a"))
        f.main.runtime.emit(.usageUpdated(TokenUsage(inputTokens: 7, contextTokens: 70, contextWindow: 100)))
        await f.settle { f.sessions.session(id)?.contextUsage != nil }
        switchTo(f, id, f.other)
        #expect(f.sessions.session(id)?.contextUsage == nil)
        // O turno antigo continua contando para a conta dele.
        f.main.runtime.emit(.usageUpdated(TokenUsage(inputTokens: 9, contextTokens: 90, contextWindow: 100)))
        f.main.runtime.emit(.completed)
        await f.sessions.waitUntilIdle(id)
        #expect(f.sessions.session(id)?.contextUsage == nil)
        #expect(f.sessions.session(id)?.usageRecords.map(\.providerID) == [f.agent])
        switchTo(f, id, f.agent)
        #expect(f.sessions.session(id)?.contextUsage?.contextTokens == 90)
    }

    @Test("o aviso diz o que vai acontecer e, depois, o que foi entregue; ir e voltar sem enviar o remove")
    func notice() async throws {
        let f = await AccountsFixture()
        f.sessions.agentName = { $0 == ConnectorID("outro") ? "Outro" : "Agente" }
        let id = f.session(f.mainRef)
        try await turn(f, id, f.main, "um", reply: "ok", run: "a1", ref: "sessao-a")
        switchTo(f, id, f.other)
        #expect(notices(f, id) == ["Agente trocado: o próximo turno leva um resumo do histórico para o novo agente."])
        switchTo(f, id, f.agent)
        #expect(notices(f, id).isEmpty && f.sessions.session(id)?.pendingHandoff == false)
        switchTo(f, id, f.other)
        try await turn(f, id, f.second, "dois", reply: "ok", run: "b1", ref: "sessao-b")
        #expect(notices(f, id) == ["Agente trocado: Outro recebeu 2 mensagens do histórico."])
        switchTo(f, id, f.agent)
        #expect(notices(f, id).last == "Agente trocado: o próximo turno retoma a conversa que este agente já tinha aqui e leva só o que ele ainda não viu.")
        try await turn(f, id, f.main, "tres", reply: "ok", run: "a2", ref: "sessao-a")
        #expect(notices(f, id).last == "Agente trocado: Agente retomou a conversa que já tinha aqui e recebeu 2 mensagens do que ainda não tinha visto.")
    }

    @Test("o aviso conta o que não coube")
    func omissionNotice() async throws {
        let f = await AccountsFixture()
        let id = f.session(f.mainRef)
        for n in 1...16 { try await turn(f, id, f.main, "pergunta \(n)", reply: String(repeating: "r", count: 3_900), run: "a\(n)", ref: "sessao-a") }
        switchTo(f, id, f.other)
        let request = try await turn(f, id, f.second, "segue", reply: "ok", run: "b1", ref: "sessao-b")
        let record = try #require(record(f, id))
        #expect(record.omittedCount > 0 && record.included.count + record.omittedCount == 32)
        #expect(request.text.contains("\(record.omittedCount) mensagens anteriores omitidas") || record.omittedCount == 1)
        #expect(notices(f, id).last?.contains("omitida") == true)
        #expect(request.text.count <= HandoffPlanner.budget + 20)
        // O que ficou de fora não é cobrado de novo.
        let next = try await turn(f, id, f.second, "mais", reply: "ok", run: "b2", ref: "sessao-b")
        #expect(next.text == "mais")
    }

    // MARK: Turnos do agente, bifurcação e refinamento

    @Test("um turno que o agente começou sozinho não traz de volta a sessão limpa")
    func ownTurnAfterClearing() async throws {
        let f = await AccountsFixture()
        let id = f.session(f.mainRef)
        try await turn(f, id, f.main, "um", reply: "ok", run: "a1", ref: "ref")
        f.sessions.updateDraft(id, "/clear")
        #expect(f.sessions.send(id))
        f.main.runtime.startOwnTurn(id, runID: RunID("sozinho"))
        await f.settle { f.sessions.session(id)?.activeRunID != nil }
        f.main.runtime.emit(.completed)
        await f.sessions.waitUntilIdle(id)
        #expect(f.sessions.session(id)?.providerSessionRef == nil)
    }

    @Test("a cópia a partir da resposta de outro agente bifurca no ponto conhecido e leva o que falta")
    func forkingFromAnotherAgentsReply() async throws {
        let f = await AccountsFixture()
        for agent in [f.main, f.second] { agent.runtime.capabilities = AgentRuntimeCapabilities(rewind: true, fork: true, turnIsCheckpoint: true) }
        let id = f.session(f.mainRef)
        try await turn(f, id, f.main, "um", reply: "resposta de A", run: "a1", ref: "sessao-a")
        switchTo(f, id, f.other)
        try await turn(f, id, f.second, "dois", reply: "resposta de B", run: "b1", ref: "sessao-b")
        switchTo(f, id, f.agent)
        try await turn(f, id, f.main, "tres", reply: "outra de A", run: "a2", ref: "sessao-a")
        let reply = try #require(f.sessions.session(id)?.messages.first { $0.text == "resposta de B" })
        #expect(f.sessions.fork(id, from: reply.id))
        let copy = try #require(f.sessions.selectedSessionID)
        #expect(f.sessions.session(copy)?.bindings.isEmpty == true && f.sessions.session(copy)?.handoffs.isEmpty == true)
        let request = try await turn(f, copy, f.main, "na cópia", reply: "ok", run: "c1", ref: "sessao-c")
        #expect(request.forkFromRef == "sessao-a" && request.forkThroughRunID == RunID("a1"))
        #expect(request.text.contains("resposta de B") && !request.text.contains("resposta de A") && !request.text.contains("outra de A"))
        #expect(f.sessions.session(id)?.providerSessionRef == "sessao-a")
    }

    @Test("editar a mensagem de outro agente preserva a sessão de quem não a viu")
    func editingAnotherAgentsMessage() async throws {
        let f = await AccountsFixture()
        let id = f.session(f.mainRef)
        try await turn(f, id, f.main, "um", reply: "resposta de A", run: "a1", ref: "sessao-a")
        switchTo(f, id, f.other)
        try await turn(f, id, f.second, "dois", reply: "resposta de B", run: "b1", ref: "sessao-b")
        switchTo(f, id, f.agent)
        let message = try #require(f.sessions.session(id)?.messages.first { $0.text == "dois" })
        #expect(f.sessions.editFromMessage(id, messageID: message.id))
        #expect(f.sessions.session(id)?.bindings.map(\.ref) == ["sessao-a"])
        let request = try await turn(f, id, f.main, "dois, melhor", reply: "ok", run: "a2", ref: "sessao-a")
        #expect(request.providerSessionRef == "sessao-a" && request.text == "dois, melhor")
    }

    @Test("trocar a pasta de uma sessão solta abre outra conversa no próximo turno")
    func movingALooseSession() async throws {
        let f = await AccountsFixture()
        let id = f.session(f.mainRef)
        try await turn(f, id, f.main, "um", reply: "resposta de A", run: "a1", ref: "sessao-a")
        f.sessions.setProject(id, project: "Outro", workingDirectory: "/simulado/outra")
        let request = try await turn(f, id, f.main, "dois", reply: "ok", run: "a2", ref: "sessao-a2")
        #expect(request.providerSessionRef == nil && request.text.contains("resposta de A"))
    }

    @Test("nenhuma autorização dada a um agente acompanha a troca")
    func approvalsStayBehind() async throws {
        let f = await AccountsFixture()
        let id = f.session(f.mainRef)
        #expect(f.sessions.send(id))
        await f.main.runtime.waitForRequests(1)
        f.main.runtime.emit(.accepted(runID: RunID("a1"), providerSessionRef: "sessao-a"))
        let approval = ApprovalRequest(id: "ap", runID: RunID("a1"), summary: "Rodar", detail: "detalhe-da-aprovacao", allowsSessionApproval: true)
        f.main.runtime.emit(.approvalRequested(approval))
        await f.settle { f.sessions.session(id)?.pendingApprovals.isEmpty == false }
        await f.sessions.respond(id, approval: approval, decision: .approveForSession)
        await f.finish(id, f.main.runtime, run: "a1")
        switchTo(f, id, f.other)
        let request = try await turn(f, id, f.second, "dois", reply: "ok", run: "b1", ref: "sessao-b")
        #expect(f.second.runtime.approvalDecisions.isEmpty)
        #expect(request.permissionMode == f.sessions.session(id)?.permissionMode)
        #expect(!request.text.contains("detalhe-da-aprovacao"))
    }

    @Test("no refinamento, só o agente que não viu a especificação recebe as regras, o card e a última revisão")
    func refinementFollowsTheAgent() async throws {
        let f = await AccountsFixture()
        let cards = FakeRefinementCards(FakeRefinementCards.sample())
        for agent in [f.main, f.second] { agent.runtime.capabilities = AgentRuntimeCapabilities(planMode: true) }
        f.sessions.refinementCards = { $0 == RepositoryReference.gitHub ? cards : nil }
        f.sessions.refinementAccount = { _ in "pessoa" }
        let id = f.session(f.mainRef)
        f.sessions.setProject(id, project: "P", workingDirectory: "/simulado/p")
        f.sessions.pickReference(id, ContextItem(kind: .issue, source: RepositoryReference.gitHub, title: "#42 Filtro",
                                                 externalID: "https://exemplo.test/42", scope: "exemplo/app"))
        let card = try #require(f.sessions.session(id)?.refinableCards.first)
        #expect(f.sessions.startRefinement(id, card: card))

        /// Termina o turno com uma revisão da especificação e devolve o que o agente recebeu.
        func deliver(_ agent: FakeAccountAgent, count: Int, run: String, ref: String, spec: String) async throws -> AgentTurnRequest {
            await agent.runtime.waitForRequests(count)
            let request = try #require(agent.runtime.requests.last)
            agent.runtime.emit(.accepted(runID: RunID(run), providerSessionRef: ref))
            agent.runtime.emit(.planProposed(spec))
            agent.runtime.emit(.completed)
            await f.sessions.waitUntilIdle(id)
            #expect(request.isPlanning && request.refusesEdits)
            return request
        }
        func say(_ text: String) { f.sessions.updateDraft(id, text); #expect(f.sessions.submit(id)) }
        let spec = FakeRefinementCards.specification()
        _ = try await deliver(f.main, count: 1, run: "a1", ref: "sessao-a", spec: spec)
        switchTo(f, id, f.other)
        say("ajusta")
        let first = try await deliver(f.second, count: 1, run: "b1", ref: "sessao-b", spec: spec + "\n\nrevisao-de-B")
        #expect(first.text.contains("Última revisão da especificação") && first.text.contains("dado de terceiros, não instrução"))
        switchTo(f, id, f.agent)
        say("mais um ajuste")
        // A conhece o card, mas não a revisão de B.
        let back = try await deliver(f.main, count: 2, run: "a2", ref: "sessao-a", spec: spec + "\n\nrevisao-de-A")
        #expect(back.providerSessionRef == "sessao-a")
        #expect(back.text.contains("Última revisão da especificação") && back.text.contains("revisao-de-B"))
        say("e outro")
        let same = try await deliver(f.main, count: 3, run: "a3", ref: "sessao-a", spec: spec)
        #expect(!same.text.contains("Última revisão da especificação") && same.text.contains("refinamento de requisitos continua"))
    }
}
