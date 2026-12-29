import Foundation
import Testing

/// Precisa da tela montada: confere que cada card entrega as tags do próprio item, no Dashboard e no Azure Boards.
@MainActor
@Suite("Tags dos cards", .serialized)
struct CardTagsE2ETests {
    private func connect(_ app: HeadlessApp) async throws {
        await app.model.applyConnectorConfiguration(AppModel.azureID, ["organization": "https://dev.azure.com/exemplo", "pat": "pat-ficticio"])
        await app.model.connectors.run(.connect, on: AppModel.azureID)
    }

    @Test("o card mostra as tags no Dashboard e na lista do Azure")
    func bothScreens() async throws {
        try await HeadlessApp.run(simulatedAzure: true) { app in
            try await connect(app)
            try await app.press("Dashboard")
            let card = try await app.wait("card no Dashboard") { app.button("Corrigir carrinho") }
            #expect(card.value.contains("Tags: checkout, web, urgente"))

            try await app.press("Azure DevOps")
            let row = try await app.wait("card no Azure") { app.button("#1 Corrigir carrinho, Bug, Active, Loja") }
            #expect(row.value.contains("Tags: checkout, web, urgente"))
        }
    }

    /// Imagens para revisão visual, só com a pasta informada em `TEST_RUNNER_MW_PRINTS`.
    @Test("prints das tags", .enabled(if: ProcessInfo.processInfo.environment["MW_PRINTS"] != nil), arguments: [1280, 720], ["dashboard", "azure"])
    func prints(width: Int, screen: String) async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MW_PRINTS"]))
        try await HeadlessApp.run(size: CGSize(width: width, height: screen == "azure" ? 820 : 1200), simulatedAzure: true) { app in
            @MainActor func shoot(_ name: String) async throws {
                for _ in 0..<15 { try await Task.sleep(for: .milliseconds(30)); app.window.contentView?.layoutSubtreeIfNeeded() }
                try app.snapshot().write(to: folder.appendingPathComponent("tags-\(screen)-\(width)-\(name).png"))
            }
            try await connect(app)
            let card = screen == "azure" ? "#1 Corrigir carrinho, Bug, Active, Loja" : "Corrigir carrinho"
            try await app.press(screen == "azure" ? "Azure DevOps" : "Dashboard")
            try await app.wait("card") { app.button(card) }
            try await shoot("tela")
            try await app.press(card)
            try await shoot("detalhes")
        }
    }
}
