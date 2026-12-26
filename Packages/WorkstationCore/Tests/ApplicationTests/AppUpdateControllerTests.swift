import Testing
import Domain
import Application
import TestSupport

@MainActor
@Suite("Atualização do app: controlador")
struct AppUpdateControllerTests {
    @Test("nada é buscado antes do clique, e cliques repetidos fazem uma só busca")
    func checksOnlyOnRequest() {
        let port = FakeAppUpdater()
        let updates = AppUpdateController(port: port)
        #expect(port.checks == 0)
        updates.check()
        updates.check()
        #expect(port.checks == 1)
        #expect(updates.state == .checking)
    }

    @Test("a instalação só começa no clique final, uma única vez")
    func installsOnlyOnRequest() {
        let port = FakeAppUpdater()
        let updates = AppUpdateController(port: port)
        updates.install()
        updates.check()
        port.send(.downloading(version: "9.0", percent: 10))
        port.send(.preparing(version: "9.0"))
        updates.install()
        #expect(port.installs == 0)
        port.send(.ready(version: "9.0"))
        #expect(port.installs == 0)
        updates.install()
        updates.install()
        #expect(port.installs == 1)
        #expect(updates.state == .installing(version: "9.0"))
    }

    @Test("cancelar a saída devolve o botão, que pode ser usado de novo")
    func cancelledQuit() {
        let port = FakeAppUpdater()
        let updates = AppUpdateController(port: port)
        updates.quitCancelled()
        #expect(updates.state == .idle)
        updates.check()
        port.send(.ready(version: "9.0"))
        updates.install()
        updates.quitCancelled()
        #expect(updates.state == .ready(version: "9.0"))
        updates.install()
        #expect(port.installs == 2)
    }

    @Test("depois de uma falha dá para tentar de novo")
    func retries() {
        let port = FakeAppUpdater()
        let updates = AppUpdateController(port: port)
        updates.check()
        port.send(.failed(NormalizedError(code: "teste", message: "Falhou")))
        updates.check()
        #expect(port.checks == 2)
        #expect(updates.state == .checking)
    }

    @Test("o mesmo progresso não é publicado de novo")
    func publishesOnlyChanges() {
        let port = FakeAppUpdater()
        let updates = AppUpdateController(port: port)
        updates.check()
        for _ in 0..<500 { port.send(.downloading(version: "9.0", percent: 42)) }
        port.send(.downloading(version: "9.0", percent: 43))
        #expect(updates.publications == 3)
    }
}
