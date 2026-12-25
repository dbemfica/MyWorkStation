import SwiftUI
import Domain

/// Configurações → Projetos: os projetos cadastrados e a edição de cada um.
struct ProjectsSettingsSection: View {
    @Environment(AppModel.self) private var model
    let padding: CGFloat

    var body: some View {
        let projects = model.sessions.projects
        SettingsPage(title: "Projetos", subtitle: "Nome, cor e pasta de trabalho de cada projeto.", padding: padding) {
            if projects.isEmpty {
                EmptyState(message: "Nenhum projeto.", detail: "Use Novo projeto, na lista de sessões, para cadastrar o primeiro.")
            } else {
                SettingsGroup {
                    ForEach(projects) { project in
                        HStack(spacing: Size.space3) {
                            if let color = project.color { ProjectColorDot(color: color) }
                            VStack(alignment: .leading, spacing: Size.space1) {
                                Text(project.name).type(Typo.body).foregroundStyle(Palette.text).lineLimit(1)
                                Text(project.workingDirectory).type(Typo.caption).foregroundStyle(Palette.textSecondary)
                                    .lineLimit(1).truncationMode(.middle).help(project.workingDirectory)
                            }
                            Spacer(minLength: 0)
                            Button("Editar") { model.workspaceSheet = .editProject(project) }.buttonStyle(WSButtonStyle())
                                .accessibilityLabel("Editar projeto \(project.name)")
                        }
                        .settingsRowPadding()
                    }
                }
            }
        }
    }
}
