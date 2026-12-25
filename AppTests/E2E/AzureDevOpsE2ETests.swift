import Domain
import Foundation
import Testing

/// Precisa da tela montada: liga o ícone do trilho, as abas e o seletor de projeto ao conector.
@MainActor
@Suite("Área do Azure DevOps", .serialized)
struct AzureDevOpsE2ETests {
    static let azure = ConnectorID("azure-devops")

    @Test("conectar sem projeto põe o ícone no trilho e mostra os itens de todos os projetos")
    func iconOpensItemsOfEveryProject() async throws {
        try await HeadlessApp.run(simulatedAzure: true) { app in
            #expect(app.button("Azure DevOps") == nil)
            await app.model.applyConnectorConfiguration(Self.azure, ["organization": "https://dev.azure.com/exemplo", "pat": "pat-ficticio"])
            await app.model.connectors.run(.connect, on: Self.azure)
            try await app.press("Azure DevOps")
            try await app.wait("item do primeiro projeto") { app.text(containing: "Corrigir carrinho") ?? app.button("#1 Corrigir carrinho, Bug, Active, Loja") }
            try await app.wait("item do segundo projeto") { app.button("#2 Publicar portal, Task, To Do, Portal") }

            try await app.press("Pipelines")
            try await app.wait("pipeline do primeiro projeto") { app.button("Executar CI Loja") }
            app.model.updatePreferences { $0.selectedProjects[Self.azure.rawValue] = "Portal" }
            try await app.wait("pipeline do projeto escolhido") { app.button("Executar CI Portal") }
        }
    }

    /// Imagens para revisão visual, só com a pasta informada em `TEST_RUNNER_MW_PRINTS`.
    @Test("prints da área", .enabled(if: ProcessInfo.processInfo.environment["MW_PRINTS"] != nil))
    func prints() async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MW_PRINTS"]))
        try await HeadlessApp.run(simulatedAzure: true) { app in
            await app.model.applyConnectorConfiguration(Self.azure, ["organization": "https://dev.azure.com/exemplo", "pat": "pat-ficticio"])
            await app.model.connectors.run(.connect, on: Self.azure)
            try await app.press("Azure DevOps")
            for area in ["Boards", "Repos", "Pipelines"] {
                try await app.press(area)
                for _ in 0..<15 { try await Task.sleep(for: .milliseconds(30)); app.window.contentView?.layoutSubtreeIfNeeded() }
                try app.snapshot(scale: 1).write(to: folder.appendingPathComponent("azure-\(area).png"))
            }
        }
    }
}
