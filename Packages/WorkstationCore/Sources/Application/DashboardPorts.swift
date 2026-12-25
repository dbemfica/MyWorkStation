import Foundation
import Domain

/// Leituras do Dashboard numa origem. Só consulta; nunca grava no serviço.
public protocol DashboardSourcePort: Sendable {
    /// Itens atribuídos, PRs abertos pela pessoa e PRs que esperam a revisão dela.
    func dashboardPlan() async throws -> DashboardPlan
    /// O que a pessoa fez na semana: commits da branch principal, PRs mesclados, itens concluídos e PRs revisados.
    func dashboardHistory(in week: DashboardWeek) async throws -> DashboardHistory
}

/// Cache do Dashboard entre aberturas do app. Perder o arquivo só custa uma nova leitura, então nada aqui falha.
public protocol DashboardStore: Sendable {
    func load() async -> [ConnectorID: DashboardSnapshot]
    func save(_ snapshots: [ConnectorID: DashboardSnapshot]) async
}
