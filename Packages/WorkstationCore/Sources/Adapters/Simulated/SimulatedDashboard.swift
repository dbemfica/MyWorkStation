import Foundation
import Domain
import Application

/// Dados fictícios do Dashboard, sempre em volta da semana atual.
extension SimulatedServiceConnector: DashboardSourcePort {
    private func item(_ number: Int, _ title: String, _ kind: DashboardItem.Kind, phase: DashboardItem.Phase = .todo, due: Date? = nil,
                      date: Date? = nil) -> DashboardItem {
        DashboardItem(source: descriptor.id, service: "Serviço simulado", kind: kind, kindLabel: kind == .pullRequest ? "PR" : "Issue",
                      reference: "#\(number)", project: "simulado/projeto", title: title,
                      summary: "Descrição fictícia. Nenhum serviço real foi consultado.", phase: phase, due: due, date: date)
    }

    public func dashboardPlan() async throws -> DashboardPlan {
        let now = Date()
        let open = work.lock.withLock { work.issues.filter(\.isOpen) }
        return DashboardPlan(
            assigned: open.map { item($0.number, $0.title, .issue, due: $0.number == 1 ? now : nil, date: now) }
                + [item(18, "Ajustar estados vazios", .issue, phase: .active, due: now.addingTimeInterval(2 * 86_400), date: now)],
            authored: [item(33, "Preservar filtro ao trocar de sessão", .pullRequest, date: now)],
            reviews: [item(31, "Unificar estados de carregamento", .pullRequest, date: now)])
    }

    public func dashboardHistory(in week: DashboardWeek) async throws -> DashboardHistory {
        func at(_ day: Int, _ hour: Int = 12) -> Date { week.start.addingTimeInterval(Double(day * 24 + hour) * 3600) }
        let perDay = [3, 4, 3, 5, 3, 0, 0]
        let commits = perDay.enumerated().flatMap { day, count in
            (0..<count).map { index in
                DashboardCommit(id: "simulado-\(day)-\(index)", source: descriptor.id, service: "Serviço simulado", project: "simulado/projeto",
                                title: "Commit fictício \(day + 1).\(index + 1)", date: at(day, 9 + index))
            }
        }
        return DashboardHistory(week: week, commits: commits,
                                merged: [item(5, "Restaurar a posição de leitura", .pullRequest, date: at(4)), item(7, "Exibir falhas de sincronização", .pullRequest, date: at(1))],
                                completed: [item(9, "Corrigir ordenação de sessões", .issue, date: at(2))],
                                reviewed: [item(12, "Tratar preferências ausentes", .pullRequest, date: at(0))])
    }
}
