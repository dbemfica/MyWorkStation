import Foundation
import Testing

/// Gera imagens do Dashboard para revisão visual. Só roda quando a pasta de saída é informada em
/// `TEST_RUNNER_MW_PRINTS`; na suíte normal fica desligado.
@MainActor
@Suite("Prints do Dashboard", .serialized, .enabled(if: ProcessInfo.processInfo.environment["MW_PRINTS"] != nil))
struct DashboardPrintTests {
    @Test(arguments: [720, 1364], ["detalhe", "commits"])
    func screen(width: Int, sheet: String) async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MW_PRINTS"]))
        try await HeadlessApp.run(size: CGSize(width: width, height: 1500)) { app in
            @MainActor func shoot(_ name: String) async throws {
                for _ in 0..<10 { try await Task.sleep(for: .milliseconds(30)); app.window.contentView?.layoutSubtreeIfNeeded() }
                try app.snapshot(scale: 1).write(to: folder.appendingPathComponent("dashboard-\(width)-\(name).png"))
            }
            try await app.press("Dashboard")
            try await shoot("vazio")
            try await app.connect("Serviço simulado")
            try await app.connect("GitHub")
            try await app.press("Dashboard")
            try await app.waitUntil("cards") { app.button("Exportar logs em JSON") != nil }
            try await shoot("tela")
            // Uma folha por montagem: a janela falsa mantém o tamanho da primeira.
            try await app.press(sheet == "commits" ? "Commits" : "Ajustar estados vazios")
            try await shoot(sheet)
        }
    }
}
