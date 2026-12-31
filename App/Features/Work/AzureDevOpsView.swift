import SwiftUI
import Domain
import Application

/// Áreas do Azure DevOps, abertas pelo ícone único do trilho.
enum AzureArea: String, CaseIterable, Hashable {
    case boards, repos, pipelines

    var title: UIText {
        switch self {
        case .boards: UIText(.workBoards)
        case .repos: UIText(.workRepos)
        case .pipelines: UIText(.workPipelines)
        }
    }

    var capability: Capability {
        switch self {
        case .boards: .workItems
        case .repos: .repositories
        case .pipelines: .automations
        }
    }
}

struct AzureDevOpsView: View {
    @Environment(AppModel.self) private var model
    let connector: ConnectorID

    /// Áreas que o PAT alcança. Falha temporária não esconde a área.
    private var areas: [AzureArea] {
        AzureArea.allCases.filter { area in
            if case .absent = model.connectors.capabilities[connector]?[area.capability] { false } else { true }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: Size.workListMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var content: some View {
        if let current = areas.contains(model.azureArea) ? model.azureArea : areas.first {
            SegmentedFilters(options: areas.map { ($0, $0.title) },
                             selection: Binding(get: { current }, set: { model.azureArea = $0 }))
            switch current {
            case .boards:
                AzureWorkItemsView(connector: connector)
            case .repos:
                WorkAreaView(connector: connector, title: .verbatim("Azure Repos"), sections: [.pullRequests, .repositories], vocabulary: .azure, usesCards: true)
                    .id(current)
            case .pipelines:
                WorkAreaView(connector: connector, title: .verbatim("Azure Pipelines"), sections: [.actions], vocabulary: .azure, usesCards: true)
                    .id(current)
            }
        } else {
            ViewHeader(title: .verbatim("Azure DevOps"), subtitle: .verbatim(model.displayName(connector)))
            EmptyState(message: UIText(.workTokenReachesNothing))
        }
    }
}

/// Seletor usado quando a conexão abrange vários projetos.
struct ProjectPicker: View {
    let projects: [String]
    /// Texto da opção que mantém todos; `nil` exige um projeto.
    var allLabel: UIText?
    @Binding var selection: String?

    var body: some View {
        Picker(UIText(.workProject), selection: $selection) {
            if let allLabel { Text(allLabel).tag(String?.none) }
            ForEach(projects, id: \.self) { Text($0).tag(Optional($0)) }
        }
        .clickableCursor()
        .frame(maxWidth: 360, alignment: .leading)
        .accessibilityLabel(UIText(.workProject))
        .padding(.bottom, Size.space3)
    }
}
