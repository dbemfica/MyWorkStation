import Foundation
import Testing
import Domain
import Application
@testable import Adapters

@Suite("Leitura do login do Copilot antes de um turno")
struct CopilotLoginCheckTests {
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }
        func add() { lock.withLock { value += 1 } }
    }

    private func connector(_ launches: Counter, folder: String? = nil, status: JSONValue?) -> GitHubCopilotConnector {
        GitHubCopilotConnector(
            locator: ExecutableLocator(isExecutable: { $0 == "/mock/copilot" }, loginShellPath: { nil }, processPath: "/mock", home: "/mock"),
            folder: folder,
            launch: { _, _, _, _ in
                launches.add()
                throw NormalizedError(code: "launch", message: "não deveria abrir")
            },
            quotaReader: { _, _ in .null },
            accountReader: { _, _ in
                guard let status else { throw NormalizedError(code: "x", message: "falhou") }
                return status
            },
            openTerminal: { _ in })
    }

    @Test("lê só quem está conectado, sem abrir a CLI para listar modelos")
    func readsOnlyTheLogin() async {
        let launches = Counter()
        let state = await connector(launches, status: ["isAuthenticated": true, "authType": "user", "login": "pessoa-exemplo"]).loginState()
        #expect(state.details?.identity == "pessoa-exemplo")
        #expect(launches.count == 0)
    }

    @Test("uma conta adicional que entrou pelo `gh` não vale como conectada")
    func rejectsTheSharedLogin() async {
        let launches = Counter()
        let state = await connector(launches, folder: "/simulado/conta",
                                    status: ["isAuthenticated": true, "authType": "gh-cli", "login": "outra-pessoa"]).loginState()
        #expect(state == .loginRequired)
        #expect(launches.count == 0)
    }

    @Test("uma leitura que falha não confirma ninguém")
    func failedRead() async {
        let state = await connector(Counter(), status: nil).loginState()
        // Sem identidade, mas também não "sem login": com uma conta só, isso deixaria o turno seguir.
        #expect(state.isEstablished && state.details?.identity == nil)
    }
}
