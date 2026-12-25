import Foundation
import Domain
import Application
import Adapters

/// Ligação do Dashboard com os conectores e as sessões.
extension AppModel {
    func makeDashboard() -> DashboardController {
        DashboardController(
            store: JSONDashboardStore(directory: dashboardFolder),
            order: { [weak self] in
                guard let self else { return [] }
                return self.visibleConnectors.map(\.id).filter(self.connectors.isEnabled)
            },
            sources: { [weak self] in self?.activePorts((any DashboardSourcePort).self) ?? [] },
            issuesInSession: { [weak self] in self?.dashboardIssues ?? [] },
            describe: WorkErrorText.describe)
    }

    /// Origens conectadas que alimentam o Dashboard.
    var dashboardSources: [ConnectorID] { activePorts((any DashboardSourcePort).self).map(\.0) }

    /// Issues do GitHub com sessão não arquivada, como `dono/repo#12` em minúsculas.
    var dashboardIssues: Set<String> {
        Set(sessions.infos.compactMap { info in
            guard info.archivedAt == nil, let issue = info.linkedIssue, issue.connector == Self.gitHubID else { return nil }
            return "\(issue.repository)#\(issue.number)".lowercased()
        })
    }

    /// Origens que mostram dados guardados porque a conexão falhou. Uma conexão em verificação ainda não é falha.
    var disconnectedDashboardSources: [ConnectorID] {
        dashboard.summary.sources.filter { id in
            guard dashboard.errors[id] == nil else { return false }
            switch connectors.states[id] {
            case .ready, .checking, nil: return false
            default: return true
            }
        }
    }

    func openConnectorSettings() {
        settingsSection = .connectors
        connectors.navigate(to: .settings)
    }
}
