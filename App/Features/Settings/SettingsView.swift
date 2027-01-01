import SwiftUI

/// Configurações: menu de seções à esquerda e uma seção por vez à direita.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    let padding: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar().frame(width: padding == Size.workspacePaddingCompact ? Size.sessionSidebarMinWidth : Size.sessionSidebarWidth)
            Group {
                switch model.settingsSection {
                case .connectors: ConnectorsSettingsSection(padding: padding)
                case .projects: ProjectsSettingsSection(padding: padding)
                case .appearance: AppearanceSettingsSection(padding: padding)
                case .chat: ChatSettingsSection(padding: padding)
                case .commands: CommandsSettingsSection(padding: padding)
                case .workspace: WorkspaceSettingsSection(padding: padding)
                case .tools: ToolsSettingsSection(padding: padding)
                case .dictation: DictationSettingsSection(padding: padding)
                case .development: DevelopmentSettingsSection(padding: padding)
                case .application: ApplicationSettingsSection(padding: padding)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
