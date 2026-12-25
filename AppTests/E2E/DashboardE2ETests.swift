import Foundation
import Testing
import Domain
import Application

extension AppFlowTests {
    /// Precisa da tela montada: confere a rota do trilho, a leitura disparada pela abertura e as folhas dos cards e indicadores.
    @Test("Dashboard: abrir, filtrar por origem e ver um card e um indicador")
    func dashboard() async throws {
        try await HeadlessApp.run { app in
            try await app.press("Dashboard")
            try await app.waitUntil("aviso sem origens") { app.text(containing: "Nenhuma origem conectada") != nil }
            try await app.connect("Serviço simulado")
            try await app.connect("GitHub")

            try await app.press("Dashboard")
            try await app.waitUntil("cards das duas origens") {
                app.button("Exportar logs em JSON") != nil && app.button("Ajustar estados vazios") != nil
            }
            #expect(app.button("Nova sessão") == nil, "o painel de sessões não aparece no Dashboard")
            #expect(app.text(containing: "Atualizado agora") != nil)

            try await app.press("Serviço simulado")
            try await app.waitUntil("só a origem escolhida") { app.button("Exportar logs em JSON") == nil }

            try await app.press("Ajustar estados vazios")
            try await app.waitUntil("detalhes do card") { app.text(containing: "Descrição fictícia") != nil }
            try await app.press("Fechar")
            try await app.waitUntil("detalhes fechados") { app.text(containing: "Descrição fictícia") == nil }

            try await app.press("Commits")
            try await app.waitUntil("registros do indicador") { app.text(containing: "18 registros") != nil }
            try await app.press("Fechar")
            try await app.waitUntil("lista fechada") { app.text(containing: "18 registros") == nil }

            let before = try #require(app.model.dashboard.lastRead)
            try await app.press("Atualizar")
            try await app.waitUntil("nova leitura") { (app.model.dashboard.lastRead ?? before) > before }
        }
    }
}
