import Domain
import Foundation
import Testing

/// Precisa da tela montada: liga a busca, o cartão, a folha de detalhes, a confirmação e a recarga da lista.
@MainActor
@Suite("Itens de trabalho do Azure", .serialized)
struct AzureWorkItemsE2ETests {
    private func open(_ app: HeadlessApp) async throws {
        await app.model.applyConnectorConfiguration(AppModel.azureID, ["organization": "https://dev.azure.com/exemplo", "pat": "pat-ficticio"])
        await app.model.connectors.run(.connect, on: AppModel.azureID)
        try await app.press("Azure DevOps")
        try await app.wait("itens") { app.button("#1 Corrigir carrinho, Bug, Active, Loja") }
    }

    @Test("mudar o estado pelos detalhes confirma, recarrega a lista e mantém a busca")
    func changeState() async throws {
        try await HeadlessApp.run(simulatedAzure: true) { app in
            try await open(app)
            #expect(app.text(containing: "2 itens") != nil)
            for gone in ["Novo item", "Atualizar", "Todos", "Ações do item #1"] { #expect(app.button(gone) == nil, "\(gone)") }
            try await app.fill("azure-items-search", "carrinho")
            try await app.waitUntil("lista filtrada") { app.button("#2 Publicar portal, Task, To Do, Portal") == nil }

            try await app.press("#1 Corrigir carrinho, Bug, Active, Loja")
            try await app.wait("descrição") { app.text(containing: "O carrinho perde os itens") }
            #expect(app.text(containing: "Sprint 12") != nil)
            // Escolher no menu abriria uma janela própria; o seletor grava neste mesmo valor.
            app.model.openWorkItem?.state = "Resolved"
            try await app.wait("Salvar ativo") { app.first { $0.label == "Salvar" && $0.isButton && $0.isEnabled } }
            try await app.press("Salvar")
            try await app.press("Confirmar")
            try await app.wait("estado novo") { app.button("#1 Corrigir carrinho, Bug, Resolved, Loja") }
            #expect(app.button("#2 Publicar portal, Task, To Do, Portal") == nil)
        }
    }

    /// Imagens para revisão visual, só com a pasta informada em `TEST_RUNNER_MW_PRINTS`.
    @Test("prints da área", .enabled(if: ProcessInfo.processInfo.environment["MW_PRINTS"] != nil), arguments: [1280, 720])
    func prints(width: Int) async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MW_PRINTS"]))
        try await HeadlessApp.run(size: CGSize(width: width, height: 820), simulatedAzure: true) { app in
            @MainActor func shoot(_ name: String) async throws {
                for _ in 0..<15 { try await Task.sleep(for: .milliseconds(30)); app.window.contentView?.layoutSubtreeIfNeeded() }
                try app.snapshot(scale: 1).write(to: folder.appendingPathComponent("azure-\(width)-\(name).png"))
            }
            try await open(app)
            try await shoot("boards")
            for area in ["Repos", "Repositórios", "Pipelines"] { try await app.press(area); try await shoot(area) }
            try await app.press("Boards")
            try await app.press("#1 Corrigir carrinho, Bug, Active, Loja")
            try await app.wait("descrição") { app.text(containing: "O carrinho perde os itens") }
            app.model.openWorkItem?.state = "Resolved"
            try await shoot("detalhes")
        }
    }
}
