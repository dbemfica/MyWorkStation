import SwiftUI
import Observation
import Domain
import Application
import Adapters

/// Opções de execução lidas no ponto de entrada.
struct LaunchOptions {
    var uiTesting = false
    var simulated = false
    var storeDirectory: URL?
    /// Armazenamento simulado dos testes; sem ele, o estado vai para o arquivo local.
    var store: (any PersistencePort)?
    /// Repositório Git simulado dos testes de interface.
    var git: (any LocalGitPort)?
    /// Azure DevOps simulado, só para os testes que o usam.
    var simulatedAzure = false
    /// Agentes sintéticos dos testes, além do simulado.
    var agents: [any WorkstationConnector] = []
    /// Estado fixo das janelas. Nos testes de interface elas ficam fora da tela, mas valem como em foco.
    var windowActivity: WindowActivity?
    /// Idiomas e região simulados. Sem eles, testes e armazenamento simulado usam português do Brasil.
    var system: SystemLanguage?

    static func current() -> LaunchOptions {
        let args = ProcessInfo.processInfo.arguments
        var options = LaunchOptions()
        options.uiTesting = args.contains("-uiTesting")
        options.simulated = args.contains("-simulated") || options.uiTesting
        if options.uiTesting {
            options.storeDirectory = FileManager.default.temporaryDirectory
                .appendingPathComponent("mw-uitest-\(ProcessInfo.processInfo.processIdentifier)")
        }
        return options
    }
}

/// Estado de apresentação e coordenação do app. Views acionam casos de uso por aqui.
@MainActor
@Observable
final class AppModel {
    let connectors: ConnectorsController
    let sessions: SessionsController
    /// Contas de cada agente.
    let accounts: AgentAccountsController
    @ObservationIgnored var accountWatch: Task<Void, Never>?
    let composition: AppComposition
    var git: GitController { composition.git }
    var preferences: Preferences
    /// Idioma em uso na interface.
    let language: InterfaceLocalizer
    var pendingParallel: ParallelConfirmation?
    private(set) var toastMessage: UIText?
    /// Aviso à vista, no idioma atual da interface.
    var toast: String? { toastMessage.map(text) }
    private(set) var toastTone = Tone.good
    var recoveryWarning: AppText?
    var isModelPickerPresented = false
    /// Lista de rascunhos guardados (⌘S com o compositor vazio).
    var isStashPresented = false
    var inboxFilter: InboxFilter = .all
    /// Seção aberta em Configurações, lembrada até o app fechar.
    var settingsSection = SettingsSection.connectors
    var focusComposerToken = 0
    /// Busca e filtros da lista de sessões.
    var sessionFilter = SessionFilter()
    @ObservationIgnored private var notifier: SessionNotifier?
    @ObservationIgnored private var snoozeTask: Task<Void, Never>?
    var conversationActions: ConversationActions
    let dictation: DictationController
    let tools: ToolsController
    let operations = OperationsController()
    /// Atualização do app, só a pedido.
    let updates: AppUpdateController
    /// Arquivos, mudanças e Git da sessão (Fase 5).
    let workspace: SessionWorkspaceController
    let images: ImageAttachmentStore
    /// Repositório, issues e pull requests abertos na área do GitHub.
    let gitHub: RepositoryWorkController
    /// Painel direito por sessão, terminais e capturas (Fase 6).
    let panels = SidePanelController()
    let terminals: TerminalsController
    /// Quanto cada janela está à vista; decide o ritmo da interface.
    @ObservationIgnored let windows: WindowActivityMonitor
    /// Comandos digitados com `!` no compositor.
    let shellCommands: ShellCommandsController
    /// Arquivos do menu `@`.
    let projectFiles: ProjectFilesController
    /// Issues e pull requests do menu `#`.
    let references: ReferencesController
    let azureReferences: ReferencesController
    /// Documentos gerados pelo agente, mostrados ao fim do turno.
    @ObservationIgnored var generatedFiles: GeneratedFilesStore
    /// Abertura de arquivos locais não-imagem clicados em links da conversa.
    @ObservationIgnored var openLocalFile: (URL) -> Bool
    let capture: CaptureController
    @ObservationIgnored private(set) lazy var mirrors = DeviceMirrorStore { [capture] in try await capture.screenshot($0) }
    @ObservationIgnored let browsers = BrowserStore()
    /// Sessão aguardando a confirmação de exclusão.
    var sessionToDelete: AgentSession?
    /// Sessão aguardando a confirmação de sair do refinamento.
    var refinementToCancel: SessionID?
    /// Folha aberta para gravar a especificação no card.
    var refinementPublisher: RefinementPublisher?
    /// Gravações sem resposta, por card, até a conferência no serviço.
    @ObservationIgnored var uncertainPublications: [String: UncertainPublication] = [:]
    /// Folha aberta para a sessão selecionada: mudanças, commit, PR ou nova sessão em worktree.
    var workspaceSheet: WorkspaceSheet?
    /// Imagem da conversa aberta em tamanho maior.
    var imagePreview: ImagePreview?
    var inboxEntries: [InboxEntry] = []
    var inboxErrors: [ConnectorID: UIText] = [:]
    var isLoadingInbox = false
    /// Incrementado após operações para que as telas de trabalho recarreguem.
    var workRefreshToken = 0
    /// Aba aberta na área do Azure DevOps.
    var azureArea = AzureArea.boards
    /// Item aberto nos detalhes do Azure Boards.
    var openWorkItem: OpenWorkItem?
    /// Rascunhos de respostas do Teams por conversa/thread, preservados ao navegar e após falhas.
    var messageDrafts: [String: String] = [:]

