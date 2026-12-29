import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// O login pode mudar no Terminal a qualquer momento: cada turno só sai depois de o app confirmar que a conta é a mesma.
/// Aqui ninguém chama `recheck()`: a mudança só pode ser notada pelo próprio envio.
@MainActor
@Suite("Login conferido antes de cada turno")
struct TurnLoginCheckTests {
    /// A conta usada na conversa: a principal sozinha, a principal com outra ao lado ou a adicional.
    enum Which: CaseIterable, Sendable { case only, main, extra }

    private func make(_ which: Which) async throws -> (AccountsFixture, AgentAccountRef, FakeAccountAgent) {
        let f = await AccountsFixture()
        if which == .only { return (f, f.mainRef, f.main) }
        let (b, child) = try await f.add()
        return which == .main ? (f, f.mainRef, f.main) : (f, b, child)
    }

    /// Espera limitada: um turno enviado por engano nunca termina, e o teste precisa falhar em vez de travar.
    private func stopped(_ f: AccountsFixture, _ id: SessionID, _ line: SourceLocation = #_sourceLocation) async {
        await f.settle({ !f.sessions.isRunning(id) }, line)
    }

    private func checks(_ agent: FakeAccountAgent) -> Int { agent.calls.filter { $0 == "login" }.count }

    @Test("login trocado no Terminal: nada é enviado até o usuário confirmar", arguments: Which.allCases)
    func changedLogin(which: Which) async throws {
        let (f, ref, agent) = try await make(which)
        let id = f.session(ref)
        agent.signIn("intruso@exemplo.test")
        f.sessions.send(id)
        await stopped(f, id)
        #expect(agent.runtime.requests.isEmpty)
        #expect(f.sessions.session(id)?.draft == "Oi")
        #expect(f.sessions.session(id)?.lastError?.code == "account-identity-changed")
        #expect(f.sessions.session(id)?.selection.account == ref)
        #expect(f.sessions.accountBlock(id) == .identityChanged(from: which == .extra ? "empresa@exemplo.test" : "principal@exemplo.test",
                                                                to: "intruso@exemplo.test"))
        #expect(!f.sessions.canSend(id))
        f.accounts.confirmIdentity(ref)
        #expect(f.sessions.send(id))
        await agent.runtime.waitForRequests(1)
        #expect(agent.runtime.requests.map(\.text) == ["Oi"])
        await f.finish(id, agent.runtime, run: "r")
    }

    @Test("login trocado no meio do trabalho: a mensagem da fila não sai e continua na fila", arguments: Which.allCases)
    func changedLoginHoldsTheQueue(which: Which) async throws {
        let (f, ref, agent) = try await make(which)
        let id = f.session(ref)
        f.sessions.send(id)
        await agent.runtime.waitForRequests(1)
        agent.runtime.emit(.accepted(runID: RunID("r"), providerSessionRef: "ref"))
        await f.settle { f.sessions.session(id)?.activeRunID != nil }
        for text in ["Segunda", "Terceira"] {
            f.sessions.updateDraft(id, text)
            #expect(f.sessions.submit(id))
        }
        agent.signIn("intruso@exemplo.test")
        agent.runtime.emit(.completed)
        await f.settle { f.sessions.session(id)?.lastError != nil }
        await stopped(f, id)
        #expect(agent.runtime.requests.count == 1)
        #expect(f.sessions.session(id)?.queuedMessages.map(\.text) == ["Segunda", "Terceira"])
        #expect(f.sessions.session(id)?.messages.filter { $0.role == .user }.map(\.text) == ["Oi"])
        #expect(f.sessions.session(id)?.lastError?.code == "account-identity-changed")
    }

    @Test("todo turno confere o login uma vez")
    func everyTurnChecks() async throws {
        let (f, ref, agent) = try await make(.extra)
        let id = f.session(ref)
        for turn in 1...3 {
            f.sessions.updateDraft(id, "Turno \(turn)")
            #expect(f.sessions.send(id))
            await agent.runtime.waitForRequests(turn)
            #expect(checks(agent) == turn)
            await f.finish(id, agent.runtime, run: "r\(turn)")
        }
        #expect(checks(f.main) == 0)
    }

    @Test("sem conseguir ler o login, nada é enviado, e a conta continua conectada")
    func unreadableLogin() async throws {
        let (f, ref, agent) = try await make(.extra)
        let id = f.session(ref)
        agent.setState(.error(NormalizedError(code: "x", message: "Falha ao ler")))
        f.sessions.send(id)
        await stopped(f, id)
        #expect(agent.runtime.requests.isEmpty)
        #expect(f.sessions.session(id)?.draft == "Oi")
        #expect(f.sessions.session(id)?.lastError?.code == "account-login-unverified")
        #expect(f.sessions.accountBlock(id) == nil)
        // A leitura seguinte funciona: basta enviar de novo.
        agent.signIn("empresa@exemplo.test")
        #expect(f.sessions.send(id))
        await agent.runtime.waitForRequests(1)
        await f.finish(id, agent.runtime, run: "r")
    }

    @Test("um login que deixou de informar de quem é não conta como o mesmo")
    func identityDisappeared() async throws {
        let (f, ref, agent) = try await make(.only)
        let id = f.session(ref)
        agent.signIn(nil)
        f.sessions.send(id)
        await stopped(f, id)
        #expect(agent.runtime.requests.isEmpty)
        #expect(f.sessions.session(id)?.lastError?.code == "account-login-unverified")
    }

    @Test("login encerrado: com várias contas o app bloqueia; com uma só, o próprio agente avisa", arguments: Which.allCases)
    func signedOut(which: Which) async throws {
        let (f, ref, agent) = try await make(which)
        let id = f.session(ref)
        agent.setState(.loginRequired)
        f.sessions.send(id)
        if which == .only {
            await agent.runtime.waitForRequests(1)
            await f.finish(id, agent.runtime, run: "r")
            return
        }
        await stopped(f, id)
        #expect(agent.runtime.requests.isEmpty)
        #expect(f.sessions.session(id)?.lastError?.code == "account-disconnected")
        #expect(f.sessions.accountBlock(id) == .needsConnection)
    }

    @Test("agente que não informa a identidade envia direto, sem leitura")
    func agentWithoutIdentity() async throws {
        let f = await AccountsFixture()
        let (ref, child) = try await f.add("Perfil", identity: "", to: f.other)
        let id = f.session(ref, model: "o")
        f.sessions.send(id)
        #expect(child.runtime.requests.count == 1)
        #expect(checks(child) == 0)
        await f.finish(id, child.runtime, run: "r")
    }

    @Test("interromper durante a conferência não envia nada")
    func cancelledWhileChecking() async throws {
        let (f, ref, agent) = try await make(.only)
        let id = f.session(ref)
        let (gate, open) = AsyncStream<Void>.makeStream()
        agent.holdLogin { for await _ in gate {} }
        f.sessions.send(id)
        await f.settle { checks(agent) == 1 }
        await f.sessions.cancel(id)
        open.finish()
        await stopped(f, id)
        #expect(agent.runtime.requests.isEmpty)
        #expect(f.sessions.session(id)?.draft == "Oi")
        #expect(f.sessions.session(id)?.status == .paused)
    }

    @Test("excluir a conversa durante a conferência não envia nada")
    func deletedWhileChecking() async throws {
        let (f, ref, agent) = try await make(.only)
        let id = f.session(ref), other = f.session(ref, text: "Outra")
        let (gate, open) = AsyncStream<Void>.makeStream()
        agent.holdLogin { for await _ in gate {} }
        f.sessions.send(id)
        await f.settle { checks(agent) == 1 }
        f.sessions.deleteSession(id)
        open.finish()
        agent.holdLogin(nil)
        f.sessions.send(other)
        await agent.runtime.waitForRequests(1)
        #expect(agent.runtime.requests.map(\.sessionID) == [other])
        await f.finish(other, agent.runtime, run: "r")
    }

    @Test("em paralelo, cada conta é conferida: a que mudou não envia")
    func parallel() async throws {
        let (f, ref, agent) = try await make(.extra)
        let id = f.session(ref)
        agent.signIn("intruso@exemplo.test")
        f.sessions.startParallel(id, selections: [AgentSelection(providerID: f.agent, modelID: "m"), AgentSelection(providerID: f.other, modelID: "o")])
        await f.second.runtime.waitForRequests(1)
        await stopped(f, id)
        #expect(agent.runtime.requests.isEmpty && f.main.runtime.requests.isEmpty)
        #expect(checks(f.second) == 1)
        f.second.runtime.emit(.completed)
    }

    @Test("título e commit também não saem por um login trocado")
    func auxiliaryText() async throws {
        let (f, ref, agent) = try await make(.extra)
        agent.runtime.generatedText = "Título"
        let workspace = SessionWorkspaceController(sessions: f.sessions, git: FakeSessionGit(), checkpoints: nil, operations: OperationsController(),
                                                   worktreeFolder: "/simulado/worktrees", pullRequests: { _ in nil }, account: { _ in nil })
        let id = f.session(ref)
        _ = try await workspace.generate(.sessionTitle, for: id)
        #expect(agent.runtime.generationRequests.count == 1)
        agent.signIn("intruso@exemplo.test")
        await #expect(throws: NormalizedError.self) { try await workspace.generate(.sessionTitle, for: id) }
        #expect(agent.runtime.generationRequests.count == 1)
    }
}
