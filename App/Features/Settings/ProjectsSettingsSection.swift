import SwiftUI
import Domain

/// Configurações → Projetos: os projetos cadastrados e a edição de cada um.
struct ProjectsSettingsSection: View {
    @Environment(AppModel.self) private var model
    let padding: CGFloat

    var body: some View {
        let projects = model.sessions.projects
        SettingsPage(title: UIText(.settingsProjects), subtitle: UIText(.settingsNameColorAndWorkingFolderOf), padding: padding) {
            if projects.isEmpty {
                EmptyState(message: UIText(.settingsNoProjects), detail: UIText(.settingsUseNewProjectInTheSession))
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
                            Button(UIText(.settingsEdit)) { model.workspaceSheet = .editProject(project) }.buttonStyle(WSButtonStyle())
                                .accessibilityLabel(UIText(.settingsEditProjectName(name: project.name)))
                        }
                        .settingsRowPadding()
                    }
                }
            }
        }
    }
}