    @ObservationIgnored private(set) lazy var saver = StateSaver(
        store: store, prepare: { [weak self] in self?.sessions.absorbStreams() }, capture: { [weak self] in self?.persistedState() })
    /// Dados do Dashboard, guardados num arquivo próprio.
    @ObservationIgnored private(set) lazy var dashboard = makeDashboard()
    @ObservationIgnored let dashboardFolder: URL
    @ObservationIgnored private let store: any PersistencePort
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    /// A mensagem inteira: a tela mostra a resposta em andamento com atraso, em blocos. Só em ações, nunca no `body`.
    private func fullMessage(_ shown: Message, in session: SessionID) -> Message {
        sessions.currentSession(session)?.messages.last { $0.id == shown.id } ?? shown
    }

    func copyMessage(_ shown: Message, in session: SessionID) {
        showToast(conversationActions.copy(fullMessage(shown, in: session)))
    }

    func toggleSpeech(_ shown: Message, in session: SessionID) {
        if let feedback = conversationActions.toggleSpeech(fullMessage(shown, in: session)) { showToast(feedback) }
    }

    init(options: LaunchOptions = .current()) {
        ScrollerPreference.useOverlay()
        let store: any PersistencePort = options.store ?? options.storeDirectory.map { JSONStateStore(directory: $0) } ?? JSONStateStore.applicationSupport()
        self.store = store
        // Com armazenamento simulado, o Dashboard também não pode usar a pasta real.
        self.dashboardFolder = options.storeDirectory ?? (options.uiTesting || options.store != nil
            ? FileManager.default.temporaryDirectory.appendingPathComponent("mw-dashboard-\(UUID().uuidString)")
            : JSONStateStore.applicationSupport().directory)
        self.conversationActions = .make(simulated: options.simulated || options.uiTesting)

        var restored: PersistedState?
        var warning: AppText?
        switch store.load() {
        case .empty: break
        case .loaded(let state): restored = state.preparedForRestore()
        case .recovered(let message, _): warning = message
        }
        var prefs = restored?.preferences ?? Preferences()
        if options.simulated { prefs.showSimulatedConnectors = true }
        self.preferences = prefs
        let isTest = options.uiTesting || options.store != nil
        self.language = InterfaceLocalizer(choice: prefs.interfaceLanguage,
                                           system: options.system ?? (isTest ? SimulatedSystemLanguage() : SystemLanguage()))
        self.recoveryWarning = warning

        let composition = AppComposition(preferences: prefs, uiTesting: options.uiTesting, git: options.git, simulatedAzure: options.simulatedAzure,
                                         agents: options.agents, loginNotice: { [language] in UIText(AppText.terminalLoginFinished).resolved(in: language.locale) })
        self.composition = composition
        self.windows = WindowActivityMonitor(fixed: options.windowActivity ?? (options.uiTesting ? .focused : nil))
        self.updates = AppUpdateController(port: composition.updater)
        self.gitHub = Self.makeGitHub(composition: composition, repository: prefs.gitHubRepository)
        let connectors = ConnectorsController(registry: composition.registry,
                                              enabled: Set(prefs.enabledConnectors.map(ConnectorID.init)))
        self.connectors = connectors
        self.sessions = SessionsController(runtimeResolver: { [weak connectors] id in
            guard let connectors, connectors.isEnabled(id), connectors.states[id]?.isEstablished == true else { return nil }
            return composition.runtime(for: id)
        })
        let sessions = self.sessions
        let accounts = AgentAccountsController(connectors: connectors, book: prefs.agentAccounts,
                                               root: dashboardFolder.appendingPathComponent("Contas").path)
        self.accounts = accounts
        sessions.accounts = accounts
        let speech: any SpeechRecognitionPort = options.uiTesting ? SimulatedSpeechRecognizer() : AppleSpeechRecognizer()
        self.dictation = DictationController(speech: speech) { [weak sessions] id, text in
            guard let sessions, let current = sessions.session(id)?.draft else { return }
            let separator = current.isEmpty || current.hasSuffix(" ") || current.hasSuffix("\n") ? "" : " "
            sessions.updateDraft(id, current + separator + text)
        }
        sessions.restore(sessions: restored?.sessions ?? [], selected: restored?.selectedSessionID,
                         favorites: prefs.favoriteModels, projects: restored?.projects ?? [])
        // Pontos de restauração e Git da sessão; nos testes de interface, só simulados (nenhum repositório é tocado).
        let support = options.uiTesting
            ? FileManager.default.temporaryDirectory.appendingPathComponent("mw-ui-workspace-\(ProcessInfo.processInfo.processIdentifier)")
            : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MyWorkstation")
        let simulated = SimulatedWorkspace()
        let checkpoints: any WorkspaceCheckpointPort = options.uiTesting ? simulated : GitCheckpoints()
        let sessionGit: any SessionGitPort = options.uiTesting ? simulated : LocalGit()
        sessions.checkpointPort = checkpoints
        self.images = ImageAttachmentStore(folder: support.appendingPathComponent("Anexos"))
        let images = self.images
        // Nos testes de interface, terminal, janelas e dispositivos são simulados: nenhum shell nem tela real.
        self.terminals = TerminalsController(port: options.uiTesting ? SimulatedTerminal() : PseudoTerminal(),
                                             shell: TerminalsController.userShell())
        self.shellCommands = ShellCommandsController(sessions: sessions,
                                                     port: options.uiTesting ? SimulatedShellCommand() : LocalShellCommand(),
                                                     shell: TerminalsController.userShell())
        self.projectFiles = ProjectFilesController(port: options.uiTesting ? SimulatedProjectFiles() : LocalProjectFiles())
        self.generatedFiles = GeneratedFilesStore(locator: options.uiTesting ? SimulatedGeneratedFiles() : GeneratedFileLocator())
        self.openLocalFile = options.uiTesting ? { _ in true } : { NSWorkspace.shared.open($0) }
        self.capture = CaptureController(
            sessions: sessions,
            windows: options.uiTesting ? SimulatedWindowCapture() : ScreenWindowCapture(),
            devices: options.uiTesting ? SimulatedDevices() : LocalDevices(),
            importImage: { data, name in try images.importImageData(data, name: name) })
        panels.restore(prefs.sidePanels)
        let operations = self.operations
        self.workspace = SessionWorkspaceController(
            sessions: sessions, git: sessionGit, checkpoints: checkpoints, operations: operations,
            worktreeFolder: support.appendingPathComponent("Worktrees").path,
            pullRequests: { [weak connectors] kind in
                let id = kind == .github ? ConnectorID("github") : ConnectorID("azure-devops")
                guard let connectors, connectors.isEnabled(id), connectors.states[id]?.isEstablished == true,
                      let port = composition.port(id, (any PullRequestsPort).self) else { return nil }
                return (id, port)
            },
            account: { [weak connectors] id in connectors?.states[id]?.details?.account })
        let workspace = self.workspace
        self.references = Self.makeReferences(composition: composition, connectors: connectors, workspace: workspace, gitHub: gitHub)
        self.azureReferences = Self.makeAzureReferences(composition: composition, connectors: connectors)
        composition.git.isCheckoutBusy = { [weak workspace] root in workspace?.isCheckoutBusy(root) ?? false }
        composition.git.isUsedBySession = { [weak workspace] folder in workspace?.isUsedBySession(folder) ?? false }
        // Testes de interface usam uma pasta pessoal temporária e vazia: nada das CLIs reais é lido.
        let toolsHome = options.uiTesting
            ? FileManager.default.temporaryDirectory.appendingPathComponent("mw-ui-home-\(UUID().uuidString)")
            : FileManager.default.homeDirectoryForCurrentUser
        self.tools = ToolsController(tools: LocalToolsSource(home: toolsHome))
        tools.hiddenSkills = Set(prefs.hiddenSkills)
        syncSessionPreferences()

        releaseOrphanPanels()
        sessions.stash = restored?.draftStash ?? DraftStash()
        sessions.onChange = { [weak self] in self?.scheduleSave() }
        sessions.onStreamInput = { [weak self] in self?.scheduleSave() }
        windows.onChange = { [weak self] activity, threads in
            guard let self else { return }
            self.sessions.setActivity(activity, threads: threads)
            self.shellCommands.setActivity(activity)
            self.terminals.setActivity(activity)
        }
        for connector in composition.registry.connectors {
            if let runtime = connector.port((any AgentRuntimePort).self) { sessions.observe(runtime) }
        }
        connectAccounts(uiTesting: options.uiTesting || options.store != nil)
        sessions.onRemoved = { [weak self] removed in self?.releasePanels(of: removed) }
        composition.git.onNotice = { [weak self] in self?.showToast(UIText($0), tone: $1) }
        saver.onFailure = { [weak self] in self?.showToast(UIText(.appCouldntSaveTheLocalData)) }
        sessions.commitState = { [weak self] in await self?.saver.commit() ?? false }
        sessions.agentName = { [weak self] in self?.agentShortName($0) }
        panels.onChange = { [weak self] in
            guard let self else { return }
            self.preferences.sidePanels = self.panels.persisted
            self.scheduleSave()
        }
        sessions.onStashChange = { [weak self] in self?.scheduleSave() }
        // Testes de interface não pedem permissão de notificação ao sistema.
        if !options.uiTesting {
            notifier = SessionNotifier(text: { [weak self] in self?.text($0) ?? "" }, onOpen: { [weak self] id in self?.openSession(id) })
        }
        sessions.onNotice = { [weak self] notice in self?.deliver(notice) }
        connectRefinement()
        sessions.onCommandUI = { [weak self] id, action in
            switch action {
            case .openModelPicker: self?.isModelPickerPresented = true
            case .confirmRefinementCancel: self?.refinementToCancel = id
            }
        }
        tools.onChange = { [weak self] in
            guard let self else { return }
            self.preferences.hiddenSkills = self.tools.hiddenSkills.sorted()
            self.scheduleSave()
        }
        connectors.onEnabledChange = { [weak self] enabled in
            self?.preferences.enabledConnectors = enabled.map(\.rawValue).sorted()
            self?.scheduleSave()
        }
        gitHub.onSelect = { [weak self] repository in self?.updatePreferences { $0.gitHubRepository = repository } }
        connectors.onStateChange = { [weak self] id, state in
            guard let self else { return }
            if id == Self.gitHubID { self.gitHubStateChanged(state) }
            if id == Self.azureID { self.azureStateChanged(state) }
            self.dashboard.connectionChanged(id, state)
            self.accounts.noteMainState(id, state)
            if self.composition.runtime(for: id) != nil { Task { await self.reloadCatalog() } }
            if self.composition.port(id, (any InboxSourcePort).self) != nil { Task { await self.refreshInbox() } }
        }
    }

