import Foundation
import Testing
import Domain
import TestSupport

/// Só a tela montada mostra se a linha acompanha o estado e se os botões chegam ao controlador.
@MainActor
@Suite("E2E: atualização do app", .serialized)
struct AppUpdateE2ETests {
    @Test("busca no clique, mostra o progresso e só reinicia no clique final")
    func flow() async throws {
        try await HeadlessApp.run { app in
            let fake = try #require(app.model.composition.updater as? FakeAppUpdater)
            try await app.press("Configurações")
            try await app.press("Aplicativo")
            try await app.wait("versão") { app.text(containing: "Versão 1.0.0 (1)") }
            #expect(fake.checks == 0)
            try await app.press("Buscar atualizações")
            #expect(fake.checks == 1)
            fake.send(.downloading(version: "9.0", percent: 42))
            try await app.wait("progresso") { app.text(containing: "42%") }
            fake.send(.ready(version: "9.0"))
            try await app.wait("versão pronta") { app.text(containing: "Versão 9.0 pronta") }
            #expect(fake.installs == 0)
            try await app.press("Reiniciar e atualizar")
            #expect(fake.installs == 1)
        }
    }

    /// Imagens para revisão visual; só roda com `TEST_RUNNER_MW_PRINTS`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MW_PRINTS"] != nil))
    func prints() async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MW_PRINTS"]))
        let states: [(String, AppUpdateState)] = [
            ("1-inicial", .idle), ("2-baixando", .downloading(version: "9.0", percent: 42)), ("3-pronta", .ready(version: "9.0")),
            ("4-atual", .upToDate), ("5-falha", .failed(NormalizedError(code: "x", message: "Não foi possível baixar a atualização.", recovery: "Confira sua conexão e tente de novo."))),
        ]
        try await HeadlessApp.run { app in
            let fake = try #require(app.model.composition.updater as? FakeAppUpdater)
            try await app.press("Configurações")
            app.model.settingsSection = .application
            for (name, state) in states {
                fake.send(state)
                try await app.wait(name) { app.text(containing: state.title) }
                try await Task.sleep(for: .milliseconds(200))
                try app.snapshot(scale: 1).write(to: folder.appendingPathComponent("atualizacao-\(name).png"))
            }
        }
    }
}
