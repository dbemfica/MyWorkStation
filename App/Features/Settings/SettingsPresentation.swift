import Application

/// Seções das Configurações, na ordem do menu.
enum SettingsSection: String, CaseIterable, Identifiable {
    case connectors, projects, appearance, chat, workspace, tools, dictation, development, application

    var id: Self { self }

    var title: String {
        switch self {
        case .connectors: "Conectores"
        case .projects: "Projetos"
        case .appearance: "Aparência"
        case .chat: "Chat"
        case .workspace: "Sessão e Git"
        case .tools: "Ferramentas"
        case .dictation: "Ditado"
        case .development: "Desenvolvimento"
        case .application: "Aplicativo"
        }
    }

    var symbol: String {
        switch self {
        case .connectors: "powerplug"
        case .projects: "folder"
        case .appearance: "textformat"
        case .chat: "bubble.left"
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