    // MARK: Ciclo de vida

    func start() async {
        await composition.applyConfiguration(preferences)
        await connectors.refreshAll()
        await accounts.refreshAll()
        await reloadCatalog()
        if sessions.sessions.isEmpty { sessions.createSession() }
        startSnoozeWatch()
        await refreshTools()
    }

    // MARK: Organização das sessões

    func openSession(_ id: SessionID) {
        guard sessions.session(id) != nil else { return }
        sessions.unsnooze(id)
        sessions.selectedSessionID = id
        connectors.navigate(to: .agents)
        scheduleSave()
    }

    /// Avisa pelo sistema só quando a sessão não está à vista.
    private func deliver(_ notice: SessionNotice) {
        let visible = NSApp.isActive && connectors.destination == .agents && sessions.selectedSessionID == notice.sessionID
        guard !visible else { return }
        notifier?.post(notice)
    }

    /// Devolve as sessões adiadas no horário, conferindo a cada 30 segundos.
    private func startSnoozeWatch() {
        snoozeTask?.cancel()
        snoozeTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.sessions.wakeSnoozed()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    /// Opções de adiamento: daqui a uma hora, amanhã às 9h e na próxima segunda às 9h.
    func snoozeOptions(from now: Date = Date()) -> [(label: UIText, date: Date)] {
        let calendar = Calendar.current
        var options: [(UIText, Date)] = [(UIText(.appFor1Hour), now.addingTimeInterval(3600))]
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           let nine = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) {
            options.append((UIText(.appUntilTomorrow900), nine))
        }
        if let monday = calendar.nextDate(after: now, matching: DateComponents(hour: 9, weekday: 2), matchingPolicy: .nextTime) {
            options.append((UIText(.appUntilMonday900), monday))
        }
        return options
    }

