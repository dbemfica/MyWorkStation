import Foundation
import Domain

public struct Preferences: Hashable, Sendable, Codable {
    public var favoriteModels: [String] = []
    public var sidebarWidth: Double = 232
    public var sidebarCollapsed = false
    public var enabledConnectors: [String] = []
    /// Idioma falado no ditado, independente do idioma da interface.
    public var dictationLocale = "pt-BR"
    public var lastSelection: AgentSelection?
    /// Caminho indicado manualmente para executáveis (Finder não herda o PATH do terminal).
    public var executablePaths: [String: String] = [:]
    /// Configuração não secreta por conector (host, organização, projeto…).
    public var connectorSettings: [String: [String: String]] = [:]
    public var readInboxItems: [String] = []
    public var showSimulatedConnectors = false
    /// Configurações → Chat: esconde comandos, arquivos e ferramentas na conversa.
    public var hideToolCalls = false
    /// Configurações → Aparência: medidor de contexto no compositor.
    public var showContextMeter = true
    /// Modo de permissão das sessões novas.
    public var defaultPermissionMode: PermissionMode = .supervised
    /// Configurações → Chat: o que Enviar faz com o agente trabalhando.
    public var sendWhileRunning: SendWhileRunning = .queue
    /// Skills que não aparecem nos menus `$` e `:`.
    public var hiddenSkills: [String] = []
    /// Configurações → Chat: texto fantasma com o próximo prompt sugerido pelo agente.
    public var promptSuggestions = true
    /// Família, tamanho e espaçamento do texto do app.
    public var font = FontPreferences()
    /// Configurações → Conversa: o agente gera o título da sessão depois do primeiro turno.
    public var generateSessionTitles = false
    /// Agente dos textos auxiliares (título, branch, commit, PR); `nil` usa o da sessão.
    public var auxiliarySelection: AgentSelection?
    /// Painel direito de cada sessão (chave: UUID da sessão).
    public var sidePanels: [String: SidePanelState] = [:]
    /// Último repositório aberto na área do GitHub.
    public var gitHubRepository: String?
    /// Último projeto escolhido por conector, quando a conexão abrange vários.
    public var selectedProjects: [String: String] = [:]
    /// Contas de cada agente e a padrão. Nome, identidade e pasta ficam só aqui.
    public var agentAccounts = AgentAccountBook()
    /// Configurações → Aplicativo: idioma dos textos do app. Não afeta conversas, agentes nem ditado.
    public var interfaceLanguage = InterfaceLanguage.system
    /// Configurações → Comandos.
    public var customCommands: [CustomCommand] = []

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Preferences()
        favoriteModels = try c.decodeIfPresent([String].self, forKey: .favoriteModels) ?? d.favoriteModels
        sidebarWidth = try c.decodeIfPresent(Double.self, forKey: .sidebarWidth) ?? d.sidebarWidth
        sidebarCollapsed = try c.decodeIfPresent(Bool.self, forKey: .sidebarCollapsed) ?? d.sidebarCollapsed
        enabledConnectors = try c.decodeIfPresent([String].self, forKey: .enabledConnectors) ?? d.enabledConnectors
        dictationLocale = try c.decodeIfPresent(String.self, forKey: .dictationLocale) ?? d.dictationLocale
        lastSelection = try c.decodeIfPresent(AgentSelection.self, forKey: .lastSelection)
        executablePaths = try c.decodeIfPresent([String: String].self, forKey: .executablePaths) ?? [:]
        connectorSettings = try c.decodeIfPresent([String: [String: String]].self, forKey: .connectorSettings) ?? [:]
        readInboxItems = try c.decodeIfPresent([String].self, forKey: .readInboxItems) ?? []
        showSimulatedConnectors = try c.decodeIfPresent(Bool.self, forKey: .showSimulatedConnectors) ?? false
        hideToolCalls = try c.decodeIfPresent(Bool.self, forKey: .hideToolCalls) ?? false
        showContextMeter = try c.decodeIfPresent(Bool.self, forKey: .showContextMeter) ?? true
        defaultPermissionMode = try c.decodeIfPresent(PermissionMode.self, forKey: .defaultPermissionMode) ?? .supervised
        sendWhileRunning = try c.decodeIfPresent(SendWhileRunning.self, forKey: .sendWhileRunning) ?? .queue
        hiddenSkills = try c.decodeIfPresent([String].self, forKey: .hiddenSkills) ?? []
        promptSuggestions = try c.decodeIfPresent(Bool.self, forKey: .promptSuggestions) ?? true
        font = try c.decodeIfPresent(FontPreferences.self, forKey: .font) ?? d.font
        generateSessionTitles = try c.decodeIfPresent(Bool.self, forKey: .generateSessionTitles) ?? false
        auxiliarySelection = try c.decodeIfPresent(AgentSelection.self, forKey: .auxiliarySelection)
        sidePanels = try c.decodeIfPresent([String: SidePanelState].self, forKey: .sidePanels) ?? [:]
        gitHubRepository = try c.decodeIfPresent(String.self, forKey: .gitHubRepository)
        selectedProjects = try c.decodeIfPresent([String: String].self, forKey: .selectedProjects) ?? [:]
        agentAccounts = try c.decodeIfPresent(AgentAccountBook.self, forKey: .agentAccounts) ?? AgentAccountBook()
        customCommands = try c.decodeIfPresent([CustomCommand].self, forKey: .customCommands) ?? []
        // Um valor desconhecido não pode derrubar as outras preferências.
        interfaceLanguage = (try? c.decodeIfPresent(InterfaceLanguage.self, forKey: .interfaceLanguage)) ?? .system
    }
}

