import AppKit
import Testing

@MainActor
struct SessionsSidebarTitleTests {
    @Test("A barra lateral começa com o cabeçalho Sessions")
    func sessionsIsTheOnlySidebarTitle() async throws {
        // A árvore de acessibilidade da tela montada confirma quais cabeçalhos foram exibidos.
        try await HeadlessApp.run(language: .english) { app in
            try await app.press("Agents")

            try await app.waitUntil("cabeçalho Sessions") { app.text(containing: "Sessions")?.label == "Sessions" }
            #expect(app.text(containing: "My Workstation") == nil)
            if let folder = ProcessInfo.processInfo.environment["MW_PRINTS"] {
                try app.snapshot().write(to: URL(fileURLWithPath: folder).appendingPathComponent("sessions.png"))
            }
        }
    }
}