    /// Relê skills e servidores MCP dos agentes (pasta da sessão selecionada para os de projeto).
    func refreshTools() async {
        let refs = agentDescriptors.flatMap { accounts.accounts(of: $0.id) }.map { (ref: $0.ref, folder: $0.folder) }
        await tools.refresh(accounts: refs, workingDirectory: sessions.selectedSession?.workingDirectory)
    }

    /// ⌘S: guarda o rascunho; com o compositor vazio, abre a lista de rascunhos guardados.
    func stashOrShowDrafts() {
        guard let id = sessions.selectedSessionID else { return }
        if sessions.stashDraft(id) {
            showToast(UIText(.appDraftSavedSWithAnEmpty))
        } else {
            isStashPresented = true
        }
    }

    /// Reinicia a sessão do agente selecionada (paleta e menu Sessão).
    func restartAgentSession() {
        guard let id = sessions.selectedSessionID else { return }
        if sessions.restartAgentSession(id) {
            showToast(UIText(.appTheNextTurnReopensTheAgent))
        }
    }

    /// Conectar vários agentes recarrega em paralelo, e uma CLI lenta pode terminar por último com uma lista antiga.
    @ObservationIgnored private var catalogLoads = LoadOrder()

    func reloadCatalog() async {
        let load = catalogLoads.begin()
        var notes: [ConnectorID: AppText] = [:]
        for descriptor in visibleConnectors where descriptor.kind == .agent {
            let state = connectors.states[descriptor.id] ?? .checking
            if !(connectors.isEnabled(descriptor.id) && state.isEstablished) {
                notes[descriptor.id] = state.guidance ?? AppText("app.connectDisplayNameInSettingsToSee", "Conecte \(descriptor.displayName) em Configurações para ver os modelos da sua conta.", descriptor.displayName)
            }
        }
        let result = await AgentCatalog().load(accounts: accounts.runtimes(only: Set(agentDescriptors.map(\.id))), unavailable: notes)
        guard catalogLoads.accepts(load) else { return }
        sessions.publish(result)
        // Sessões sem modelo válido recebem o padrão disponível, sem mudar execuções em andamento.
        // A conversa nunca muda de agente nem de conta por isso.
        sessions.replaceMissingModels()
    }

