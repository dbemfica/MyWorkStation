import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Conta de cada conversa")
struct AccountSessionsTests {
    @Test("duas contas trabalham ao mesmo tempo no mesmo modelo, e cancelar uma não afeta a outra")
    func simultaneousTurns() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let one = f.session(f.mainRef), two = f.session(b)
        #expect(f.sessions.send(one) && f.sessions.send(two))
        await f.main.runtime.waitForRequests(1)
        await child.runtime.waitForRequests(1)
        #expect(f.main.runtime.requests.map(\.sessionID) == [one])
        #expect(child.runtime.requests.map(\.sessionID) == [two])
        f.main.runtime.emit(.accepted(runID: RunID("a"), providerSessionRef: nil))
        child.runtime.emit(.accepted(runID: RunID("b"), providerSessionRef: nil))
        await f.settle { f.sessions.session(one)?.activeRunID != nil && f.sessions.session(two)?.activeRunID != nil }
        await f.sessions.cancel(one)
        #expect(f.main.runtime.cancelled == [RunID("a")])
        #expect(child.runtime.cancelled.isEmpty)
        f.main.runtime.emit(.cancelled)
        await f.sessions.waitUntilIdle(one)
        #expect(f.sessions.isRunning(two))
        child.runtime.emit(.completed)
        await f.sessions.waitUntilIdle(two)
    }

    @Test("a conta expirada bloqueia o envio, guarda o rascunho e nada vai para a outra conta")
    func expiredAccountNeverFallsBack() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let id = f.session(b)
        child.setState(.sessionExpired)
        await f.accounts.recheck()
        #expect(f.sessions.accountBlock(id) == .needsConnection)
        #expect(!f.sessions.canSend(id))
        #expect(!f.sessions.send(id))
        #expect(f.sessions.session(id)?.draft == "Oi")
        #expect(f.main.runtime.requests.isEmpty && child.runtime.requests.isEmpty)
        child.signIn("empresa@exemplo.test")
        await f.accounts.run(.reconnect, on: b)
        #expect(f.sessions.send(id))
        await child.runtime.waitForRequests(1)
        #expect(f.main.runtime.requests.isEmpty)
        await f.finish(id, child.runtime, run: "r")
    }

    @Test("a conversa com turnos fica na conta até o usuário escolher outra; a cópia começa na conta de origem")
    func accountStaysUntilTheUserChanges() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let id = f.session(f.mainRef)
        f.sessions.setSelection(id, AgentSelection(providerID: f.agent, accountID: b.accountID, modelID: "m"))
        f.sessions.send(id)
        await child.runtime.waitForRequests(1)
        await f.finish(id, child.runtime, run: "r")
        #expect(f.sessions.session(id)?.selection.account == b)
        // Retomada na mesma conta, com a sessão do provedor.
        f.sessions.updateDraft(id, "De novo")
        f.sessions.send(id)
        await child.runtime.waitForRequests(2)
        #expect(child.runtime.requests.last?.providerSessionRef == "ref-r")
        await f.finish(id, child.runtime, run: "r2")
        // Bifurcação fica na conta de origem.
        let answer = try #require(f.sessions.session(id)?.messages.last { $0.role == .agent })
        #expect(f.sessions.fork(id, from: answer.id))
        #expect(f.sessions.selectedSession?.selection.account == b)
        let copy = try #require(f.sessions.selectedSessionID)
        f.sessions.setSelection(copy, AgentSelection(providerID: f.agent, modelID: "m"))
        #expect(f.sessions.session(copy)?.selection.account == f.mainRef)
        #expect(f.sessions.session(id)?.selection.account == b)
    }

    @Test("nova conversa com a outra conta mantém pasta e permissão, sem o histórico")
    func newConversationWithAnotherAccount() async throws {
        let f = await AccountsFixture()
        let (b, _) = try await f.add()
        let id = f.sessions.createSession(project: "Portal", workingDirectory: "/simulado/portal")
        f.sessions.setPermissionMode(id, .fullAccess)
        f.sessions.updateDraft(id, "Oi")
        f.sessions.send(id)
        await f.main.runtime.waitForRequests(1)
        await f.finish(id, f.main.runtime, run: "r")
        f.sessions.updateDraft(id, "continua")
        let new = try #require(f.sessions.newConversation(from: id, with: b))
        let s = try #require(f.sessions.session(new))
        #expect(s.selection.account == b && s.selection.modelID == "m")
        #expect(s.messages.isEmpty && s.workingDirectory == "/simulado/portal" && s.permissionMode == .fullAccess)
        #expect(s.draft == "continua")
        #expect(f.sessions.selectedSessionID == new)
        #expect(f.sessions.session(id)?.selection.account == f.mainRef)
        #expect(f.sessions.session(id)?.draft == "")
    }

    @Test("conversa nova copia a aberta; sem conversa aberta, usa a padrão, que não muda as existentes")
    func newSessionAccount() async throws {
        let f = await AccountsFixture()
        let (b, _) = try await f.add()
        let id = f.session(f.mainRef)
        f.accounts.setDefault(b)
        #expect(f.sessions.session(id)?.selection.account == f.mainRef)
        #expect(f.sessions.session(f.sessions.createSession())?.selection.account == f.mainRef)
        f.sessions.selectedSessionID = nil
        #expect(f.sessions.session(f.sessions.createSession())?.selection.account == b)
        // Agente recém-escolhido: a padrão dele.
        #expect(f.sessions.preferredAccount(for: f.other, in: id) == .main)
    }

    @Test("trocar de agente diz a conta que recebe o resumo, e voltar usa a conta de antes")
    func handoffNamesTheAccount() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        try await f.add("Projeto X", identity: "x@exemplo.test", to: f.other)
        let id = f.session(b)
        f.sessions.send(id)
        await child.runtime.waitForRequests(1)
        await f.finish(id, child.runtime, run: "r")
        f.sessions.setSelection(id, AgentSelection(providerID: f.other, modelID: "o"))
        #expect(f.sessions.session(id)?.messages.last?.text.contains("“Principal”") == true)
        // Antes do primeiro turno com o outro agente ainda dá para escolher a conta: o aviso é trocado, não repetido.
        let count = f.sessions.session(id)?.messages.count
        let x = try #require(f.accounts.book.accounts(of: f.other).last?.ref)
        f.sessions.setSelection(id, AgentSelection(providerID: f.other, accountID: x.accountID, modelID: "o"))
        #expect(f.sessions.session(id)?.messages.last?.text.contains("“Projeto X”") == true)
        #expect(f.sessions.session(id)?.messages.count == count)
        #expect(f.sessions.preferredAccount(for: f.agent, in: id) == b.accountID)
    }

    @Test("com uma conta só, o aviso de troca é o de sempre")
    func singleAccountHandoffIsUnchanged() async {
        let f = await AccountsFixture()
        let id = f.session(f.mainRef)
        f.sessions.send(id)
        await f.main.runtime.waitForRequests(1)
        await f.finish(id, f.main.runtime, run: "r")
        f.sessions.setSelection(id, AgentSelection(providerID: f.other, modelID: "o"))
        #expect(f.sessions.session(id)?.messages.last?.text
            == "Agente trocado: o próximo turno leva um resumo do histórico para o novo agente.")
    }

    @Test("a conta fica presa ao turno: fila, orientação e eventos atrasados não mudam de conta")
    func turnKeepsItsAccount() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let id = f.session(b)
        f.sessions.send(id)
        await child.runtime.waitForRequests(1)
        child.runtime.emit(.accepted(runID: RunID("r"), providerSessionRef: "ref"))
        await f.settle { f.sessions.session(id)?.activeRunID != nil }
        // Troca de agente com o turno em andamento.
        f.sessions.setSelection(id, AgentSelection(providerID: f.other, modelID: "o"))
        child.runtime.emit(.usageUpdated(TokenUsage(inputTokens: 7)))
        child.runtime.emit(.completed)
        await f.sessions.waitUntilIdle(id)
        let record = try #require(f.sessions.session(id)?.usageRecords.first)
        #expect(record.providerID == f.agent && record.accountID == b.accountID)
    }

    @Test("turno que o agente inicia sozinho só vale na conta da conversa")
    func ownTurnsBelongToTheAccount() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let id = f.session(b)
        f.main.runtime.startOwnTurn(id, runID: RunID("intruso"))
        child.runtime.startOwnTurn(id, runID: RunID("certo"))
        await f.settle { f.sessions.session(id)?.activeRunID != nil }
        #expect(f.sessions.session(id)?.activeRunID == RunID("certo"))
        child.runtime.emit(.completed)
        await f.sessions.waitUntilIdle(id)
    }

    @Test("reiniciar e excluir falam só com a conta da conversa")
    func restartAndCloseGoToTheAccount() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let id = f.session(b)
        #expect(f.sessions.restartAgentSession(id))
        await child.runtime.waitForRestarts(1)
        #expect(f.main.runtime.restarts.isEmpty)
        f.sessions.deleteSession(id)
        await f.settle { child.runtime.closed == [id] }
        #expect(f.main.runtime.closed.isEmpty)
    }

    @Test("paralelo e delegação: mesma conta no mesmo agente, a padrão no outro")
    func helpersFollowTheRules() async throws {
        let f = await AccountsFixture()
        let (b, _) = try await f.add()
        let (x, _) = try await f.add("Projeto X", identity: "x@exemplo.test", to: f.other)
        f.accounts.setDefault(x)
        let id = f.session(b)
        let same = f.sessions.helperSelection(AgentSelection(providerID: f.agent, modelID: "m"), from: id)
        let another = f.sessions.helperSelection(AgentSelection(providerID: f.other, modelID: "o"), from: id)
        #expect(same.account == b)
        #expect(another.account == x)
        let child = try #require(f.sessions.delegate(from: id, to: AgentSelection(providerID: f.other, modelID: "o"), task: "Revisar"))
        #expect(f.sessions.session(child)?.selection.account == x)
        #expect(f.sessions.session(id)?.messages.last?.text.contains("“Projeto X”") == true)
        let siblings = f.sessions.startParallel(id, selections: [same, another])
        #expect(siblings.compactMap { f.sessions.session($0)?.selection.account } == [b, x])
    }

    @Test("conta removida abre a conversa sem enviar")
    func removedAccount() async throws {
        let f = await AccountsFixture()
        let (b, _) = try await f.add()
        let id = f.session(b)
        await f.accounts.remove(b)
        #expect(f.sessions.accountBlock(id) == .removed)
        #expect(!f.sessions.send(id))
        #expect(f.sessions.session(f.sessions.createSession())?.selection.account == f.mainRef)
        #expect(f.main.runtime.requests.isEmpty)
    }

    @Test("login trocado bloqueia até confirmar")
    func identityChangeBlocksTheTurn() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let id = f.session(b)
        child.signIn("intruso@exemplo.test")
        await f.accounts.recheck()
        #expect(!f.sessions.send(id))
        #expect(child.runtime.requests.isEmpty)
        f.accounts.confirmIdentity(b)
        #expect(f.sessions.send(id))
        await child.runtime.waitForRequests(1)
        await f.finish(id, child.runtime, run: "r")
    }

    @Test("o modelo que saiu do catálogo é trocado dentro da mesma conta")
    func catalogNeverMovesTheAccount() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let id = f.session(b)
        f.sessions.send(id)
        await child.runtime.waitForRequests(1)
        await f.finish(id, child.runtime, run: "r")
        child.runtime.models = [ModelDescriptor(id: "novo", providerID: f.agent, displayName: "Novo", vendor: "V", efforts: [], defaultEffort: nil, speeds: [])]
        await f.loadCatalog()
        f.sessions.replaceMissingModels()
        #expect(f.sessions.session(id)?.selection == AgentSelection(providerID: f.agent, accountID: b.accountID, modelID: "novo"))
        // Sem nenhum modelo na conta, a seleção fica como está.
        child.runtime.models = []
        await f.loadCatalog()
        f.sessions.replaceMissingModels()
        #expect(f.sessions.session(id)?.selection.account == b)
        #expect(f.sessions.session(id)?.selection.modelID == "novo")
    }

    @Test("estado antigo retoma no perfil padrão")
    func oldStateUsesTheMainProfile() async throws {
        let f = await AccountsFixture()
        try await f.add()
        var old = AgentSession(title: "Antiga", project: "P", selection: AgentSelection(providerID: f.agent, modelID: "m"))
        old.messages = [Message(role: .user, text: "oi"), Message(role: .agent, text: "olá")]
        old.providerSessionRef = "ref-antiga"
        f.sessions.restore(sessions: [old], selected: old.id, favorites: [])
        f.sessions.updateDraft(old.id, "Segue")
        #expect(f.sessions.send(old.id))
        await f.main.runtime.waitForRequests(1)
        #expect(f.main.runtime.requests.first?.providerSessionRef == "ref-antiga")
        await f.finish(old.id, f.main.runtime, run: "r")
    }

    @Test("textos auxiliares usam a conta da conversa, ou a padrão do agente fixo de outro provedor")
    func auxiliaryTexts() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let (x, otherChild) = try await f.add("Projeto X", identity: "x@exemplo.test", to: f.other)
        f.accounts.setDefault(x)
        for runtime in [f.main.runtime, child.runtime, f.second.runtime, otherChild.runtime] { runtime.generatedText = "Título" }
        let git = FakeSessionGit()
        let workspace = SessionWorkspaceController(sessions: f.sessions, git: git, checkpoints: nil, operations: OperationsController(),
                                                   worktreeFolder: "/simulado/worktrees", pullRequests: { _ in nil }, account: { _ in nil })
        let id = f.session(b)
        workspace.auxiliarySelection = AgentSelection(providerID: f.agent, modelID: "m")
        _ = try await workspace.generate(.sessionTitle, for: id)
        #expect(child.runtime.generationRequests.first?.selection.account == b)
        #expect(f.main.runtime.generationRequests.isEmpty)
        workspace.auxiliarySelection = AgentSelection(providerID: f.other, modelID: "o")
        _ = try await workspace.generate(.commitMessage, for: id)
        #expect(otherChild.runtime.generationRequests.count == 1)
        #expect(f.second.runtime.generationRequests.isEmpty)
        // Conta bloqueada não gera, nem por outra.
        child.setState(.sessionExpired)
        await f.accounts.recheck()
        workspace.auxiliarySelection = nil
        #expect(!workspace.canGenerate(for: id))
    }

    @Test("o erro salvo na conversa sai sem a pasta e a identidade da conta")
    func storedErrorsHideTheAccount() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let folder = try #require(f.accounts.book.account(b)?.folder)
        let id = f.session(b)
        f.sessions.send(id)
        await child.runtime.waitForRequests(1)
        child.runtime.emit(.failed(NormalizedError(code: "x", message: "Falha em \(folder)/config para empresa@exemplo.test", recovery: "Abra \(folder)")))
        await f.sessions.waitUntilIdle(id)
        let error = try #require(f.sessions.session(id)?.lastError)
        #expect(error.message == "Falha em [pasta da conta]/config para [conta]")
        #expect(error.recovery == "Abra [pasta da conta]")
    }
}
