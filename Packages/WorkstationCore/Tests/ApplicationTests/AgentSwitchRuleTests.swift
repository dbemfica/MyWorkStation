import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// Regra do app: a conversa nunca troca de agente nem de conta sem o usuário autorizar.
@MainActor
@Suite("Agente e conta só mudam com autorização")
struct AgentSwitchRuleTests {
    enum Stage: CaseIterable, Sendable { case draft, worked, paused, failed }

    /// Conversa na conta, em cada ponto do trabalho, com um rascunho à espera.
    private func conversation(_ f: AccountsFixture, _ ref: AgentAccountRef, _ runtime: FakeAgentRuntime, _ stage: Stage) async -> SessionID {
        let id = f.session(ref, model: ref.providerID == f.other ? "o" : "m")
        guard stage != .draft else { return id }
        f.sessions.send(id)
        await runtime.waitForRequests(1)
        if stage == .failed {
            runtime.emit(.accepted(runID: RunID("r"), providerSessionRef: "ref-r"))
            runtime.emit(.failed(NormalizedError(code: "x", message: "Falhou")))
            await f.sessions.waitUntilIdle(id)
        } else {
            await f.finish(id, runtime, run: "r")
        }
        if stage == .paused { f.sessions.pause(id) }
        f.sessions.updateDraft(id, "Continua")
        return id
    }

    // MARK: O que acontece sozinho

    @Test("o agente que desconecta não passa a conversa para outro", arguments: Stage.allCases)
    func disconnectedAgent(stage: Stage) async throws {
        let f = await AccountsFixture()
        let id = await conversation(f, f.mainRef, f.main.runtime, stage)
        let before = try #require(f.sessions.session(id))
        await f.connectors.run(.disconnect, on: f.agent)
        await f.loadCatalog()
        f.sessions.replaceMissingModels()
        #expect(f.sessions.session(id)?.selection == before.selection)
        #expect(f.sessions.session(id)?.draft == before.draft)
        f.sessions.send(id)
        #expect(f.second.runtime.requests.isEmpty)
        // De volta, continua onde estava.
        await f.connectors.run(.connect, on: f.agent)
        await f.loadCatalog()
        f.sessions.replaceMissingModels()
        #expect(f.sessions.session(id)?.selection == before.selection)
    }