    // MARK: Conectores visíveis

    var visibleConnectors: [ConnectorDescriptor] {
        connectors.descriptors.filter { !$0.isSimulated || preferences.showSimulatedConnectors }
    }

    var agentDescriptors: [ConnectorDescriptor] { visibleConnectors.filter { $0.kind == .agent } }

    func displayName(_ id: ConnectorID) -> String {
        connectors.descriptors.first { $0.id == id }?.displayName ?? id.rawValue
    }

    /// Problema de conexão do agente da sessão, para o status do card.
    func sessionConnection(for session: AgentSession) -> SessionBadgeConnection? {
        switch accounts.state(session.selection.account) {
        case .checking: .connecting
        case .offline: .offline
        default: nil
        }
    }

    /// Nome curto do agente nas sessões ("Codex", "Claude Code").
    func agentShortName(_ id: ConnectorID) -> String {
        let name = displayName(id)
        return name.components(separatedBy: " (").first ?? name
    }

    /// Não lidos por destino (Entrada e áreas contribuídas).
    func unreadCount(for destination: Destination) -> Int {
        switch destination {
        case .git: git.count
        case .inbox: inboxEntries.filter(\.isUnread).count
        case .contributed(let connector, let contribution):
            // Um único selo por conector, na primeira entrada que ele contribui.
            model_firstContribution(connector) == contribution ? InboxAggregator.unreadCount(inboxEntries, source: connector) : 0
        default: 0
        }
    }

