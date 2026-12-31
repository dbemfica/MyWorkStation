import SwiftUI
import Domain
import Application

/// Resolve a view de uma área contribuída por um conector.
struct ContributedDestinationView: View {
    @Environment(AppModel.self) private var model
    let connector: ConnectorID
    let contribution: String
    let padding: CGFloat
    @State private var position = ScrollPosition()

    var body: some View {
        let title = model.connectors.railItems.first { $0.id == contribution }.map { UIText($0.title) } ?? .verbatim(contribution)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                switch contribution {
                case "github.main":
                    GitHubView()
                case "teams.main":
                    TeamsView(connector: connector)
                case "azure-devops.main":
                    AzureDevOpsView(connector: connector)
                case "simulated.runs":
                    WorkAreaView(connector: connector, title: title, sections: [.issues, .actions])
                case "simulated.board":
                    BoardsView(connector: connector, title: title)
                default:
                    ViewHeader(title: title, subtitle: .verbatim(model.displayName(connector)))
                    EmptyState(message: UIText(.commonThisAreaHasNoContentYet))
                }
            }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollPosition($position)
        // Cada tela do GitHub abre do início, e não onde a anterior parou.
        .onChange(of: model.gitHub.page) { position.scrollTo(edge: .top) }
    }
}
