import Application

/// Seções das Configurações, na ordem do menu.
enum SettingsSection: String, CaseIterable, Identifiable {
    case connectors, projects, appearance, chat, commands, workspace, tools, dictation, development, application

    var id: Self { self }

    var title: UIText {
        switch self {
        case .connectors: UIText(.settingsConnectors)
        case .projects: UIText(.settingsProjects)
        case .appearance: UIText(.settingsAppearance)
        case .chat: UIText(.settingsChat)
        case .commands: UIText(.commandsTitle)
        case .workspace: UIText(.settingsSessionAndGit)
        case .tools: UIText(.settingsTools)
        case .dictation: UIText(.settingsDictation)
        case .development: UIText(.settingsDevelopment)
        case .application: UIText(.settingsApplication)
        }
    }

    var symbol: String {
        switch self {
        case .connectors: "powerplug"
        case .projects: "folder"
        case .appearance: "textformat"
        case .chat: "bubble.left"
        case .commands: "command"
        case .workspace: "arrow.triangle.branch"
        case .tools: "wrench.and.screwdriver"
        case .dictation: "mic"
        case .development: "chevron.left.forwardslash.chevron.right"
        case .application: "app.badge"
        }
    }
}

extension ConnectionState {
    /// Ação mostrada na linha do conector: a que resolve o estado atual.
    var rowAction: ConnectorAction? {
        switch self {
        case .ready: .disconnect
        case .offline: .reconnect
        default: availableActions.first
        }
    }

    /// Demais ações do estado, oferecidas nos detalhes.
    var detailActions: [ConnectorAction] { availableActions.filter { $0 != rowAction } }

    /// Um problema explica a saída na própria linha, sem exigir que a pessoa expanda.
    var showsGuidanceInRow: Bool {
        switch self {
        case .ready, .checking, .disconnected: false
        default: true
        }
    }
}

extension EffectiveLanguage {
    /// Cada idioma aparece com o próprio nome, igual nos dois idiomas da interface.
    var name: String {
        switch self {
        case .portuguese: "Português (Brasil)"
        case .english: "English (United States)"
        }
    }
}

extension InterfaceLanguage {
    var label: UIText {
        switch self {
        case .system: UIText(.settingsLanguageSystem)
        case .portuguese: .verbatim(EffectiveLanguage.portuguese.name)
        case .english: .verbatim(EffectiveLanguage.english.name)
        }
    }
}