    private func model_firstContribution(_ connector: ConnectorID) -> String? {
        connectors.railItems.first { $0.connectorID == connector }?.id
    }

    // MARK: Entrada

    var filteredInbox: [InboxEntry] {
        switch inboxFilter {
        case .all: inboxEntries
        case .unread: InboxAggregator.filter(inboxEntries, .unread)
        case .assignments: InboxAggregator.filter(inboxEntries, .assignments)
        case .mentions: InboxAggregator.filter(inboxEntries, .mentions)
        case .reviews: inboxEntries.filter { $0.item.kind == .reviewRequest }
        }
    }

    /// Conectores habilitados e conectados que oferecem uma porta.
    func activePorts<P>(_ type: P.Type) -> [(ConnectorID, P)] {
        visibleConnectors.compactMap { d in
            guard connectors.isEnabled(d.id), connectors.states[d.id]?.isEstablished == true,
                  let port = composition.port(d.id, type) else { return nil }
            return (d.id, port)
        }
    }

    func refreshInbox() async {
        isLoadingInbox = true
        defer { isLoadingInbox = false }
        var sources: [[InboxItem]] = []
        var errors: [ConnectorID: UIText] = [:]
        for (id, port) in activePorts((any InboxSourcePort).self) {
            do { sources.append(try await port.inboxItems()) }
            catch {
                errors[id] = UIText(.appDisplayNameCouldntUpdateShowingTheLast(displayName: displayName(id)))
                sources.append(inboxEntries.filter { $0.item.source == id }.map(\.item))
            }
        }
        inboxErrors = errors
        inboxEntries = InboxAggregator.merge(sources, read: Set(preferences.readInboxItems))
    }

    func markRead(_ ids: [String]) {
        updatePreferences { prefs in
            var set = Set(prefs.readInboxItems)
            set.formUnion(ids)
            prefs.readInboxItems = Array(set).sorted()
        }
        inboxEntries = inboxEntries.map { InboxEntry(item: $0.item, isUnread: $0.isUnread && !ids.contains($0.id)) }
    }

    private func mentionIDs(in conversation: String) -> [String] {
        inboxEntries.filter { $0.isUnread && $0.item.kind == .mention && $0.id.hasPrefix("teams:mention:\(conversation):") }.map(\.id)
    }

    func unreadMention(in conversation: String) -> Bool { !mentionIDs(in: conversation).isEmpty }

    /// Abrir a conversa marca as menções dela como lidas.
    func markMentionsRead(in conversation: String) {
        let ids = mentionIDs(in: conversation)
        if !ids.isEmpty { markRead(ids) }
    }

    func runConfirmed() async {
        await operations.confirm()
        if let message = operations.lastMessage { showToast(message); operations.clearMessage() }
        dashboard.expirePlans()
        await refreshInbox()
        workRefreshToken += 1
    }

    func account(_ id: ConnectorID) -> String? { connectors.states[id]?.details?.account }

    // MARK: Preferências

    func updatePreferences(_ body: (inout Preferences) -> Void) {
        body(&preferences)
        syncSessionPreferences()
        scheduleSave()
    }

    /// Preferências que os casos de uso de sessão leem.
    private func syncSessionPreferences() {
        sessions.defaultPermissionMode = preferences.defaultPermissionMode
        sessions.sendWhileRunning = preferences.sendWhileRunning
        sessions.customCommands = preferences.customCommands
        sessions.hidesActivity = preferences.hideToolCalls
        sessions.promptSuggestionsEnabled = preferences.promptSuggestions
        workspace.generateSessionTitles = preferences.generateSessionTitles
        workspace.auxiliarySelection = preferences.auxiliarySelection
    }

    func setConnectorSetting(_ id: ConnectorID, key: String, value: String) async {
        await applyConnectorConfiguration(id, [key: value])
    }

