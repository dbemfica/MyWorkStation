import SwiftUI
import Domain
import Application

/// Áreas do Azure DevOps, abertas pelo ícone único do trilho.
enum AzureArea: String, CaseIterable, Hashable {
    case boards, repos, pipelines

    var title: String {
        switch self {
        case .boards: "Boards"
        case .repos: "Repos"
        case .pipelines: "Pipelines"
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
                WorkAreaView(connector: connector, title: "Azure Repos", sections: [.pullRequests, .repositories], vocabulary: .azure, usesCards: true)
                    .id(current)
            case .pipelines:
                WorkAreaView(connector: connector, title: "Azure Pipelines", sections: [.actions], vocabulary: .azure, usesCards: true)
                    .id(current)
            }
        } else {
            ViewHeader(title: "Azure DevOps", subtitle: model.displayName(connector))
            EmptyState(message: "O PAT não alcança Boards, Repos nem Pipelines. Confira os escopos em Configurações.")
        }
    }
}

/// Seletor usado quando a conexão abrange vários projetos.
struct ProjectPicker: View {
    let projects: [String]
    /// Texto da opção que mantém todos; `nil` exige um projeto.
    var allLabel: String?
    @Binding var selection: String?

    var body: some View {
        Picker("Projeto", selection: $selection) {
            if let allLabel { Text(allLabel).tag(String?.none) }
            ForEach(projects, id: \.self) { Text($0).tag(Optional($0)) }
        }
        .clickableCursor()
        .frame(maxWidth: 360, alignment: .leading)
        .accessibilityLabel("Projeto")
        .padding(.bottom, Size.space3)
    }
}