public struct PersistedState: Hashable, Sendable, Codable {
    /// 2: sessões com atividade, uso, plano e informações do runtime (campos opcionais na leitura do 1).
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    public var sessions: [AgentSession]
    public var projects: [LocalProject]
    public var selectedSessionID: SessionID?
    public var preferences: Preferences
    /// Rascunhos guardados com ⌘S.
    public var draftStash = DraftStash()

    public init(sessions: [AgentSession], selectedSessionID: SessionID?, preferences: Preferences,
                projects: [LocalProject] = []) {
        self.schemaVersion = Self.currentSchemaVersion
        self.sessions = sessions
        self.projects = projects
        self.selectedSessionID = selectedSessionID
        self.preferences = preferences
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        sessions = try c.decodeIfPresent([AgentSession].self, forKey: .sessions) ?? []
        projects = try c.decodeIfPresent([LocalProject].self, forKey: .projects) ?? []
        selectedSessionID = try c.decodeIfPresent(SessionID.self, forKey: .selectedSessionID)
        preferences = try c.decodeIfPresent(Preferences.self, forKey: .preferences) ?? Preferences()
        draftStash = try c.decodeIfPresent(DraftStash.self, forKey: .draftStash) ?? DraftStash()
    }

    /// Prepara o estado para restauração sem repetir operações externas: execuções
    /// em andamento ao fechar ficam pausadas, com aviso na conversa.
    public func preparedForRestore() -> PersistedState {
        var copy = self
        copy.sessions = sessions.map { session in
            var s = session
            if s.status.isActive {
                s.status = .paused
                s.activeRunID = nil
                s.runStartedAt = nil
                s.pendingApprovals = []
                s.pendingQuestions = []
                s.closeRunningActivities(runID: nil, state: .declined)
                s.messages = s.messages.map { m in
                    var m = m
                    if m.state == .sending || m.state == .streaming { m.state = .cancelled }
                    return m
                }
                s.messages.append(Message(notice: AppText("core.theRunWasInterruptedWhenThe", "A execução foi interrompida quando o app fechou. Revise e envie novamente se necessário.")))
            }
            if let sequence = s.commandSequence, sequence.state == .running {
                s.status = .paused
                s.runStartedAt = nil
                s.commandSequence?.state = .interrupted
                if sequence.isSingle { s.commandSequence = nil } else { s.messages.append(Message(notice: SessionsController.interruption(sequence, nil))) }
            }
            s.settleInterruptedDeliveries()
            s.refinement?.interrupt()
            s.closeUserCommands()
            // Sessões antigas podem ter guardado subagentes que nunca informaram o fim.
            s.closeRunningSubagents(runID: nil, status: .paused)
            return s
        }
        return copy
    }
}
