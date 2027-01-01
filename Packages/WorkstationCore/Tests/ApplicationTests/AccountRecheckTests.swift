import Foundation
import Synchronization
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Releitura do login ao voltar ao primeiro plano", .timeLimit(.minutes(1)))
struct AccountRecheckTests {
    /// Avisos que já chegaram todos. Conta os pedidos, para o teste saber quando a rajada inteira foi recebida.
    private final class Burst: AsyncSequence, AsyncIteratorProtocol, Sendable {
        private let total: Int
        private let asked = Mutex(0)
        var isDrained: Bool { asked.withLock { $0 } > total }

        init(_ total: Int) { self.total = total }

        func makeAsyncIterator() -> Burst { self }
        func next() async -> Void? {
            asked.withLock {
                $0 += 1
                return $0 <= total ? () : nil
            }
        }
    }

    @Test("uma rajada de avisos vira no máximo duas leituras: a primeira e a do fim do intervalo")
    func burstBecomesOneMoreRead() async {
        let f = await AccountsFixture()
        let before = f.main.calls.count
        let burst = Burst(12)
        await f.accounts.recheck(on: burst) {
            // O intervalo dura até a rajada inteira chegar.
            while !burst.isDrained, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(2)) }
        }
        #expect(burst.isDrained)
        #expect((1...2).contains(f.main.calls.count - before))
    }

    @Test("lê só o login, sem a leitura completa do estado")
    func readsOnlyTheLogin() async throws {
        let f = await AccountsFixture()
        let (_, child) = try await f.add()
        let before = (f.main.calls.count, child.calls.count)
        await f.accounts.recheck()
        #expect(Array(f.main.calls.dropFirst(before.0)) == ["login"])
        #expect(Array(child.calls.dropFirst(before.1)) == ["login"])
    }
}
