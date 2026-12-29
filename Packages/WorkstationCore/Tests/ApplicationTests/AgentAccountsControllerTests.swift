import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Cadastro e conexão das contas")
struct AgentAccountsControllerTests {
    @Test("conta nova ganha pasta própria e só ela conecta")
    func addsAndConnects() async throws {
        let f = await AccountsFixture()
        let ref = try await f.accounts.add(to: f.agent, name: "Empresa")
        let folder = try #require(f.accounts.book.account(ref)?.folder)
        #expect(folder.hasPrefix("/simulado/contas/agente/"))
        #expect(f.main.preparedFolders == [folder])
        #expect(f.accounts.state(ref) == .loginRequired)
        #expect(f.accounts.runtime(for: ref) == nil)
        let child = try #require(f.main.child(folder))
        child.signIn("empresa@exemplo.test")
        await f.accounts.run(.connect, on: ref)
        #expect(f.accounts.state(ref).isEstablished)
        #expect(f.accounts.runtime(for: ref) != nil)
        #expect(f.accounts.book.account(ref)?.identity == "empresa@exemplo.test")
        #expect(!f.main.calls.contains("connect"))
    }

    @Test("pasta existente entra sem ser alterada; a do perfil padrão e a que não existe são recusadas")
    func existingFolder() async throws {
        let f = await AccountsFixture()
        try await f.accounts.add(to: f.agent, name: "Empresa", existingFolder: "/simulado/existente")
        #expect(f.main.preparedFolders.isEmpty)
        await #expect(throws: AgentAccountBook.Failure.folderInUse) {
            try await f.accounts.add(to: f.agent, name: "X", existingFolder: "/simulado/perfil-padrao/")
        }
        await #expect(throws: AgentAccountBook.Failure.invalidFolder) {
            try await f.accounts.add(to: f.agent, name: "X", existingFolder: "/nao/existe")
        }
        #expect(f.accounts.book.accounts(of: f.agent).count == 2)
    }

    @Test("desconectar uma conta não afeta a outra, nos dois sentidos")
    func independentConnections() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        await f.accounts.run(.disconnect, on: b)
        #expect(f.accounts.state(f.mainRef).isEstablished)
        #expect(!f.main.calls.contains("disconnect"))
        #expect(f.accounts.runtime(for: b) == nil)
        await f.accounts.run(.connect, on: b)
        await f.accounts.run(.disconnect, on: f.mainRef)
        #expect(f.accounts.runtime(for: f.mainRef) == nil)
        #expect(f.accounts.runtime(for: b) != nil)
        #expect(child.calls.filter { $0 == "disconnect" }.count == 1)
    }

    @Test("reabrir o app lê o estado das contas ligadas e deixa desligada a que foi desconectada")
    func restoresOnLaunch() async throws {
        var book = AgentAccountBook()
        let b = try book.add(to: ConnectorID("agente"), name: "B", folder: "/simulado/b")
        let c = try book.add(to: ConnectorID("agente"), name: "C", folder: "/simulado/c")
        book.setEnabled(true, for: b)
        let f = await AccountsFixture(book: book)
        #expect(f.accounts.state(b) == .loginRequired)
        #expect(f.accounts.state(c) == .disconnected)
        let child = try #require(f.main.child("/simulado/c"))
        #expect(!child.calls.contains("state"))
    }

    @Test("remover encerra os processos da conta, mantém o nome e não apaga a pasta")
    func removes() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        f.accounts.setDefault(b)
        await f.accounts.remove(b)
        #expect(child.calls.last == "disconnect")
        #expect(f.accounts.runtime(for: b) == nil)
        #expect(f.accounts.defaultAccount(of: f.agent) == .main)
        #expect(f.accounts.name(of: b) == "Empresa")
        #expect(f.accounts.block(b) == .removed)
        await f.accounts.relink(b)
        #expect(f.accounts.block(b) == nil)
        #expect(f.accounts.runtime(for: b) != nil)
    }

    @Test("identidade diferente bloqueia o próximo turno até a confirmação")
    func identityChange() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        var changed: [AgentAccountRef] = []
        f.accounts.onIdentityChange = { changed.append($0) }
        // Mudar só o plano não é mudar de conta.
        child.signIn("empresa@exemplo.test", account: "empresa@exemplo.test · Outro plano")
        await f.accounts.recheck()
        #expect(f.accounts.block(b) == nil && changed.isEmpty)
        child.signIn("intruso@exemplo.test")
        await f.accounts.recheck()
        #expect(f.accounts.block(b) == .identityChanged(from: "empresa@exemplo.test", to: "intruso@exemplo.test"))
        #expect(changed == [b])
        #expect(f.accounts.block(f.mainRef) == nil)
        f.accounts.confirmIdentity(b)
        #expect(f.accounts.block(b) == nil)
        #expect(f.accounts.book.account(b)?.identity == "intruso@exemplo.test")
        // O login antigo de volta sem confirmação também resolve.
        child.signIn("outra@exemplo.test")
        await f.accounts.recheck()
        child.signIn("intruso@exemplo.test")
        await f.accounts.recheck()
        #expect(f.accounts.block(b) == nil)
    }

    @Test("a principal também percebe o login trocado no Terminal")
    func mainIdentityChange() async {
        let f = await AccountsFixture()
        f.main.signIn("nova@exemplo.test")
        await f.accounts.recheck()
        #expect(f.accounts.block(f.mainRef) == .identityChanged(from: "principal@exemplo.test", to: "nova@exemplo.test"))
    }

    @Test("com uma conta só, reconferir nunca desconecta: a pessoa não precisa conectar de novo")
    func recheckKeepsTheOnlyAccount() async {
        let failures: [ConnectionState] = [.error(NormalizedError(code: "x", message: "Falha de leitura.")), .loginRequired, .sessionExpired,
                                           .unavailable(reason: "Indisponível"), .toolMissing(tool: "agente")]
        for state in failures {
            let f = await AccountsFixture()
            f.main.setState(state)
            await f.accounts.recheck()
            #expect(f.accounts.state(f.mainRef).isEstablished, "\(state)")
            #expect(f.accounts.runtime(for: f.mainRef) != nil && f.accounts.block(f.mainRef) == nil)
        }
    }

    @Test("com várias contas, uma falha passageira não desconecta; o login encerrado, sim")
    func recheckIgnoresPassingFailures() async throws {
        let f = await AccountsFixture()
        let (b, child) = try await f.add()
        let failure = ConnectionState.error(NormalizedError(code: "x", message: "Falha de leitura."))
        f.main.setState(failure)
        child.setState(failure)
        await f.accounts.recheck()
        #expect(f.accounts.block(f.mainRef) == nil && f.accounts.block(b) == nil)
        child.setState(.loginRequired)
        await f.accounts.recheck()
        #expect(f.accounts.block(b) == .needsConnection)
        #expect(f.accounts.block(f.mainRef) == nil)
        f.main.setState(.sessionExpired)
        await f.accounts.recheck()
        #expect(f.accounts.block(f.mainRef) == .needsConnection)
    }

    @Test("reconferir sem mudança não avisa o app de novo")
    func recheckIsQuiet() async throws {
        let f = await AccountsFixture()
        try await f.add()
        var notices = 0
        f.accounts.onStateChange = { _, _ in notices += 1 }
        await f.accounts.recheck()
        #expect(notices == 0)
    }

    @Test("a configuração do agente vale para todas as contas dele")
    func sharesConfiguration() async throws {
        let f = await AccountsFixture()
        f.accounts.configuration = { $0 == ConnectorID("agente") ? ["path": "/simulado/cli"] : [:] }
        let (_, child) = try await f.add()
        #expect(child.configuration["path"] == "/simulado/cli")
        f.accounts.configuration = { _ in ["path": "/simulado/nova"] }
        await f.accounts.applyConfiguration(to: f.agent)
        #expect(child.configuration["path"] == "/simulado/nova")
    }
}
