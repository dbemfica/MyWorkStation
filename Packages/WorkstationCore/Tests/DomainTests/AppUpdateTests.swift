import Testing
import Domain

@Suite("Atualização do app: textos e ações")
struct AppUpdateTests {
    private static let error = NormalizedError(code: "teste", message: "Falhou", recovery: "Tente de novo.")

    @Test("cada estado oferece só a ação que cabe nele")
    func actions() {
        #expect(AppUpdateState.idle.action == .check)
        #expect(AppUpdateState.upToDate.action == .check)
        #expect(AppUpdateState.failed(Self.error).action == .check)
        #expect(AppUpdateState.ready(version: "9.0").action == .install)
        for state in [AppUpdateState.checking, .downloading(version: "9.0", percent: 4), .preparing(version: "9.0"), .installing(version: "9.0")] {
            #expect(state.action == nil)
            #expect(state.isBusy)
        }
    }

    @Test("os textos dizem a versão, o progresso e como resolver a falha")
    func texts() {
        #expect(AppUpdateState.downloading(version: "9.0", percent: 42).title == "Baixando a versão 9.0")
        #expect(AppUpdateState.downloading(version: "9.0", percent: 42).detail == "42%")
        #expect(AppUpdateState.downloading(version: "9.0", percent: nil).detail == nil)
        #expect(AppUpdateState.ready(version: "9.0").title == "Versão 9.0 pronta")
        #expect(AppUpdateState.failed(Self.error).detail == "Falhou Tente de novo.")
        #expect(AppUpdateState.idle.actionTitle == "Buscar atualizações")
        #expect(AppUpdateState.upToDate.actionTitle == "Buscar novamente")
        #expect(AppUpdateState.failed(Self.error).actionTitle == "Tentar novamente")
        #expect(AppUpdateState.ready(version: "9.0").actionTitle == "Reiniciar e atualizar")
    }

    @Test("a porcentagem nunca sai de 0 a 100 e some sem tamanho conhecido")
    func percent() {
        #expect(AppUpdateState.percent(received: 0, expected: 0) == nil)
        #expect(AppUpdateState.percent(received: 429, expected: 1000) == 42)
        #expect(AppUpdateState.percent(received: 2000, expected: 1000) == 100)
    }
}
