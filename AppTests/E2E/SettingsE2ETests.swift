import AppKit
import Testing
import Domain

/// Só a tela montada mostra qual seção está à vista, se o painel de sessões saiu e o que a linha expandida revela.
@MainActor
@Suite("E2E: Configurações", .serialized)
struct SettingsE2ETests {
    private func heading(_ title: String, in app: HeadlessApp) -> Element? {
        app.first { $0.role == NSAccessibility.Role(rawValue: "AXHeading") && $0.label == title }
    }

    @Test("o menu troca a seção, a escolha é lembrada e o painel de sessões volta ao sair")
    func menuSwitchesSections() async throws {
        try await HeadlessApp.run { app in
            #expect(app.button("Ocultar sessões") != nil)
            try await app.press("Configurações")
            try await app.wait("conectores") { app.button("Conectar Serviço simulado") }
            #expect(app.button("Ocultar sessões") == nil)

            for title in ["Aparência", "Chat", "Sessão e Git", "Ferramentas", "Ditado", "Desenvolvimento", "Aplicativo", "Conectores"] {
                try await app.press(title)
                try await app.wait("seção \(title)") { heading(title, in: app) }
                #expect((app.button("Conectar Serviço simulado") != nil) == (title == "Conectores"))
            }

            try await app.press("Aparência")
            try await app.press("Agentes")
            try await app.wait("painel de sessões") { app.button("Ocultar sessões") }
            try await app.press("Configurações")
            try await app.wait("seção lembrada") { heading("Aparência", in: app) }
        }
    }

    /// Só a tela montada mostra que o campo é protegido, que o valor chega ao armazenamento e que ele sai da tela.
    @Test("o PAT é digitado em campo protegido e some da tela depois de salvo")
    func secretFieldIsProtectedAndCleared() async throws {
        try await HeadlessApp.run(simulatedAzure: true) { app in
            let azure = ConnectorID("azure-devops")
            await app.model.applyConnectorConfiguration(azure, ["organization": "https://dev.azure.com/exemplo", "project": "Projeto"])
            try await app.press("Configurações")
            try await app.press("Detalhes de Azure DevOps")
            try await app.fill("connector-secret-pat", "pat-ficticio")
            let field = app.element(id: "connector-secret-pat").flatMap { ($0.object as? NSCell)?.controlView ?? $0.object as? NSView }
            #expect(field is NSSecureTextField)
            try await app.press("Aplicar configuração")
            try await app.wait("aviso de valor salvo") { app.text(containing: "Salvo no Keychain") }
            #expect(app.text(containing: "pat-ficticio") == nil)
        }
    }

    @Test("a linha do conector mostra a ação principal; os detalhes trazem as demais")
    func connectorRowExpands() async throws {
        try await HeadlessApp.run { app in
            try await app.connect("Serviço simulado")
            try await app.wait("ação principal") { app.button("Desconectar Serviço simulado") }
            #expect(app.button("Testar conexão Serviço simulado") == nil)
            #expect(app.text(containing: "Capacidades por área") == nil)

            try await app.press("Detalhes de Serviço simulado")
            try await app.wait("teste de conexão") { app.button("Testar conexão Serviço simulado") }
            #expect(app.button("Reconectar Serviço simulado") != nil)
            #expect(app.button("Simular offline") != nil)
            #expect(app.text(containing: "Capacidades por área") != nil)

            try await app.press("Detalhes de Serviço simulado")
            try await app.waitUntil("detalhes recolhidos") { app.button("Testar conexão Serviço simulado") == nil }
        }
    }
}
