import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("O que a conversa oferece com a conta bloqueada", .timeLimit(.minutes(1)))
struct BlockedAccountActionsTests {
    /// Conversa de uma conta só cujo login mudou no Terminal.
    private func changedLogin(_ text: String) async -> (AccountsFixture, SessionID) {
        let f = await AccountsFixture()
        f.main.runtime.capabilities.planMode = true
        let id = f.session(f.mainRef, text: text)
        f.main.signIn("nova@exemplo.test")
        await f.accounts.recheck()
        #expect(f.sessions.accountBlock(id) != nil)
        return (f, id)
    }

    @Test("comandos que não falam com o agente continuam", arguments: ["/fork", "/plan", "/plan off", "/restart"])
    func localCommands(_ command: String) async {
        let (f, id) = await changedLogin(command)
        #expect(f.sessions.canSend(id))
        #expect(f.sessions.send(id))
        #expect(f.sessions.session(id)?.draft.isEmpty == true)
        #expect(f.main.runtime.requests.isEmpty)
    }

    @Test("comandos que abrem um turno esperam a conta", arguments: ["/plan corrigir a soma", "/compact", "/goal terminar"])
    func turnCommands(_ command: String) async {
        let (f, id) = await changedLogin(command)
        #expect(!f.sessions.canSend(id))
        #expect(!f.sessions.send(id))
        #expect(f.sessions.session(id)?.draft == command)
        #expect(f.main.runtime.requests.isEmpty)
    }

    @Test("sem o agente conectado não há sessão a reiniciar, e o texto fica no campo")
    func restartNeedsTheRuntime() async throws {
        let f = await AccountsFixture()
        let (b, _) = try await f.add()
        let id = f.session(b, text: "/restart")
        await f.accounts.run(.disconnect, on: b)
        #expect(!f.sessions.canSend(id))
        #expect(f.sessions.session(id)?.draft == "/restart")
    }

    @Test("implementar só é oferecido quando a conta recebe turnos")
    func implementing() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        #expect(f.sessions.acceptsTurns(f.mainRef) && f.sessions.acceptsTurns(b))
        f.main.signIn("nova@exemplo.test")
        await f.accounts.recheck()
        #expect(!f.sessions.acceptsTurns(f.mainRef))
        #expect(f.sessions.acceptsTurns(b))
        f.accounts.confirmIdentity(f.mainRef)
        #expect(f.sessions.acceptsTurns(f.mainRef))
        child.setState(.sessionExpired)
        await f.accounts.recheck()
        #expect(!f.sessions.acceptsTurns(b))
    }

    @Test("o refinamento não pode ser aprovado com o login trocado")
    func refinementApproval() async {
        let k = RefinementFlowTests.Kit()
        await k.reviewing()
        #expect(k.c.canApproveRefinement(k.id))
        let accounts = Blocked(k.runtime)
        k.c.accounts = accounts
        #expect(!k.c.canApproveRefinement(k.id))
        accounts.isBlocked = false
        #expect(k.c.canApproveRefinement(k.id))
    }

    /// Uma conta conectada cujo login mudou.
    private final class Blocked: AgentAccountsSource {
        let agent: any AgentRuntimePort
        var isBlocked = true
        init(_ agent: any AgentRuntimePort) { self.agent = agent }
        func runtime(for ref: AgentAccountRef) -> (any AgentRuntimePort)? { agent }
        func block(_ ref: AgentAccountRef) -> AgentAccountBlock? {
            isBlocked ? .identityChanged(from: "a@exemplo.test", to: "b@exemplo.test") : nil
        }
        func name(of ref: AgentAccountRef) -> String { "Principal" }
        func hasSeveral(_ provider: ConnectorID) -> Bool { false }
        func hasAccountHistory(_ provider: ConnectorID) -> Bool { false }
        func defaultAccount(of provider: ConnectorID) -> AccountID { .main }
        func isRemoved(_ ref: AgentAccountRef) -> Bool { false }
        func checksLogin(_ ref: AgentAccountRef) -> Bool { false }
        func verifyLogin(_ ref: AgentAccountRef) async -> NormalizedError? { nil }
        func redacting(_ error: NormalizedError, for ref: AgentAccountRef) -> NormalizedError { error }
    }
}