    /// Grava os campos alterados de um conector. Os comuns vão para as preferências; os secretos, só para o
    /// armazenamento do conector e depois dos demais, porque dependem deles (o PAT é vinculado à organização).
    /// Segredo vazio mantém o que já está salvo. Devolve `false`, com aviso, se um segredo não pôde ser salvo.
    @discardableResult
    func applyConnectorConfiguration(_ id: ConnectorID, _ values: [String: String]) async -> Bool {
        let secretKeys = Set((composition.configurable(id)?.configurationFields ?? []).filter { $0.kind == .secret }.map(\.key))
        var settings = preferences.connectorSettings[id.rawValue] ?? [:]
        for (key, value) in values where !secretKeys.contains(key) {
            settings[key] = value.trimmingCharacters(in: .whitespaces).isEmpty ? nil : value
        }
        preferences.connectorSettings[id.rawValue] = settings
        scheduleSave()
        await composition.applyConfiguration(preferences, only: id)
        await accounts.applyConfiguration(to: id)
        var saved = true
        if let store = composition.port(id, (any ConnectorSecretsConfigurable).self) {
            for (key, value) in values where secretKeys.contains(key) && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                do { try await store.setSecret(value, for: key) } catch {
                    saved = false
                    showToast(WorkErrorText.describe(error), tone: .error)
                }
            }
        }
        await connectors.refresh(id)
        return saved
    }

    // MARK: Avisos

    @_disfavoredOverload func showToast(_ message: AppText, tone: Tone = .good) { showToast(UIText(message), tone: tone) }

    func showToast(_ message: UIText, tone: Tone = .good) {
        toastMessage = message
        toastTone = tone
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Tokens.Motion.toastStandard))
            if !Task.isCancelled { self?.toastMessage = nil }
        }
    }

    // MARK: Persistência

    func scheduleSave() { saver.markDirty() }

    /// Retrato do estado para gravar. As preferências derivadas das sessões entram só na cópia: mudar as da
    /// memória a cada gravação refaria as telas que as leem.
    private func persistedState() -> PersistedState {
        var preferences = preferences
        preferences.favoriteModels = sessions.favorites
        preferences.lastSelection = sessions.selectedSession?.selection
        var state = PersistedState(sessions: sessions.sessions, selectedSessionID: sessions.selectedSessionID,
                                   preferences: preferences, projects: sessions.projects)
        state.draftStash = sessions.stash
        return state
    }

    enum QuitChoice { case retry, quitWithoutSaving, cancel }

    /// Conclui a gravação antes de encerrar. Se ela falhar também na segunda tentativa, `ask` decide.
    /// Devolve `false` quando o app deve continuar aberto.
    func prepareToQuit(ask: () -> QuitChoice) async -> Bool {
        while await !saver.drain() {
            switch ask() {
            case .retry: continue
            case .quitWithoutSaving:
                await shellCommands.stopAll()
                return true
            case .cancel: return false
            }
        }
        await shellCommands.stopAll()
        return true
    }

    // MARK: Painel direito

    /// Sessões apagadas: fecha os painéis e abas que apontam para elas e encerra o terminal.
    private func releasePanels(of removed: Set<SessionID>) {
        shellCommands.sessionsRemoved(removed)
        for id in removed {
            panels.sessionRemoved(id)
            browsers.remove(id)
            Task { await terminals.sessionRemoved(id) }
        }
    }

    /// Na abertura: o arquivo pode guardar painéis de sessões que não existem mais.
    private func releaseOrphanPanels() {
        let existing = Set(sessions.sessions.map(\.id))
        var orphans = Set(panels.states.keys)
        for state in panels.states.values {
            for case .session(let other) in state.tabs { orphans.insert(other) }
        }
        releasePanels(of: orphans.subtracting(existing))
    }

    // MARK: Ações de sessão

    /// Pede ajustes ao plano proposto: ele segue à espera de decisão enquanto o usuário escreve o que mudar.
    func continuePlanning(_ id: SessionID) {
        guard sessions.setPlanning(id, true) else { return }
        focusComposerToken += 1
    }

    /// Volta a conversa para antes da mensagem e devolve o texto ao compositor; se pedido, reverte também os arquivos.
    /// Primeiro a conversa (a nota sobre os arquivos fica depois do ponto rebobinado), depois os arquivos.
    @discardableResult
    func editMessage(_ messageID: UUID, in id: SessionID, revertingFiles: Bool) async -> Bool {
        guard sessions.editFromMessage(id, messageID: messageID) else { return false }
        focusComposerToken += 1
        guard revertingFiles else { return true }
        do { try await workspace.revertFiles(id, toBefore: messageID) }
        catch { showToast(WorkspaceErrorText.describe(error)) }
        return true
    }

    /// Exclui a sessão que aguarda confirmação. Sem confirmação pendente, não faz nada.
    func deleteConfirmedSession() {
        guard let session = sessionToDelete else { return }
        sessionToDelete = nil
        sessions.deleteSession(session.id)
    }

    /// Troca o modo de permissão da sessão para o próximo aceito pelo agente (⌘ + Shift + A).
    func cyclePermissionMode() {
        guard let id = sessions.selectedSessionID, let mode = sessions.cyclePermissionMode(id) else { return }
        showToast(UIText { [label = mode.label] text in .appPermissionsChanged(mode: text(UIText(label))) })
    }

    /// Pergunta em que projeto a sessão nova vai trabalhar.
    func requestNewSession() { workspaceSheet = .newSession }

    /// Cria o projeto do formulário; incompleto, não faz nada.
    func createProject(_ draft: ProjectDraft) -> Bool {
        guard draft.isComplete, let folder = draft.folder else { return false }
        let project = sessions.createProject(directory: folder, name: draft.name, color: draft.color)
        showToast(UIText(.appProjectNameCreated(name: project.name)))
        return true
    }

    /// Salva a edição do projeto. O filtro da lista e a tela de Git que apontavam para ele acompanham o nome e a pasta.
    func updateProject(_ id: ProjectID, with draft: ProjectDraft) -> SessionsController.ProjectUpdate {
        guard let old = sessions.projects.first(where: { $0.id == id }) else { return .invalid }
        let result = sessions.updateProject(id, with: draft)
        guard result == .saved, let new = sessions.projects.first(where: { $0.id == id }) else { return result }
        // Outro projeto pode ter o mesmo nome; nesse caso o filtro ainda encontra sessões e fica como está.
        if sessionFilter.project == old.name, !sessions.infos.contains(where: { $0.project == old.name }) {
            sessionFilter.project = new.name
        }
        showToast(UIText(.appProjectNameUpdated(name: new.name)))
        if old.workingDirectory != new.workingDirectory, git.projectDirectory == old.workingDirectory {
            // O Git pode demorar a ler a pasta nova; salvar não espera por ele.
            Task { await git.selectProject(new.workingDirectory) }
        }
        return result
    }

    func newSession(in projectID: ProjectID? = nil) {
        if let projectID {
            guard sessions.createSession(in: projectID) != nil else { return }
        } else {
            sessions.createSession()
        }
        connectors.navigate(to: .agents)
        focusComposerToken += 1
    }

    /// O rascunho pode ser enviado ao agente ou, com `!`, rodar no terminal.
    func canSubmitDraft(_ id: SessionID) -> Bool {
        if case .shell(let canRun) = sessions.projection(id)?.draftMode { return canRun }
        return sessions.canSubmit(id)
    }

    func attachCommand(_ activity: String, to id: SessionID) {
        shellCommands.attach(activity, to: id)
        focusComposerToken += 1
    }

    /// Envia o rascunho; com o agente trabalhando, põe na fila ou orienta (`alternate` faz o oposto da preferência).
    func send(alternate: Bool = false) {
        guard let id = sessions.selectedSessionID else { return }
        guard !dictation.isListening(id) else { return }
        // Só o compositor desvia para o terminal: ele mostra o modo antes de o comando rodar.
        if sessions.projection(id)?.draftMode.isShell == true {
            if shellCommands.runDraft(id) { focusComposerToken += 1 }
            return
        }
        if sessions.submit(id, alternate: alternate) {
            dictation.dismiss()
            focusComposerToken += 1
        }
    }
}

enum InboxFilter: String, CaseIterable, Hashable {
    case all, unread, assignments, mentions, reviews
    var label: UIText {
        switch self {
        case .all: UIText(.appAll)
        case .unread: UIText(.appUnread)
        case .assignments: UIText(.appAssignments)
        case .mentions: UIText(.appMentions)
        case .reviews: UIText(.appReviews)
        }
    }
}
