import AppKit
import Domain
import Testing

/// As regras do quadro, da criação e das gravações têm testes unitários. Aqui fica só o que depende da tela
/// montada: qual painel aparece, a folha de confirmação e a ligação dos botões com o modelo.
extension AppFlowTests {
    @MainActor private func openGitHub(_ app: HeadlessApp) async throws {
        try await app.connect("GitHub")
        try await app.press("GitHub")
        try await app.waitUntil("repositórios") { !app.model.gitHub.repositories.isEmpty }
        app.model.gitHub.select(repository: "exemplo/simulado")
        try await app.wait("card da issue") { app.button("Abrir issue #101, Exportar logs em JSON") }
    }

    @Test("o GitHub só aparece conectado, e o painel dele substitui o de sessões")
    func gitHubAreaFollowsTheConnection() async throws {
        try await HeadlessApp.run { app in
            try await app.press("Agentes")
            #expect(app.button("GitHub") == nil)

            try await openGitHub(app)
            #expect(app.button("Repositório") != nil)
            #expect(app.button("Ocultar painel") != nil)
            #expect(app.button("#42 · Evitar refresh duplicado") != nil)

            await app.model.connectors.disconnect(AppModel.gitHubID)
            try await app.waitUntil("área removida") { app.button("GitHub") == nil && app.button("Ocultar painel") == nil }
        }
    }

    @Test("texto vira pré-visualização, passa pela confirmação e só então vira card")
    func issueIsCreatedAfterConfirmation() async throws {
        try await HeadlessApp.run { app in
            try await openGitHub(app)
            app.model.gitHub.promptText = "Salvar filtros #cli\nGuardar a última busca."
            try await app.press("Criar preview")
            try await app.press("Revisar e criar")
            try await app.waitUntil("folha de confirmação") { !app.window.heldSheets.isEmpty }
            #expect(app.model.gitHub.issues.contains { $0.title == "Salvar filtros" } == false)

            try await app.press("Confirmar")
            try await app.wait("card novo") {
                app.first { $0.isButton && $0.label.hasPrefix("Abrir issue #") && $0.label.hasSuffix("Salvar filtros") }
            }
        }
    }

    @Test("detalhe da issue mostra a descrição, a edição e o PR ligado")
    func issueDetailOpensFromTheCard() async throws {
        try await HeadlessApp.run { app in
            try await openGitHub(app)
            try await app.press("Abrir issue #102, Renovar token expirado")
            try await app.wait("PR ligado") { app.text(containing: "Pull requests ligados") }
            try await app.press("Editar")
            try await app.wait("editor") { app.button("Revisar e salvar") }
            try await app.press("Cancelar edição")
            try await app.press("Voltar ao quadro")
            try await app.wait("quadro") { app.button("Criar preview") }
        }
    }

    @Test("PR abre com o primeiro diff visível, e os outros arquivos só montam ao expandir")
    func pullRequestFilesExpand() async throws {
        // Janela alta: a lista só monta os arquivos que cabem na área visível.
        try await HeadlessApp.run(size: CGSize(width: 1280, height: 1400)) { app in
            try await openGitHub(app)
            try await app.press("#42 · Evitar refresh duplicado")
            let first = try await app.wait("primeiro arquivo") { app.button("Arquivo src/token.ts") }
            #expect(first.value.hasPrefix("aberto"))
            let second = try await app.wait("segundo arquivo") { app.button("Arquivo tests/token.test.ts") }
            #expect(second.value.hasPrefix("fechado"))
            try await app.press("Arquivo tests/token.test.ts")
            try await app.waitUntil("segundo aberto") { app.button("Arquivo tests/token.test.ts")?.value.hasPrefix("aberto") == true }
        }
    }
}