    @Test("a conta que expira ou é removida bloqueia a conversa, sem passar para outra", arguments: Stage.allCases, [true, false])
    func lostAccount(stage: Stage, removed: Bool) async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let id = await conversation(f, b, child.runtime, stage)
        let sent = child.runtime.requests.count
        if removed { await f.accounts.remove(b) } else {
            child.setState(.sessionExpired)
            await f.accounts.recheck()
        }
        await f.loadCatalog()
        f.sessions.replaceMissingModels()
        #expect(f.sessions.session(id)?.selection.account == b)
        #expect(f.sessions.accountBlock(id) == (removed ? .removed : .needsConnection))
        #expect(!f.sessions.send(id))
        #expect(f.main.runtime.requests.isEmpty && f.second.runtime.requests.isEmpty)
        #expect(child.runtime.requests.count == sent)
    }

    @Test("ao abrir o app, o agente que conecta primeiro não fica com a conversa do outro")
    func slowAgentKeepsItsConversation() async {
        let f = await AccountsFixture()
        let chosen = AgentSelection(providerID: f.other, modelID: "o")
        var saved = AgentSession(title: "Nova sessão", project: "P", selection: chosen)
        saved.draft = "Rascunho"
        f.sessions.restore(sessions: [saved], selected: saved.id, favorites: [])
        f.sessions.catalog.removeAll { $0.providerID == f.other }
        f.sessions.replaceMissingModels()
        #expect(f.sessions.session(saved.id)?.selection == chosen)
    }

    @Test("a conversa que ainda não tem modelo recebe o primeiro disponível")
    func conversationWithoutAChoice() async {
        let f = await AccountsFixture()
        let saved = AgentSession(title: "Nova sessão", project: "P", selection: AgentSelection(providerID: ConnectorID("ausente"), modelID: ""))
        f.sessions.restore(sessions: [saved], selected: saved.id, favorites: [])
        f.sessions.replaceMissingModels()
        #expect(f.sessions.session(saved.id)?.selection == AgentSelection(providerID: f.agent, accountID: .main, modelID: "m"))
    }

    @Test("mudar a conta padrão, incluir outra ou renomear não mexe nas conversas", arguments: Stage.allCases)
    func accountSettings(stage: Stage) async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let id = await conversation(f, b, child.runtime, stage)
        f.accounts.setDefault(f.mainRef)
        let (c, _) = try await f.add("Projeto X", identity: "x@exemplo.test")
        f.accounts.setDefault(c)
        try f.accounts.rename(b, to: "Outro nome")
        f.sessions.replaceMissingModels()
        #expect(f.sessions.session(id)?.selection.account == b)
        #expect(f.sessions.preferredAccount(for: f.agent, in: id) == b.accountID)
    }

    @Test("as mensagens da fila esperam a conta da conversa, mesmo com outra conectada", arguments: [true, false])
    func queueWaitsForTheAccount(loginChanged: Bool) async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let id = f.session(b)
        f.sessions.send(id)
        await child.runtime.waitForRequests(1)
        child.runtime.emit(.accepted(runID: RunID("r"), providerSessionRef: "ref"))
        await f.settle { f.sessions.session(id)?.activeRunID != nil }
        f.sessions.updateDraft(id, "Depois")
        #expect(f.sessions.submit(id))
        #expect(f.sessions.session(id)?.queuedMessages.map(\.text) == ["Depois"])
        if loginChanged { child.signIn("intruso@exemplo.test") } else { child.setState(.sessionExpired) }
        await f.accounts.recheck()
        child.runtime.emit(.completed)
        await f.sessions.waitUntilIdle(id)
        #expect(f.sessions.session(id)?.queuedMessages.map(\.text) == ["Depois"])
        #expect(f.sessions.session(id)?.selection.account == b)
        #expect(child.runtime.requests.count == 1)
        #expect(f.main.runtime.requests.isEmpty && f.second.runtime.requests.isEmpty)
    }

    // MARK: Ações que usam outros agentes

    @Test("em paralelo, a conversa fica com o agente dela em qualquer ordem da lista", arguments: [true, false])
    func parallelKeepsTheAgent(ownFirst: Bool) async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let id = f.session(b)
        let own = AgentSelection(providerID: f.agent, accountID: b.accountID, modelID: "m"), another = AgentSelection(providerID: f.other, modelID: "o")
        let ids = f.sessions.startParallel(id, selections: ownFirst ? [own, another] : [another, own])
        await child.runtime.waitForRequests(1)
        await f.second.runtime.waitForRequests(1)
        #expect(ids.count == 2)
        #expect(f.sessions.session(id)?.selection.account == b)
        #expect(child.runtime.requests.map(\.sessionID) == [id])
        #expect(f.second.runtime.requests.first?.sessionID != id)
        #expect(f.main.runtime.requests.isEmpty)
        child.runtime.emit(.completed)
        f.second.runtime.emit(.completed)
    }

    @Test("em paralelo só com outro agente, a conversa e o rascunho ficam como estão")
    func parallelWithoutTheAgent() async throws {
        let f = await AccountsFixture()
        let id = f.session(f.mainRef)
        let ids = f.sessions.startParallel(id, selections: [AgentSelection(providerID: f.other, modelID: "o")])
        await f.second.runtime.waitForRequests(1)
        #expect(ids.count == 1 && !ids.contains(id))
        #expect(f.sessions.session(id)?.selection.account == f.mainRef)
        #expect(f.sessions.session(id)?.draft == "Oi")
        #expect(f.sessions.session(id)?.messages.isEmpty == true)
        #expect(f.sessions.parallelSiblings(of: id).map(\.id) == ids)
        f.second.runtime.emit(.completed)
    }

    @Test("delegar, rodar em segundo plano, copiar e abrir em outra conta não mudam a conversa de origem")
    func helpersLeaveTheOriginAlone() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let id = await conversation(f, b, child.runtime, .worked)
        func kept(_ line: SourceLocation = #_sourceLocation) {
            #expect(f.sessions.session(id)?.selection.account == b, sourceLocation: line)
        }
        let delegated = f.sessions.delegate(from: id, to: AgentSelection(providerID: f.other, modelID: "o"), task: "Revisar")
        #expect(delegated != nil)
        kept()
        await f.second.runtime.waitForRequests(1)
        f.second.runtime.emit(.completed)
        if let delegated { await f.sessions.waitUntilIdle(delegated) }
        kept()
        let answer = try #require(f.sessions.session(id)?.messages.last { $0.role == .agent })
        #expect(f.sessions.fork(id, from: answer.id))
        #expect(f.sessions.selectedSession?.selection.account == b)
        #expect(f.sessions.newConversation(from: id, with: f.mainRef) != nil)
        kept()
        f.sessions.updateDraft(id, "Em segundo plano")
        let background = try #require(f.sessions.startInBackground(id))
        #expect(f.sessions.session(background)?.selection.account == b)
        kept()
        #expect(f.main.runtime.requests.isEmpty)
    }

    // MARK: Com autorização

    @Test("a troca pedida pelo usuário vale para o próximo turno e fica registrada, também entre contas do mesmo agente")
    func authorizedSwitch() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let id = await conversation(f, b, child.runtime, .worked)
        f.sessions.setSelection(id, AgentSelection(providerID: f.agent, modelID: "m"))
        #expect(f.sessions.session(id)?.selection.account == f.mainRef)
        #expect(f.sessions.session(id)?.messages.last?.text.hasPrefix("Conta trocada:") == true)
        f.sessions.setSelection(id, AgentSelection(providerID: f.other, modelID: "o"))
        #expect(f.sessions.session(id)?.messages.last?.text.hasPrefix("Agente trocado:") == true)
        #expect(f.sessions.send(id))
        await f.second.runtime.waitForRequests(1)
        #expect(f.second.runtime.requests.first?.providerSessionRef == nil)
        #expect(child.runtime.requests.count == 1 && f.main.runtime.requests.isEmpty)
        f.second.runtime.emit(.completed)
    }

    @Test("a resposta atrasada do agente anterior não entrega a sessão dele ao novo")
    func lateAcceptanceStaysWithItsAgent() async throws {
        let f = await AccountsFixture()
        let id = f.session(f.mainRef)
        f.sessions.send(id)
        await f.main.runtime.waitForRequests(1)
        f.sessions.setSelection(id, AgentSelection(providerID: f.other, modelID: "o"))
        await f.finish(id, f.main.runtime, run: "antigo")
        #expect(f.sessions.session(id)?.providerSessionRef == nil)
        #expect(f.sessions.session(id)?.pendingHandoff == true)
        f.sessions.updateDraft(id, "Segue")
        f.sessions.send(id)
        await f.second.runtime.waitForRequests(1)
        let request = try #require(f.second.runtime.requests.first)
        #expect(request.providerSessionRef == nil)
        #expect(request.text != "Segue" && request.text.hasSuffix("Segue"))
        f.second.runtime.emit(.completed)
    }
}
