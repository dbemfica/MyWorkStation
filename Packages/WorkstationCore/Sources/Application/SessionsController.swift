import Foundation
import Observation
import Domain

/// Casos de uso das sessões de agente: criação, rascunho, contexto, seleção de modelo,
/// envio, streaming, aprovações, cancelamento e subagentes.
/// Cada execução fica vinculada à sessão e à seleção com que foi iniciada.
@MainActor
@Observable
public final class SessionsController {
    /// Sessões completas, a autoridade do que é salvo. Muda a cada tecla e a cada trecho: as telas leem
    /// `sessionIDs`, `projection(_:)` e `infos`, que só mudam com o que cada uma mostra.
    public private(set) var sessions: [AgentSession] = []
    /// Sessões existentes, na ordem guardada.
    public private(set) var sessionIDs: [SessionID] = []
    @ObservationIgnored private var projections: [SessionID: SessionProjection] = [:]
    /// Cresce quando a sessão alterada por último passa a ser outra: a ordem por data pode ter mudado.
    public private(set) var orderRevision = 0
    @ObservationIgnored private var lastTouched: SessionID?
    @ObservationIgnored var searchIndex = SessionSearchIndex()
    /// Cresce quando pode ter mudado o texto de alguma conversa; rascunho e saída de comando ficam de fora.
    private var searchRevision = 0
    @ObservationIgnored var knownUsageReport: (sources: [UsageReport.Source], calendar: Calendar, single: Set<ConnectorID>, reports: [UsageReport.Filter: UsageReport])?
    /// Relatórios de uso calculados de fato; usado pelos testes.
    @ObservationIgnored var usageReportBuilds = 0
    /// Preferência de esconder as ações na conversa.
    public var hidesActivity = false {
        didSet {
            guard hidesActivity != oldValue else { return }
            for projection in projections.values { projection.setHidesActivity(hidesActivity) }
        }
    }
    public private(set) var projects: [LocalProject] = []
    public var selectedSessionID: SessionID? {
        didSet {
            // Abrir ou deixar a sessão conta como visita; assim "Concluído" não aparece para o que se viu terminar.
            markVisited(oldValue)
            markVisited(selectedSessionID)
        }
    }
    /// Catálogo de modelos realmente disponíveis, por provedor conectado.
    public var catalog: [ModelDescriptor] = []
    /// Provedores cujo catálogo falhou ou que não estão conectados, com explicação.
    public var providerNotes: [ConnectorID: AppText] = [:]
    /// Contas cuja lista de modelos não pôde ser lida.
    private var accountNotes: [AgentAccountRef: AppText] = [:]

    public func publish(_ result: AgentCatalog.Result) {
        catalog = result.models
        providerNotes = result.notes
        accountNotes = result.accountNotes
    }

    /// Por que a lista de modelos de uma conta está vazia. O motivo do agente é o do perfil padrão, e não vale para as outras contas.
    public func catalogNote(_ ref: AgentAccountRef) -> AppText? {
        accountNotes[ref] ?? (ref.isMain ? providerNotes[ref.providerID] : nil)
    }
    public private(set) var favorites: [String] = []
    /// Limites de uso da assinatura por provedor, com o horário da leitura.
    /// Cota e tokens de cada conta. Leia por `usage(of:)`.
    var accountUsage: [AgentAccountRef: AccountUsage] = [:]
    /// Número da leitura mais nova de cada conta: resposta de uma anterior é descartada.
    @ObservationIgnored var usageReadings: [AgentAccountRef: Int] = [:]
    public var defaultProject = SessionsController.noProject
    /// Nome salvo nas sessões sem projeto.
    public nonisolated static let noProject = "Sem projeto"
    /// Modo de permissão das sessões novas (Configurações).
    public var defaultPermissionMode: PermissionMode = .supervised
    /// O que Enviar faz com o agente trabalhando; ⌘ + Enter faz o oposto.
    public var sendWhileRunning: SendWhileRunning = .queue

    /// Contas dos agentes. Sem elas (testes de uma conta só), vale o resolvedor por agente.
    @ObservationIgnored public weak var accounts: (any AgentAccountsSource)?
    @ObservationIgnored private let runtimeResolver: @MainActor (ConnectorID) -> (any AgentRuntimePort)?
    @ObservationIgnored private var runTasks: [SessionID: Task<Void, Never>] = [:] {
        didSet { for (id, projection) in projections { projection.setRunning(runTasks[id] != nil) } }
    }
    @ObservationIgnored public var onChange: (() -> Void)?
    /// Sessões que deixaram de existir (exclusão ou restauração de outro estado): hora de soltar painel, terminal e navegador.
    @ObservationIgnored public var onRemoved: ((Set<SessionID>) -> Void)?
    /// Comandos do usuário em andamento que saíram da conversa ao rebobinar: hora de encerrar os processos.
    @ObservationIgnored public var onUserCommandsRemoved: (([String]) -> Void)?
    /// Intervalo mínimo entre publicações do que chega em trechos (~30 por segundo).
    /// Vale com uma janela em foco; nos outros estados, vale `RefreshPace`.
    @ObservationIgnored public var streamInterval: Duration = .milliseconds(33)
    /// Relógio dos lotes (virtual nos testes).
    @ObservationIgnored public var pace: any PaceScheduler = SystemPaceScheduler.shared
    /// Estado da janela mais ativa do app.
    @ObservationIgnored public private(set) var activity = WindowActivity.focused
    /// Chegou um trecho que muda a sessão, mesmo que a tela só o receba depois. Quem liga este aviso agenda a gravação
    /// por ele: a publicação do lote deixa de passar por `onChange`, para não parecer uma mudança nova.
    @ObservationIgnored public var onStreamInput: (() -> Void)?
    /// Ritmo da resposta em andamento na tela; a sessão guarda sempre o texto inteiro. Vale para conversas montadas depois.
    @ObservationIgnored public var revealPacing = RevealPacing() {
        didSet { for projection in projections.values { projection.revealPacing = revealPacing } }
    }
    /// Pontos de restauração dos arquivos antes e depois de cada turno (Git); `nil` desliga.
    @ObservationIgnored public var checkpointPort: (any WorkspaceCheckpointPort)?
    @ObservationIgnored private let commandChanges = CommandFileChanges()
    /// Leitura detalhada de cards, por serviço conectado.
    @ObservationIgnored public var refinementCards: @MainActor (ConnectorID) -> (any RefinementCardPort)? = { _ in nil }
    /// Conta conectada em cada serviço de cards; `nil` quando desconectado.
    @ObservationIgnored public var refinementAccount: @MainActor (ConnectorID) -> String? = { _ in nil }
    /// Card lido sem os comentários, à espera da escolha do usuário. Fica só em memória.
    @ObservationIgnored var cardsAwaitingChoice: [SessionID: RefinementCard] = [:]
    /// Última conferência do card antes de aprovar.
    public internal(set) var refinementChecks: [SessionID: RefinementCheck] = [:]
    /// Turnos de refinamentos cancelados: o que ainda chegar deles não pede decisão, e a fila não anda.
    @ObservationIgnored var abandonedRuns: Set<SessionID> = []
    /// Chamado ao fim de cada turno concluído (ex.: gerar o título da sessão).
    @ObservationIgnored public var onTurnCompleted: ((SessionID) -> Void)?
    /// Avisos para o sistema (fim, falha, aprovação, retorno de adiamento).
    @ObservationIgnored public var onNotice: ((SessionNotice) -> Void)?
    /// Quanto esperar o agente retomar depois que as tarefas em segundo plano acabam.
    @ObservationIgnored public var backgroundGrace: Duration = .seconds(10)
    /// Grava o estado já. Um turno que leva histórico só sai depois disso; `nil` nos testes sem gravação.
    @ObservationIgnored public var commitState: (@MainActor () async -> Bool)?
    /// Oculta credenciais no registro das ações que vai a outro agente.
    @ObservationIgnored public var historyRedactor: @Sendable (String) -> String = CredentialRedaction.redact
    /// Nome do agente nos avisos.
    @ObservationIgnored public var agentName: (ConnectorID) -> String? = { _ in nil }
    @ObservationIgnored var deliveries: [SessionID: TurnDelivery] = [:]
    /// Encerramento dos processos em curso por sessão: o turno seguinte espera, para não abrir uma sessão que seria fechada.
    @ObservationIgnored private var closings: [SessionID: Task<Void, Never>] = [:]
    /// Configurações → Comandos. Um envio guarda a própria cópia.
    public var customCommands: [CustomCommand] = []
    /// Gravação antes da primeira etapa ou reinício do agente: a sequência anda sem turno.
    @ObservationIgnored var sequenceGaps: [SessionID: Task<Void, Never>] = [:]
    /// Sequências que a pessoa mandou parar, mesmo que o turno em curso ainda termine bem.
    @ObservationIgnored var sequenceStops: Set<SessionID> = []
    @ObservationIgnored var sequenceBaselines: [SessionID: SequenceBaseline] = [:]
    /// Etapas à espera do fim de um turno que o agente começou sozinho.
    @ObservationIgnored var waitingSteps: Set<SessionID> = []
    /// Sequências que ainda não mandaram nada: se pararem agora, a conversa volta ao que era.
    @ObservationIgnored var sequenceStarts: [SessionID: SequenceStart] = [:]
    /// Turnos que terminaram com uma pergunta em texto ou uma bloqueante sem resposta.
    @ObservationIgnored var openQuestions: Set<SessionID> = []
    /// Turnos aceitos que informaram ter terminado bem.
    @ObservationIgnored private var succeededRuns: Set<SessionID> = []
    /// Relógio usado para adiar e arquivar (simulado nos testes).
    @ObservationIgnored public var now: @MainActor () -> Date = { Date() }

    public init(runtimeResolver: @escaping @MainActor (ConnectorID) -> (any AgentRuntimePort)?) {
        self.runtimeResolver = runtimeResolver
    }

    // MARK: Restauração

    public func restore(sessions: [AgentSession], selected: SessionID?, favorites: [String],
                        projects: [LocalProject] = []) {
        var projects = Self.coloring(projects)
        for index in projects.indices where projects[index].lastUsedAt == nil {
            projects[index].lastUsedAt = projects[index].lastUse(in: sessions)
        }
        self.projects = projects
        let previous = Set(self.sessions.map(\.id))
        let projectsByID = Dictionary(projects.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.sessions = sessions.map { session in
            guard let projectID = session.projectID else { return session }
            var session = session
            if let project = projectsByID[projectID] {
                session.project = project.name
                if session.workingDirectory != project.workingDirectory, !session.bindings.isEmpty {
                    session.forgetProviderSessions()
                    session.pendingHandoff = true
                }
                // Cada pasta pode ter comandos próprios: valem só os que o agente anunciar na nova.
                if session.workingDirectory != project.workingDirectory { session.runtimeInfo?.commands = nil }
                session.workingDirectory = project.workingDirectory
            } else {
                session.projectID = nil
            }
            return session
        }
        syncList(refreshing: nil)
        self.selectedSessionID = selected.flatMap { id in sessions.contains { $0.id == id } ? id : nil } ?? sessions.first?.id
        self.favorites = favorites
        let removed = previous.subtracting(self.sessions.map(\.id))
        if !removed.isEmpty { onRemoved?(removed) }
    }

    // MARK: Consulta

    public func session(_ id: SessionID) -> AgentSession? { sessions.first { $0.id == id } }
    public var selectedSession: AgentSession? { selectedSessionID.flatMap(session) }

    /// Projeção da sessão para as telas; `nil` quando a sessão não existe.
    public func projection(_ id: SessionID) -> SessionProjection? {
        // A leitura registra a tela para quando a sessão entrar ou sair da lista.
        sessionIDs.contains(id) ? projections[id] : nil
    }
    public var selectedProjection: SessionProjection? { selectedSessionID.flatMap(projection) }

    /// Sessão sem o conteúdo pesado (ver `SessionProjection.info`), para telas que mostram título, estado e ajustes.
    public func info(_ id: SessionID) -> AgentSession? { projection(id)?.info }
    public var selectedInfo: AgentSession? { selectedProjection?.info }
    /// Todas as sessões, sem o conteúdo pesado, na ordem guardada.
    public var infos: [AgentSession] { sessionIDs.compactMap { projections[$0]?.info } }

    public func model(for selection: AgentSelection) -> ModelDescriptor? {
        catalog.first { $0.id == selection.modelID && $0.providerID == selection.providerID && ($0.accountID ?? .main) == selection.account.accountID }
    }

    /// Runtime do perfil padrão do agente.
    public func isRuntimeAvailable(_ provider: ConnectorID) -> Bool { runtime(for: provider) != nil }
    public func runtime(for provider: ConnectorID) -> (any AgentRuntimePort)? { runtime(for: AgentAccountRef(provider, .main)) }
    public func isRuntimeAvailable(_ ref: AgentAccountRef) -> Bool { runtime(for: ref) != nil }
    /// A conta está conectada e nada impede um turno, como um login trocado à espera de confirmação.
    public func acceptsTurns(_ ref: AgentAccountRef) -> Bool { isRuntimeAvailable(ref) && accounts?.block(ref) == nil }
    /// Runtime da conta. Uma conta indisponível nunca cai em outra.
    public func runtime(for ref: AgentAccountRef) -> (any AgentRuntimePort)? {
        if let accounts { return accounts.runtime(for: ref) }
        return ref.isMain ? runtimeResolver(ref.providerID) : nil
    }
    /// Há um turno em andamento nesta sessão.
    public func isRunning(_ id: SessionID) -> Bool { runTasks[id] != nil }

    public func canSend(_ id: SessionID) -> Bool {
        guard let p = projection(id) else { return false }
        return (p.hasDraft || !p.info.draftAttachments.isEmpty)
            && !p.info.status.isActive && p.info.status != .paused && !p.isRunning && !p.info.isRunningSequence
            && (accounts?.block(p.info.selection.account) == nil || isLocalCommand(p))
            // O card ainda não chegou ao agente: a mensagem sairia sem ele.
            && !(p.info.isRefining && p.info.refinement?.hasStarted == false)
    }

    private func isLocalCommand(_ projection: SessionProjection) -> Bool {
        guard projection.draftIsCommand else { return false }
        switch SlashCommand.parse(projection.draft.trimmingCharacters(in: .whitespacesAndNewlines)) {
        case .model, .context, .clear, .goal(.show), .fork, .plan(.off): return true
        // Ligar o planejamento e reiniciar a sessão dependem do que o agente oferece, então ele precisa estar conectado.
        case .plan(.toggle): return projection.info.isPlanning || isRuntimeAvailable(projection.info.selection.account)
        case .restart: return canRestartAgentSession(projection.id)
        default: return false
        }
    }

    // MARK: Projetos

    @discardableResult
    public func createProject(directory: URL, name: String? = nil, color: ProjectColor? = nil) -> LocalProject {
        var project = LocalProject(directory: directory, name: name, color: color ?? suggestedProjectColor)
        project.lastUsedAt = now()
        projects.append(project)
        changed()
        return project
    }

    /// Registra que o usuário usou o projeto da sessão. Só ações do usuário chamam: turnos automáticos, a fila e
    /// eventos do agente não contam.
    func noteProjectUse(_ id: SessionID) {
        guard let projectID = info(id)?.projectID, let index = projects.firstIndex(where: { $0.id == projectID }) else { return }
        projects[index].lastUsedAt = now()
        changed()
    }

    /// Cor de cada projeto, para as listas. Só muda quando um projeto muda.
    public var projectColors: [ProjectID: ProjectColor] {
        Dictionary(projects.compactMap { project in project.color.map { (project.id, $0) } }, uniquingKeysWith: { first, _ in first })
    }

    /// Cor proposta para o próximo projeto.
    public var suggestedProjectColor: ProjectColor { .suggested(for: projects) }

    /// Dá uma cor livre a cada projeto sem cor, na ordem da lista.
    private static func coloring(_ projects: [LocalProject]) -> [LocalProject] {
        var projects = projects
        for index in projects.indices where projects[index].color == nil {
            projects[index].color = .suggested(for: projects)
        }
        return projects
    }

    public func renameProject(_ id: ProjectID, name: String) {
        guard let project = projects.first(where: { $0.id == id }) else { return }
        var draft = ProjectDraft(project: project)
        draft.name = name
        updateProject(id, with: draft)
    }

    public enum ProjectUpdate: Hashable, Sendable {
        case saved
        /// Nome vazio, pasta ausente ou projeto que não existe mais.
        case invalid
        /// A pasta não muda enquanto uma sessão do projeto trabalha ou espera o usuário.
        case sessionActive
    }

    /// Aplica nome, cor e pasta de uma vez. As sessões do projeto acompanham o nome e a pasta; na recusa, nada muda.
    @discardableResult
    public func updateProject(_ id: ProjectID, with draft: ProjectDraft) -> ProjectUpdate {
        guard draft.isComplete, let folder = draft.folder, let index = projects.firstIndex(where: { $0.id == id }) else { return .invalid }
        var project = projects[index]
        project.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        project.color = draft.color ?? project.color
        project.move(to: folder)
        guard project != projects[index] else { return .saved }

        let members = sessions.indices.filter { sessions[$0].projectID == id }
        let moves = project.workingDirectory != projects[index].workingDirectory
        if moves, members.contains(where: { sessions[$0].status.isActive || sessions[$0].isRunningSequence || isRunning(sessions[$0].id) }) { return .sessionActive }

        let renames = project.name != projects[index].name
        projects[index] = project
        if moves || renames {
            // Sem `mutate`: editar o projeto não conta como atividade das sessões nem muda a ordem da lista.
            for index in members {
                sessions[index].project = project.name
                if moves { move(at: index, to: project.workingDirectory) }
                sync(at: index, moves ? .all : .info)
            }
        }
        changed()
        return .saved
    }

    /// O provedor guarda a conversa junto da pasta em que ela começou: na pasta nova, o próximo turno abre outra
    /// conversa e leva um resumo. Os pontos de restauração guardam a própria pasta e continuam valendo.
    private func move(at index: Int, to directory: String) {
        closeAgents(of: sessions[index])
        sessions[index].forgetProviderSessions()
        sessions[index].workingDirectory = directory
        sessions[index].runtimeInfo?.workingDirectory = nil
        sessions[index].runtimeInfo?.commands = nil
        sessions[index].promptSuggestion = nil
        guard sessions[index].messages.contains(where: { $0.role != .system }) else { return }
        sessions[index].pendingHandoff = true
        sessions[index].messages.append(Message(notice: AppText("core.theProjectFolderChangedToDirectory", "A pasta do projeto mudou para \(directory). O próximo turno leva um resumo do histórico para uma conversa nova do agente.", directory)))
    }

    // MARK: Anexos e pasta

    /// Acrescenta um anexo ao compositor; devolve o motivo quando recusa.
    @discardableResult
    public func addAttachment(_ id: SessionID, _ attachment: Attachment) -> AttachmentRejection? {
        guard let s = session(id) else { return .tooMany }
        if attachment.kind == .image, !runtimeCapabilities(s.selection.account).imageAttachments { return .imagesUnsupported }
        if let rejection = AttachmentPolicy.rejection(adding: attachment, to: s.draftAttachments) { return rejection }
        mutate(id) { $0.draftAttachments.append(attachment) }
        return nil
    }

    public func removeAttachment(_ id: SessionID, _ attachmentID: UUID) {
        mutate(id) { $0.draftAttachments.removeAll { $0.id == attachmentID } }
    }

    public func setWorktree(_ id: SessionID, _ worktree: SessionWorktree?) {
        mutate(id) { $0.worktree = worktree }
    }

    public func setLinkedPullRequest(_ id: SessionID, _ linked: LinkedPullRequest?) {
        mutate(id) { $0.linkedPullRequest = linked }
        applyCompletionRule(id)
    }

    public func setLinkedIssue(_ id: SessionID, _ linked: LinkedIssue?) {
        mutate(id) { $0.linkedIssue = linked }
    }

    public func appendSystemMessage(_ id: SessionID, _ text: AppText) {
        mutate(id) { $0.messages.append(Message(notice: text)) }
    }

    // MARK: Edição

    @discardableResult
    public func createSession(in projectID: ProjectID) -> SessionID? {
        guard let project = projects.first(where: { $0.id == projectID }) else { return nil }
        return insertSession(project: project.name, workingDirectory: project.workingDirectory, projectID: projectID)
    }

    @discardableResult
    public func createSession(project: String? = nil, workingDirectory: String? = nil) -> SessionID {
        insertSession(project: project ?? defaultProject, workingDirectory: workingDirectory, projectID: nil)
    }

    private func insertSession(project: String, workingDirectory: String?, projectID: ProjectID?) -> SessionID {
        let selection = defaultSelection()
        var session = AgentSession(title: AgentSession.defaultTitle, project: project,
                                   workingDirectory: workingDirectory, selection: selection, projectID: projectID)
        session.setTitle(session.title, origin: .provisional)
        session.permissionMode = defaultPermissionMode
        sessions.insert(session, at: 0)
        syncList(refreshing: [])
        selectedSessionID = session.id
        noteProjectUse(session.id)
        changed()
        return session.id
    }

    private func markVisited(_ id: SessionID?) {
        guard let id, let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[i].lastVisitedAt = Date()
        projections[id]?.syncInfo(sessions[i])
    }

    public func deleteSession(_ id: SessionID) {
        runTasks[id]?.cancel()
        runTasks[id] = nil
        cardsAwaitingChoice[id] = nil
        refinementChecks[id] = nil
        abandonedRuns.remove(id)
        forgetBackground(id)
        forgetSequence(id)
        succeededRuns.remove(id)
        endStream(id)
        if let session = session(id) { closeAgents(of: session) }
        closings[id] = nil
        deliveries[id] = nil
        sessions.removeAll { $0.id == id }
        syncList(refreshing: [])
        if selectedSessionID == id { selectedSessionID = sessions.first?.id }
        onRemoved?([id])
        changed()
    }

    /// A sessão pode ter trocado de agente: avisa cada um que ela usou, para nenhum processo ficar aberto.
    private func closeAgents(of session: AgentSession) {
        let used = Set([session.selection.account] + session.messages.compactMap { $0.selection?.account })
        let runtimes = used.compactMap { runtime(for: $0) }
        guard !runtimes.isEmpty else { return }
        let previous = closings[session.id]
        closings[session.id] = Task {
            await previous?.value
            for runtime in runtimes { await runtime.closeSession(sessionID: session.id) }
        }
    }

    public func rename(_ id: SessionID, title: String) {
        mutate(id) { title.isEmpty ? $0.setTitle(AgentSession.defaultTitle, origin: .provisional) : $0.setTitle(title, origin: .explicit) }
    }

    /// Título gerado por um agente.
    func applyGeneratedTitle(_ id: SessionID, _ title: String) {
        mutate(id) { $0.setTitle(title, origin: .generated) }
    }

    public func setProject(_ id: SessionID, project: String, workingDirectory: String?) {
        guard let s = session(id), s.projectID == nil, !s.isRunningSequence else { return }
        if s.workingDirectory != workingDirectory, s.messages.contains(where: { $0.role != .system }) {
            closeAgents(of: s)
            mutate(id) {
                $0.forgetProviderSessions()
                $0.pendingHandoff = true
            }
        }
        mutate(id) {
            $0.project = project
            if $0.workingDirectory != workingDirectory { $0.runtimeInfo?.commands = nil }
            $0.workingDirectory = workingDirectory
        }
    }

    public func updateDraft(_ id: SessionID, _ text: String) {
        mutate(id, .info) { s in
            s.draft = text
            if !text.isEmpty { s.promptSuggestion = nil }
        }
        if let entry = historyCursor[id], historyEntries(id).indices.contains(entry), historyEntries(id)[entry].text != text {
            historyCursor[id] = nil
        }
    }

    // MARK: Histórico de prompts (↑/↓)

    @ObservationIgnored private var historyCursor: [SessionID: Int] = [:]

    private func historyEntries(_ id: SessionID) -> [Message] {
        session(id)?.messages.filter { $0.isTyped && !$0.text.isEmpty } ?? []
    }

    /// ↑ com o compositor vazio (ou mostrando um prompt anterior): volta um prompt, com o contexto dele.
    @discardableResult
    public func previousPrompt(_ id: SessionID) -> Bool {
        guard let s = session(id) else { return false }
        let entries = historyEntries(id)
        let current = historyCursor[id]
        guard current != nil || s.draft.isEmpty else { return false }
        let next = (current ?? entries.count) - 1
        guard entries.indices.contains(next) else { return false }
        historyCursor[id] = next
        mutate(id, .info) { s in
            s.draft = entries[next].text
            s.context = entries[next].contextSnapshot
            s.referencePicks = []
            s.promptSuggestion = nil
        }
        return true
    }

    /// ↓ depois de ↑: avança até voltar ao compositor vazio.
    @discardableResult
    public func nextPrompt(_ id: SessionID) -> Bool {
        guard let current = historyCursor[id] else { return false }
        let entries = historyEntries(id)
        let next = current + 1
        if entries.indices.contains(next) {
            historyCursor[id] = next
            mutate(id, .info) { s in
                s.draft = entries[next].text
                s.context = entries[next].contextSnapshot
                s.referencePicks = []
            }
        } else {
            historyCursor[id] = nil
            mutate(id, .info) { s in
                s.draft = ""
                s.context = []
                s.referencePicks = []
            }
        }
        return true
    }

    // MARK: Editar, bifurcar e citar

    /// Editar só com o agente parado e numa mensagem do usuário.
    public func canEdit(_ id: SessionID, messageID: UUID) -> Bool {
        guard runTasks[id] == nil, let s = session(id), !s.isRunningSequence else { return false }
        return s.messages.contains { $0.id == messageID && $0.isTyped }
    }

    /// Nenhum turno em andamento: as mensagens do usuário podem ser editadas.
    public func canEditMessages(_ id: SessionID) -> Bool { projection(id).map { !$0.isRunning && !$0.info.isRunningSequence } ?? false }

    /// Rebobina a conversa até antes da mensagem e devolve o texto e o contexto dela ao compositor.
    /// O agente volta ao ponto da resposta anterior (rewind do provedor); sem esse recurso, o próximo
    /// turno abre uma sessão nova do provedor com um resumo do que ficou.
    @discardableResult
    public func editFromMessage(_ id: SessionID, messageID: UUID) -> Bool {
        guard canEdit(id, messageID: messageID), let s = session(id) else { return false }
        let caps = runtimeCapabilities(s.selection.account)
        let account = s.selection.account
        let point = s.checkpointMessage(before: messageID)
        let known = point.flatMap { knownThrough($0.id, in: s) }
        let sourceRef = s.providerSessionRef ?? s.forkSourceRef
        mutate(id) { s in
            guard let removed = s.rewind(toBefore: messageID) else { return }
            s.commandSequence = nil
            s.draft = removed.text
            s.context = removed.contextSnapshot
            s.referencePicks = []
            s.promptSuggestion = nil
            s.status = .available
            s.pendingQuestions = []
            // O agente selecionado não tinha visto o que saiu: a sessão dele continua como estava.
            if s.validBinding(account) != nil { return refreshPendingHandoff(&s) }
            s.forkSourceRef = nil
            s.forkSourceRunID = nil
            s.forkSourceThrough = nil
            s.contextUsage = nil
            if s.messages.isEmpty { return s.pendingHandoff = false }
            if caps.rewind, let checkpoint = point?.providerCheckpoint, let known, let sourceRef {
                s.forkSourceRef = sourceRef
                s.forkSourceRunID = RunID(checkpoint)
                s.forkSourceThrough = known
                s.pendingHandoff = HandoffPlanner.hasNews(s, for: account)
            } else {
                s.pendingHandoff = true
                s.messages.append(Message(notice: AppText("core.conversationRewoundTheAgentCantGo", "Conversa rebobinada: o agente não volta a um ponto anterior, então o próximo turno leva um resumo do histórico acima.")))
            }
        }
        historyCursor[id] = nil
        let kept = Set(session(id)?.activities.map(\.id) ?? [])
        let dropped = s.activities.filter { $0.isUserCommand && $0.state == .running && !kept.contains($0.id) }.map(\.id)
        if !dropped.isEmpty { onUserCommandsRemoved?(dropped) }
        return true
    }

    /// "Fork a partir daqui": cópia da conversa até esta resposta.
    @discardableResult
    public func fork(_ id: SessionID, from messageID: UUID) -> Bool {
        guard let s = currentSession(id), let index = s.messages.firstIndex(where: { $0.id == messageID && $0.role == .agent }) else { return false }
        return makeFork(id, through: index, providerFork: runtimeCapabilities(s.selection.account).fork)
    }

    /// Cita uma resposta (ou um trecho dela) como item de contexto, com comentário opcional.
    public func quote(_ id: SessionID, messageID: UUID, excerpt: String? = nil, comment: String? = nil) {
        guard let message = currentSession(id)?.messages.first(where: { $0.id == messageID }) else { return }
        let text = excerpt?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? message.text
        addContext(id, .quote(text, comment: comment))
    }

    public func setComment(_ id: SessionID, itemID: UUID, _ comment: String) {
        mutate(id) { s in
            guard let i = s.context.firstIndex(where: { $0.id == itemID }) else { return }
            s.context[i].comment = comment.isEmpty ? nil : comment
        }
    }

    // MARK: Rascunhos guardados (⌘S)

    public var stash = DraftStash()
    @ObservationIgnored public var onStashChange: (() -> Void)?

    /// Guarda o rascunho e o contexto e limpa o compositor.
    @discardableResult
    public func stashDraft(_ id: SessionID) -> Bool {
        guard let s = session(id) else { return false }
        let text = s.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !s.context.isEmpty else { return false }
        stash.add(StashedDraft(text: s.draft, context: s.context, sessionTitle: s.title, sessionTitleOrigin: s.titleOrigin))
        mutate(id) { s in
            s.draft = ""
            s.context = []
            s.referencePicks = []
        }
        onStashChange?()
        return true
    }

    /// Devolve um rascunho guardado ao compositor; o rascunho atual, se houver, é guardado antes.
    @discardableResult
    public func restoreStashed(_ id: SessionID, _ entryID: UUID) -> Bool {
        guard session(id) != nil, stash.entries.contains(where: { $0.id == entryID }) else { return false }
        if let s = session(id), !s.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { stashDraft(id) }
        guard let entry = stash.take(entryID) else { return false }
        mutate(id) { s in
            s.draft = entry.text
            s.context = entry.context
            s.referencePicks = []
        }
        onStashChange?()
        return true
    }

    public func removeStashed(_ entryID: UUID) {
        stash.remove(entryID)
        onStashChange?()
    }

    // MARK: Sugestão do próximo prompt

    /// Preferência: pedir a sugestão aos agentes que a oferecem.
    public var promptSuggestionsEnabled = true

    @discardableResult
    public func acceptPromptSuggestion(_ id: SessionID) -> Bool {
        guard let s = session(id), let suggestion = s.promptSuggestion, s.draft.isEmpty else { return false }
        mutate(id) { s in
            // Só texto do usuário roda no terminal: com o espaço, uma sugestão que começa com `!` segue como mensagem.
            s.draft = ShellDraft.mode(of: suggestion).isShell ? " " + suggestion : suggestion
            s.promptSuggestion = nil
        }
        return true
    }

    public func addContext(_ id: SessionID, _ item: ContextItem) {
        mutate(id) { Self.include(item, in: &$0) }
    }

    /// Item escolhido no menu `#`: além de entrar no contexto, pode ser refinado até o próximo envio aceito.
    public func pickReference(_ id: SessionID, _ item: ContextItem) {
        mutate(id) { $0.referencePicks.insert(Self.include(item, in: &$0)) }
    }

    /// Acrescenta o item, se ainda não estiver lá, e devolve o ID do que ficou no contexto.
    @discardableResult
    private static func include(_ item: ContextItem, in s: inout AgentSession) -> UUID {
        if let known = s.context.first(where: {
            $0.source == item.source && $0.externalID == item.externalID && $0.kind == item.kind && item.externalID != nil
        }) { return known.id }
        s.context.append(item)
        return item.id
    }

    public func removeContext(_ id: SessionID, _ itemID: UUID) {
        mutate(id) {
            $0.context.removeAll { $0.id == itemID }
            $0.referencePicks.remove(itemID)
        }
    }

    /// Muda a seleção para o próximo envio. Execuções iniciadas conservam a configuração recebida.
    @discardableResult
    public func setSelection(_ id: SessionID, _ selection: AgentSelection) -> [AgentSelection.Adjustment] {
        var adjustments: [AgentSelection.Adjustment] = []
        // Trocar de conta deixa de acompanhar o que a anterior faz em segundo plano: a etapa não teria como terminar.
        let losesStep = session(id).map { $0.isRunningSequence && $0.backgroundWork != nil && $0.selection.account != selection.account } ?? false
        mutate(id) { s in
            let previous = s.selection.account
            if let model = model(for: selection) {
                let result = selection.normalized(for: model)
                s.select(result.selection)
                adjustments = result.adjustments
            } else {
                s.select(selection)
            }
            if s.selection.account != previous { prepareHandoff(&s, from: previous) }
        }
        if losesStep {
            if runTasks[id] == nil { interruptSequence(id) } else { sequenceStops.insert(id) }
        }
        return adjustments
    }

    public func toggleFavorite(_ modelID: String) {
        if let index = favorites.firstIndex(of: modelID) { favorites.remove(at: index) } else { favorites.append(modelID) }
        changed()
    }

    public func pause(_ id: SessionID) {
        if runTasks[id] == nil { interruptSequence(id) }
        mutate(id) { if !$0.status.isActive { $0.status = .paused } }
    }
    public func resume(_ id: SessionID) { mutate(id) { if $0.status == .paused { $0.status = .available } } }

    public func clearError(_ id: SessionID) { mutate(id) { $0.lastError = nil } }

    /// Recoloca no compositor o texto de uma mensagem que falhou.
    public func retry(_ id: SessionID, messageID: UUID) {
        mutate(id) { s in
            guard let m = s.messages.first(where: { $0.id == messageID }), m.isTyped else { return }
            if s.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { s.draft = m.text }
            if s.draftAttachments.isEmpty { s.draftAttachments = m.attachmentList }
            if s.status == .failed { s.status = .available }
        }
    }

    // MARK: Envio

    /// Mensagens enviadas pelo campo cujo texto já saiu dele. Se o turno falhar ou for interrompido
    /// antes do aceite, o texto volta ao campo (ou ao rascunho guardado, se o campo já tem outro texto).
    private var draftHandoffs: Set<UUID> = []
    /// Turnos que ainda conferem o login ou gravam o registro antes de sair.
    @ObservationIgnored private var unsentTurns: Set<UUID> = []
    /// Mensagens que saíram da fila e ainda esperam essas etapas. Se uma falhar, voltam para a fila.
    @ObservationIgnored private var queuedTurns: [UUID: QueuedMessage] = [:]

    /// Inicia o envio do rascunho. Retorna `false` se o envio foi bloqueado
    /// (vazio, já pendente, pausado ou agente indisponível).
    @discardableResult
    public func send(_ id: SessionID) -> Bool {
        guard canSend(id), let s = session(id) else { return false }
        let attachments = s.draftAttachments
        let typed = s.draft
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        switch resolveCustom(text, in: s) {
        case .none: break
        case .invalid(let error):
            mutate(id) { $0.lastError = error }
            return false
        case .sequence(let sequence):
            guard beginSequence(id, sequence) else { return false }
            noteProjectUse(id)
            return true
        }
        let isCommand = SlashCommand.parse(text) != nil
        // Texto comum sai do campo já: a mensagem entra na conversa no mesmo instante, sem esperar o agente.
        if !isCommand { mutate(id) { $0.draft = "" } }
        let outcome = dispatch(id, text: text, context: s.context, attachments: attachments)
        if !isCommand {
            if outcome == .rejected {
                mutate(id) { restoreDraft(&$0, text: typed) }
            } else if outcome == .turn, let message = session(id)?.messages.last(where: { $0.role == .user }) {
                draftHandoffs.insert(message.id)
            }
        }
        if outcome == .turn, !attachments.isEmpty {
            mutate(id) { s in s.draftAttachments.removeAll { item in attachments.contains { $0.id == item.id } } }
        }
        // O texto enviado é a resposta do que o último turno deixou em aberto; comandos não respondem.
        if outcome == .turn, !s.pendingQuestions.isEmpty, SlashCommand.parse(s.draft) == nil {
            mutate(id) { $0.pendingQuestions = [] }
        }
        guard outcome != .rejected else { return false }
        noteProjectUse(id)
        return true
    }

    /// Devolve ao campo um texto recusado ou interrompido antes do aceite. Se o usuário já digitou outra coisa,
    /// o texto vai para o rascunho guardado (⌘S), para não se perder.
    func restoreDraft(_ s: inout AgentSession, text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if s.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            s.draft = text
            return
        }
        stash.add(StashedDraft(text: text, context: [], sessionTitle: s.title, sessionTitleOrigin: s.titleOrigin))
        onStashChange?()
    }

    /// Pode enviar agora ou, com o agente trabalhando, pôr na fila ou orientar o turno.
    public func canSubmit(_ id: SessionID) -> Bool {
        guard let p = projection(id) else { return false }
        if !p.isRunning, !p.info.isRunningSequence { return canSend(id) }
        return (p.hasDraft || !p.info.draftAttachments.isEmpty) && p.info.status != .paused
    }

    /// O que Enviar fará agora: `nil` sem turno em andamento (envio normal).
    public func pendingSubmitAction(_ id: SessionID, alternate: Bool = false) -> SendWhileRunning? {
        guard let p = projection(id), p.isRunning || p.info.isRunningSequence else { return nil }
        // Comandos esperam o fim do turno, e todo envio, o fim da sequência.
        if p.draftIsCommand || p.info.isRunningSequence { return .queue }
        let preferred = alternate ? sendWhileRunning.opposite : sendWhileRunning
        return preferred == .steer && canSteer(id) ? .steer : .queue
    }

    /// Envia o rascunho. Com o agente trabalhando, põe na fila ou orienta o turno conforme a
    /// preferência (`alternate` faz o oposto). Com aprovação pendente, recusa e manda o texto como orientação.
    /// Com pergunta pendente, o texto é a resposta, se o agente o aceitar; senão, dispensa e orienta.
    @discardableResult
    public func submit(_ id: SessionID, alternate: Bool = false) -> Bool {
        guard runTasks[id] != nil || session(id)?.isRunningSequence == true else { return send(id) }
        guard canSubmit(id), let s = session(id) else { return false }
        var sequence: CommandSequence?
        switch resolveCustom(s.draft.trimmingCharacters(in: .whitespacesAndNewlines), in: s) {
        case .none: break
        case .invalid(let error):
            mutate(id) { $0.lastError = error }
            return false
        case .sequence(let resolved): sequence = resolved
        }
        noteProjectUse(id)
        let message = QueuedMessage(text: s.draft.trimmingCharacters(in: .whitespacesAndNewlines), context: s.context,
                                    attachments: s.draftAttachments, selection: s.selection, sequence: sequence)
        mutate(id) {
            $0.draft = ""
            $0.draftAttachments = []
            $0.referencePicks.subtract(message.context.map(\.id))
        }
        if SlashCommand.parse(message.text) != nil {
            enqueue(id, message)
            return true
        }
        let blocking = s.pendingQuestions.filter(\.isBlocking)
        if !s.pendingApprovals.isEmpty || !blocking.isEmpty {
            // Só o texto pode ser a resposta: anexos seguem como orientação.
            if s.pendingApprovals.isEmpty, blocking.count == 1, message.attachmentList.isEmpty,
               let runtime = runtimeFor(run: id), settle(id, blocking[0], .reply(message.text)) {
                Task { await runtime.respond(to: blocking[0], response: .reply(message.text)) }
                return true
            }
            let declined = s.pendingApprovals, dismissed = blocking
            for question in dismissed { settle(id, question, .dismissed) }
            mutate(id) { s in
                s.pendingApprovals = []
                s.resumeIfAnswered()
            }
            if canSteer(id) { steer(id, message, declining: declined, dismissing: dismissed) } else {
                if let runtime = runtimeFor(run: id) {
                    Task { await Self.refuse(declined, dismissed, runtime: runtime) }
                }
                enqueue(id, message)
            }
            return true
        }
        if !s.pendingQuestions.isEmpty {
            // O agente seguiu sem esperar: a mensagem é a resposta e vai já, sem passar pela preferência da fila.
            mutate(id) { $0.pendingQuestions = [] }
            deliver(id, message)
            return true
        }
        if pendingSubmitAction(id, alternate: alternate) == .steer { steer(id, message) } else { enqueue(id, message) }
        return true
    }

    /// Volta a última mensagem da fila para o compositor (⌥ + ↑), se o rascunho estiver vazio.
    @discardableResult
    public func editLastQueued(_ id: SessionID) -> Bool {
        guard let s = session(id), let last = s.queuedMessages.last,
              s.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        mutate(id) { s in
            s.queuedMessages.removeLast()
            s.draft = last.text
            guard last.sequence != nil else { return }
            for item in last.attachmentList where !s.draftAttachments.contains(where: { $0.id == item.id }) { s.draftAttachments.append(item) }
            for item in last.context where !s.context.contains(where: { $0.id == item.id }) { s.context.append(item) }
        }
        return true
    }

    /// Envia agora a primeira da fila como orientação ao turno em andamento (⌃ + Enter).
    @discardableResult
    public func sendFirstQueuedNow(_ id: SessionID) -> Bool {
        guard canSendFirstQueuedNow(id), let first = session(id)?.queuedMessages.first else { return false }
        mutate(id) { $0.queuedMessages.removeFirst() }
        steer(id, first)
        return true
    }

    /// A orientação vai a quem está trabalhando: uma mensagem escrita para outro agente espera a vez dela, e toda
    /// mensagem espera o fim de uma sequência de comandos.
    public func canSendFirstQueuedNow(_ id: SessionID) -> Bool {
        guard canSteer(id), let info = info(id), !info.isRunningSequence,
              let first = info.queuedMessages.first, first.sequence == nil else { return false }
        return first.selection == nil || first.selection?.account == runSelections[id]?.account
    }

    public func removeQueued(_ id: SessionID, _ messageID: UUID) {
        mutate(id) { $0.queuedMessages.removeAll { $0.id == messageID } }
    }

    // MARK: Comandos

    /// Pedido de interface feito por um comando (ex.: `/model`).
    @ObservationIgnored public var onCommandUI: ((SessionID, CommandUIAction) -> Void)?

    /// O comando aparece no menu `/` para este agente.
    public func supports(_ command: AppCommand, provider: ConnectorID) -> Bool {
        supports(command, account: AgentAccountRef(provider, .main))
    }

    public func supports(_ command: AppCommand, account: AgentAccountRef) -> Bool {
        let caps = runtimeCapabilities(account)
        switch command {
        case .compact: return caps.compact
        case .goal: return caps.goal
        case .plan: return caps.planMode
        case .model, .clear, .context, .fork, .restart: return true
        }
    }

    /// Itens do menu `/` para a sessão: comandos do app e os que o agente anunciou.
    public func commandSuggestions(_ id: SessionID, query: String) -> [CommandSuggestion] {
        guard let s = info(id) else { return [] }
        return CommandCatalog.commands(query: query, custom: customCommands, providerCommands: s.runtimeInfo?.commands ?? [],
                                       supports: { self.supports($0, account: s.selection.account) })
    }

    public func canRestartAgentSession(_ id: SessionID) -> Bool {
        guard let p = projection(id), !p.isRunning, !p.info.isRunningSequence else { return false }
        return isRuntimeAvailable(p.info.selection.account)
    }

    /// Reabre a sessão do agente no próximo turno (`--resume` / `thread/resume`) para carregar
    /// skills, plugins e servidores MCP novos. Só com o agente parado.
    @discardableResult
    public func restartAgentSession(_ id: SessionID) -> Bool {
        guard canRestartAgentSession(id), let s = session(id), let runtime = runtime(for: s.selection.account) else { return false }
        let ref = s.providerSessionRef
        Task { await runtime.restartSession(sessionID: id, providerSessionRef: ref) }
        noteRestart(id)
        return true
    }

    func noteRestart(_ id: SessionID) {
        mutate(id) {
            $0.messages.append(Message(notice: AppText("core.agentSessionRestartedTheNextTurn", "Sessão do agente reiniciada: o próximo turno carrega skills, plugins e servidores MCP novos.")))
        }
    }

    func clearConversation(_ id: SessionID) {
        guard let s = session(id) else { return }
        // Um processo aberto ainda teria a conversa limpa.
        closeAgents(of: s)
        mutate(id) { s in
            s.forgetProviderSessions()
            s.plan = nil
            s.planProposal = nil
            if s.isRefining { s.isPlanning = s.refinement?.wasPlanning ?? false }
            s.refinement = nil
            s.goal = nil
            s.pendingQuestions = []
            s.messages.append(Message(notice: AppText("notice.newProviderSession", "Nova sessão"), marker: .newProviderSession))
        }
    }

    func showContext(_ id: SessionID) {
        let text = session(id)?.contextUsage.flatMap(TokenFormat.context)
        appendSystemMessage(id, text.map { AppText("core.contextText", "Contexto: \($0).", $0) }
            ?? AppText("core.theAgentHasntReportedContextUsage", "O agente ainda não informou o uso de contexto nesta sessão."))
    }

    /// Recusada antes do aceite, a última mensagem devolve o texto ao campo.
    func noteDraftHandoff(_ id: SessionID) {
        if let message = session(id)?.messages.last(where: { $0.role == .user }) { draftHandoffs.insert(message.id) }
    }

    enum DispatchOutcome { case local, turn, rejected }

    /// Mensagem comum vira turno; comando de barra roda no app ou com o recurso nativo do agente.
    /// `selection` é a da fila, quando a conversa já aponta para outro agente.
    private func dispatch(_ id: SessionID, text: String, context: [ContextItem], attachments: [Attachment] = [],
                          selection: AgentSelection? = nil) -> DispatchOutcome {
        guard let command = SlashCommand.parse(text) else {
            return startTurn(id, text: text, context: context, attachments: attachments, selection: selection) ? .turn : .rejected
        }
        guard let s = session(id) else { return .rejected }
        let caps = runtimeCapabilities((selection ?? s.selection).account)
        func note(_ text: AppText) -> DispatchOutcome {
            mutate(id) {
                $0.draft = ""
                $0.messages.append(Message(notice: text))
            }
            return .local
        }
        func turn(_ command: AgentCommand) -> DispatchOutcome {
            startTurn(id, text: text, context: [], command: command, selection: selection) ? .turn : .rejected
        }
        switch command {
        case .provider:
            return startTurn(id, text: text, context: context, attachments: attachments, selection: selection, defersHistory: true) ? .turn : .rejected
        case .model:
            mutate(id) { $0.draft = "" }
            onCommandUI?(id, .openModelPicker)
            return .local
        case .clear:
            mutate(id) {
                $0.draft = ""
                $0.commandSequence = nil
            }
            clearConversation(id)
            return .local
        case .context:
            mutate(id) { $0.draft = "" }
            showContext(id)
            return .local
        case .fork:
            return fork(id, providerFork: caps.fork)
        case .restart:
            mutate(id) { $0.draft = "" }
            return restartAgentSession(id) ? .local : .rejected
        case .compact:
            guard caps.compact else { return note(AppText("core.thisAgentDoesntOfferContextCompaction", "Este agente não oferece compactação de contexto.")) }
            return turn(.compact)
        case .plan(let plan):
            return runPlan(id, plan, typed: text, context: context, attachments: attachments, selection: selection)
        case .goal(let goal):
            switch goal {
            case .show:
                if let g = s.goal { return note(AppText("notice.goalStatus", "Objetivo (\(g.status.inlineLabel)): \(g.objective)", g.status.inlineLabel, g.objective)) }
                return note(AppText("core.noGoalSetUseGoalFollowed", "Nenhum objetivo definido. Use /goal seguido do critério para o agente continuar até cumpri-lo."))
            case .set, .clear, .pause, .resume:
                guard caps.goal else { return note(AppText("core.thisAgentDoesntOfferGoalsGoal", "Este agente não oferece objetivos (/goal).")) }
                // O objetivo faz o agente trabalhar até cumprir.
                if s.isPlanning, goal != .clear, goal != .pause {
                    return note(s.isRefining ? AppText("core.approveOrCancelTheRefinementBefore", "Aprove ou cancele o refinamento antes de usar um objetivo.")
                                             : AppText("core.leavePlanningWithPlanOffBefore", "Saia do planejamento com /plan off antes de usar um objetivo."))
                }
                if goal == .pause || goal == .resume {
                    guard caps.goalPause else {
                        return note(AppText("core.thisAgentCantPauseOrResume", "Este agente não permite pausar ou retomar o objetivo; use /goal clear para removê-lo."))
                    }
                    guard s.goal != nil else { return note(AppText("core.noGoalSet", "Nenhum objetivo definido.")) }
                }
                let outcome = turn(.goal(goal))
                if outcome == .turn {
                    mutate(id) { s in
                        switch goal {
                        case .set(let objective): s.goal = SessionGoal(objective: objective, status: .active)
                        case .clear: s.goal = nil
                        case .pause: s.goal?.status = .paused
                        case .resume: s.goal?.status = .active
                        case .show: break
                        }
                    }
                }
                return outcome
            }
        }
    }

    // MARK: Planejamento

    /// Liga ou desliga o modo de planejamento dos próximos turnos. Recusa ligar num agente sem o recurso.
    @discardableResult
    public func setPlanning(_ id: SessionID, _ on: Bool) -> Bool {
        guard let s = info(id), !on || runtimeCapabilities(s.selection.account).planMode, on || !s.isRefining else { return false }
        if s.isPlanning != on { mutate(id) { $0.isPlanning = on } }
        return true
    }

    /// Sai do planejamento e manda o agente da sessão implementar o plano proposto, com a permissão que ela já tem.
    @discardableResult
    public func implementPlan(_ id: SessionID) -> Bool {
        guard runTasks[id] == nil, let s = session(id), !s.status.isActive, s.status != .paused,
              !s.isRefining, !s.isRunningSequence, s.planProposal?.isPending == true, let plan = s.planText else { return false }
        mutate(id) { $0.isPlanning = false }
        guard startTurn(id, text: "Implemente o plano aprovado.", context: [], approvedPlan: plan) else {
            mutate(id) { $0.isPlanning = s.isPlanning }
            return false
        }
        noteProjectUse(id)
        return true
    }

    private func runPlan(_ id: SessionID, _ command: PlanCommand, typed: String, context: [ContextItem],
                         attachments: [Attachment], selection: AgentSelection?) -> DispatchOutcome {
        guard let s = session(id) else { return .rejected }
        // Vindo da fila, o compositor pode já ter outro texto.
        func clearDraft() {
            mutate(id) { if $0.draft.trimmingCharacters(in: .whitespacesAndNewlines) == typed { $0.draft = "" } }
        }
        let turnsOn = switch command {
        case .toggle: !s.isPlanning
        case .off: false
        case .request: true
        }
        if s.isRefining, !turnsOn {
            clearDraft()
            onCommandUI?(id, .confirmRefinementCancel)
            return .local
        }
        guard setPlanning(id, turnsOn) else {
            clearDraft()
            appendSystemMessage(id, AppText("core.thisAgentDoesntOfferPlanningMode", "Este agente não oferece o modo de planejamento."))
            return .local
        }
        guard case .request(let text) = command else {
            clearDraft()
            appendSystemMessage(id, turnsOn ? AppText("core.planningModeOnTheAgentProposes", "Modo de planejamento ligado: o agente propõe um plano antes de alterar o projeto.")
                                            : AppText("core.planningModeOff", "Modo de planejamento desligado."))
            return .local
        }
        guard startTurn(id, text: text, context: context, attachments: attachments, selection: selection) else {
            mutate(id) { $0.isPlanning = s.isPlanning }
            return .rejected
        }
        clearDraft()
        return .turn
    }

    /// Cópia da conversa até a última resposta concluída, numa sessão nova selecionada.
    private func fork(_ id: SessionID, providerFork: Bool) -> DispatchOutcome {
        guard let s = session(id) else { return .rejected }
        mutate(id) { $0.draft = "" }
        guard let last = s.messages.lastIndex(where: { $0.role == .agent && $0.state == .completed }) else {
            mutate(id) { $0.messages.append(Message(notice: AppText("core.thereIsNoCompletedResponseTo", "Ainda não há resposta concluída para copiar."))) }
            return .local
        }
        return makeFork(id, through: last, providerFork: providerFork) ? .local : .rejected
    }

    private func makeFork(_ id: SessionID, through last: Int, providerFork: Bool) -> Bool {
        guard let s = session(id), s.messages.indices.contains(last) else { return false }
        var copy = AgentSession(title: "\(s.title) (cópia)", project: s.project, workingDirectory: s.workingDirectory,
                                selection: s.selection, projectID: s.projectID)
        copy.setTitle(copy.title, origin: .copy(of: s.title, origin: s.titleOrigin))
        copy.permissionMode = s.permissionMode
        copy.isPlanning = s.isPlanning
        copy.messages = Array(s.messages[...last])
        let kept = Set(copy.messages.map(\.id))
        copy.planProposal = s.planProposal?.keeping(kept)
        copy.refinement = s.refinement
        copy.forkRefinement(keeping: kept)
        copy.activities = s.activities.filter { item in item.state != .running && (item.afterMessageID.map(kept.contains) ?? true) }
        let runs = Set(copy.messages.compactMap(\.runID)), owners = Set(copy.activities.compactMap(\.subagentID))
        copy.subagents = s.subagents.filter { info in
            !info.status.isActive && (owners.contains(info.id) || s.subagentRuns[info.id]?.runID.map(runs.contains) == true)
        }
        let copied = Set(copy.subagents.map(\.id))
        copy.subagentRuns = s.subagentRuns.filter { copied.contains($0.key) }
        copy.promptHistory = s.promptHistory
        copy.runtimeInfo = s.runtimeInfo
        if providerFork, let point = forkPoint(s, through: last) {
            copy.forkSourceRef = point.ref
            copy.forkSourceRunID = point.checkpoint.map(RunID.init)
            copy.forkSourceThrough = point.known
            copy.pendingHandoff = HandoffPlanner.hasNews(copy, for: copy.selection.account)
        } else {
            copy.pendingHandoff = true
            copy.messages.append(Message(notice: providerFork
                ? AppText("notice.forkWithoutPoint", "O agente não bifurca a sessão a partir deste ponto e começa sem o histórico do provedor; o próximo turno leva um resumo do histórico copiado.")
                : AppText("notice.forkWithoutHistory", "O agente não bifurca a sessão e começa sem o histórico do provedor; o próximo turno leva um resumo do histórico copiado.")))
        }
        sessions.insert(copy, at: 0)
        syncList(refreshing: [])
        selectedSessionID = copy.id
        noteProjectUse(copy.id)
        changed()
        return true
    }

    // MARK: Permissões

    public func setPermissionMode(_ id: SessionID, _ mode: PermissionMode) {
        mutate(id) { $0.permissionMode = mode }
    }

    /// Próximo modo aceito pelo agente da sessão (⌘ + Shift + A).
    @discardableResult
    public func cyclePermissionMode(_ id: SessionID) -> PermissionMode? {
        guard let s = session(id) else { return nil }
        let modes = supportedPermissionModes(s.selection.account)
        let next = modes[((modes.firstIndex(of: s.permissionMode) ?? -1) + 1) % modes.count]
        setPermissionMode(id, next)
        return next
    }

    /// Supervisionado e os modos que o agente declara, na ordem de `PermissionMode`.
    public func supportedPermissionModes(_ ref: AgentAccountRef) -> [PermissionMode] {
        let declared = runtimeCapabilities(ref).permissionModes
        return PermissionMode.allCases.filter { $0 == .supervised || declared.contains($0) }
    }

    public func supportedPermissionModes(_ provider: ConnectorID) -> [PermissionMode] {
        supportedPermissionModes(AgentAccountRef(provider, .main))
    }

    private func canSteer(_ id: SessionID) -> Bool {
        guard let runtime = runtimeFor(run: id), runtime.runtimeCapabilities.steer else { return false }
        return info(id)?.activeRunID != nil
    }

    /// Entrega ao turno em andamento, ou à fila se o agente não aceitar orientação.
    private func deliver(_ id: SessionID, _ message: QueuedMessage) {
        var message = message
        message.selection = runSelections[id]
        if canSteer(id) { steer(id, message) } else { enqueue(id, message) }
    }

    func enqueue(_ id: SessionID, _ message: QueuedMessage, atFront: Bool = false) {
        mutate(id) { s in
            if atFront { s.queuedMessages.insert(message, at: 0) } else { s.queuedMessages.append(message) }
        }
    }

    /// Mostra a orientação na conversa e a injeta no turno; se o runtime recusar, volta para a fila.
    private func steer(_ id: SessionID, _ message: QueuedMessage, declining: [ApprovalRequest] = [],
                       dismissing: [QuestionRequest] = []) {
        // O texto que já chegou pertence à resposta acima da orientação.
        publishStream(id)
        guard let runtime = runtimeFor(run: id), let s = session(id), let runID = s.activeRunID else {
            enqueue(id, message)
            return
        }
        // A orientação é do turno em andamento, mesmo que a conversa já aponte para outro agente.
        let running = runSelections[id].flatMap { $0.account == s.selection.account ? nil : $0 } ?? s.selection
        var message = message
        message.selection = running
        let queued = message
        var userMessage = Message(role: .user, text: message.text, state: .sending, selection: running,
                                  contextSnapshot: message.context, runID: runID)
        userMessage.runID = runID
        var request = AgentTurnRequest(sessionID: id, providerSessionRef: s.validBinding(running.account)?.ref, text: message.text,
                                       selection: running, context: message.context, workingDirectory: s.workingDirectory,
                                       permissionMode: s.permissionMode)
        request.attachments = message.attachmentList
        request.isPlanning = s.isPlanning
        request.refusesEdits = s.isRefining
        userMessage.attachmentList = message.attachmentList
        mutate(id) { s in
            // O texto do agente depois da orientação vai para uma mensagem nova, abaixo dela.
            if let mid = streamingMessage[id], let i = s.messages.firstIndex(where: { $0.id == mid }), s.messages[i].state == .streaming {
                s.messages[i].state = .completed
            }
            s.messages.append(userMessage)
        }
        streamingMessage[id] = nil
        Task { [weak self] in
            await Self.refuse(declining, dismissing, runtime: runtime)
            do {
                try await runtime.steer(runID: runID, request: request)
                self?.mutate(id) { s in
                    if let i = s.messages.firstIndex(where: { $0.id == userMessage.id }) { s.messages[i].state = .completed }
                    s.promptHistory.append(message.text)
                }
            } catch {
                self?.mutate(id) { s in
                    s.messages.removeAll { $0.id == userMessage.id }
                    s.messages.append(Message(notice: AppText("core.couldntSteerTheCurrentTurnThe", "Não foi possível orientar o turno em andamento; a mensagem ficou na fila.")))
                }
                self?.enqueue(id, queued, atFront: true)
            }
        }
    }

    /// `refining` é o card lido, no primeiro turno do refinamento.
    func startTurn(_ id: SessionID, text: String, context: [ContextItem], command: AgentCommand? = nil,
                   attachments: [Attachment] = [], approvedPlan: String? = nil, refining card: RefinementCard? = nil,
                   selection destination: AgentSelection? = nil, defersHistory: Bool = false,
                   shown: String? = nil, step: CommandStepMark? = nil) -> Bool {
        guard var s = session(id) else { return false }
        let selection = destination ?? s.selection
        if let block = accounts?.block(selection.account) {
            mutate(id) { $0.lastError = block.error }
            return false
        }
        guard let runtime = runtime(for: selection.account) else {
            mutate(id) {
                $0.lastError = NormalizedError(code: "agent-unavailable",
                                               message: AppText("core.theSelectedAgentIsntConnected", "O agente selecionado não está conectado."),
                                               recovery: AppText("core.connectTheAgentInSettingsOr", "Conecte o agente em Configurações ou escolha outro no seletor."))
            }
            return false
        }
        if attachments.contains(where: { $0.kind == .image }), !runtime.runtimeCapabilities.imageAttachments {
            mutate(id) {
                $0.lastError = NormalizedError(code: "images-unsupported", message: AttachmentRejection.imagesUnsupported.message)
            }
            return false
        }
        // Sem o recurso, o agente executaria o pedido: o turno não sai.
        if s.isPlanning, command == nil, !runtime.runtimeCapabilities.planMode {
            mutate(id) {
                $0.lastError = NormalizedError(code: "plan-unsupported", message: AppText("core.thisAgentDoesntOfferPlanningMode", "Este agente não oferece o modo de planejamento."),
                                               recovery: s.isRefining ? AppText("core.chooseAnotherAgentOrCancelThe", "Escolha outro agente ou cancele o refinamento.")
                                                   : AppText("core.usePlanOffToLeavePlanning", "Use /plan off para sair do planejamento ou escolha outro agente."))
            }
            return false
        }
        let (mode, fellBack) = s.permissionMode.resolved(supported: runtime.runtimeCapabilities.permissionModes)
        var userMessage = s.makeUserMessage(text: shown ?? text)
        userMessage.delivered = shown == nil ? nil : text
        userMessage.step = step
        userMessage.selection = selection
        userMessage.contextSnapshot = context
        userMessage.attachmentList = attachments
        userMessage.state = .sending
        var turn = PreparedTurn(userMessageID: userMessage.id, selection: selection, text: text, context: context, attachments: attachments, mode: mode)
        turn.command = command
        turn.approvedPlan = approvedPlan
        turn.card = card
        turn.defersHistory = defersHistory
        turn.refines = s.isRefining && approvedPlan == nil
        // Com histórico, o pedido é montado fora da thread principal, antes do envio, a partir da conversa de agora.
        let source = s
        let request: AgentTurnRequest?
        if carriesHistory(s, for: turn) {
            request = nil
        } else {
            let plan = emptyPlan(s, for: turn), plain = makeRequest(s, turn, plan: plan)
            beginDelivery(&s, turn, from: source, plan: plan, request: plain)
            request = plain
        }
        if approvedPlan != nil {
            s.planProposal?.implementationMessageID = userMessage.id
        } else if !s.isPlanning, command == nil {
            // A conversa seguiu sem o plano.
            s.planProposal = nil
        }
        if turn.refines, command == nil {
            if card != nil, s.refinement?.startMessageID == nil { s.refinement?.startMessageID = userMessage.id }
            s.refinement?.move(to: .refining)
            s.refinement?.error = nil
        }
        let suggests = promptSuggestionsEnabled && runtime.runtimeCapabilities.promptSuggestion
        if suggests { suggestionRuns.insert(id) } else { suggestionRuns.remove(id) }
        s.promptSuggestion = nil
        historyCursor[id] = nil
        if fellBack {
            s.messages.append(Message(notice: AppText("core.thisAgentDoesntOfferLabelMode", "Este agente não oferece o modo \(s.permissionMode.label); este turno usa \(mode.label).", s.permissionMode.label, mode.label)))
        }
        // Um envio da pessoa libera a fila que esperava depois de uma sequência interrompida.
        if s.commandSequence?.state == .interrupted { s.commandSequence = nil }
        openQuestions.remove(id)
        succeededRuns.remove(id)
        let startedAt = Date()
        userMessage.turnTiming = TurnTiming(startedAt: startedAt)
        s.messages.append(userMessage)
        s.status = .running
        s.runStartedAt = startedAt
        s.lastError = nil
        if step == nil, s.messages.count(where: \.isTyped) == 1, s.hasDefaultTitle {
            s.suggestTitle(for: userMessage.text)
        }
        replace(s)

        refinementChecks[id] = nil
        prepareBackground(id)
        let userMessageID = userMessage.id
        let usedSelection = selection
        runRuntimes[id] = runtime
        runSelections[id] = usedSelection
        streamingMessage[id] = nil
        // Ponto de restauração antes do turno (só mensagens com pasta; comandos não mexem em arquivos).
        let checkpointing = command == nil ? s.workingDirectory.flatMap { dir in checkpointPort.map { (dir, $0) } } : nil
        let checksLogin = accounts?.checksLogin(usedSelection.account) == true
        let closing = closings.removeValue(forKey: id)
        let verifies = checksLogin || request == nil
        if verifies { unsentTurns.insert(userMessageID) }
        var first = request
        first?.promptSuggestions = suggests
        let immediate = checkpointing == nil && !verifies && closing == nil ? first.map(runtime.startTurn) : nil
        let ready = first
        runTasks[id] = Task { [weak self] in
            await closing?.value
            var ready = ready
            var recorded = false
            var before: String?
            if let (dir, port) = checkpointing {
                before = try? await port.checkpoint(at: dir, ref: AuxiliaryText.checkpointRef(id, message: userMessageID, after: false))
            }
            // Último passo antes do envio: o ponto de restauração pode demorar, e o login mudar nesse meio-tempo.
            if verifies {
                var failure = checksLogin ? await self?.accounts?.verifyLogin(usedSelection.account) : nil
                if failure == nil, ready == nil {
                    ready = await self?.prepareRequest(id, turn, from: source)
                    ready?.promptSuggestions = suggests
                    // O preparo ficou velho: o turno termina como interrompido, e o texto volta.
                    if ready == nil { self?.pendingCancel.insert(id) } else { failure = await self?.recordBeforeSending(id) }
                }
                guard self?.continuesAfterChecks(id, userMessageID: userMessageID, selection: usedSelection, failure: failure) == true else { return }
            }
            if let (dir, port) = checkpointing, let before {
                self?.trackCommandChanges(id, directory: dir, base: before, port: port)
                self?.mutate(id) {
                    $0.recordCheckpoint(FileCheckpoint(messageID: userMessageID, directory: dir, before: before))
                    if $0.refinement?.startMessageID == userMessageID { $0.refinement?.baseline = before }
                }
                recorded = true
            }
            guard let ready else { return }
            var stream = immediate ?? runtime.startTurn(ready)
            following: while true {
                switch await Self.follow(stream, runtime: runtime, session: id, userMessageID: userMessageID, selection: usedSelection,
                                         controller: { self }) {
                case .released: return
                case .ended: break following
                case .refused:
                    var again = await self?.requestAfterRefusal(id, turn) { event in
                        var accepted = false
                        self?.apply(event, session: id, userMessageID: userMessageID, selection: usedSelection, accepted: &accepted)
                    }
                    again?.promptSuggestions = suggests
                    guard let again else { break following }
                    stream = runtime.startTurn(again)
                }
            }
            self?.publishStream(id)
            await self?.commandChanges.settle(id)
            if recorded, let (dir, port) = checkpointing,
               let after = try? await port.checkpoint(at: dir, ref: AuxiliaryText.checkpointRef(id, message: userMessageID, after: true)) {
                self?.mutate(id) { $0.completeCheckpoint(messageID: userMessageID, after: after) }
            }
            await self?.compareProject(id)
            self?.finishRun(id, userMessageID: userMessageID)
        }
        return true
    }

    /// Interrupção pedida antes de o agente aceitar o turno.
    func takePendingCancel(_ id: SessionID) -> Bool { pendingCancel.remove(id) != nil }

    func isCancelPending(_ id: SessionID) -> Bool { pendingCancel.contains(id) }

    /// O turno segue para o agente. Se o login mudou, o registro não foi salvo ou o usuário interrompeu nesse meio-tempo,
    /// nada é enviado: o texto volta ao rascunho, ou à fila de onde saiu.
    private func continuesAfterChecks(_ id: SessionID, userMessageID: UUID, selection: AgentSelection, failure: NormalizedError?) -> Bool {
        unsentTurns.remove(userMessageID)
        let queued = queuedTurns.removeValue(forKey: userMessageID)
        // A conversa foi excluída.
        guard !Task.isCancelled, session(id) != nil else { return false }
        let interrupted = pendingCancel.remove(id) != nil
        guard interrupted || failure != nil else { return true }
        var accepted = false
        apply(failure.map { .failed($0) } ?? .cancelled, session: id, userMessageID: userMessageID, selection: selection, accepted: &accepted)
        if let queued {
            mutate(id) { s in s.messages.removeAll { $0.id == userMessageID } }
            enqueue(id, queued, atFront: true)
        }
        finishRun(id, userMessageID: userMessageID)
        return false
    }

    private enum FollowOutcome {
        case ended
        /// A sessão nativa pedida não existe mais; nada foi enviado.
        case refused
        /// O controlador deixou de existir.
        case released
    }

    /// Leva os eventos de um turno à sessão.
    private static func follow(_ stream: AsyncThrowingStream<AgentEvent, Error>, runtime: any AgentRuntimePort, session id: SessionID,
                               userMessageID: UUID, selection: AgentSelection, controller: () -> SessionsController?,
                               onStart: () -> Void = {}) async -> FollowOutcome {
        var accepted = false, started = false, refused = false
        do {
            for try await event in stream {
                guard let self = controller() else { return .released }
                // O que vier depois da recusa é o fim daquela tentativa, não do turno.
                if event == .delivery(.resumeRefused) { refused = true }
                if refused { continue }
                if !started {
                    started = true
                    onStart()
                }
                self.apply(event, session: id, userMessageID: userMessageID, selection: selection, accepted: &accepted)
                // Cancelamento pedido antes de o runtime aceitar o turno.
                if case .accepted(let runID, _) = event, self.pendingCancel.remove(id) != nil {
                    await runtime.cancelTurn(runID: runID)
                }
            }
        } catch {
            guard !refused else { return .refused }
            guard let self = controller() else { return .released }
            self.apply(.failed(NormalizedError(code: "runtime", message: .diagnostic(String(describing: error)))), session: id,
                       userMessageID: userMessageID, selection: selection, accepted: &accepted)
        }
        return refused ? .refused : .ended
    }

    private func apply(_ event: AgentEvent, session id: SessionID, userMessageID: UUID, selection: AgentSelection, accepted: inout Bool) {
        if receiveChunk(event, session: id, userMessageID: userMessageID, selection: selection) { return }
        switch event {
        case .completed, .failed, .cancelled: endingRuns.insert(id)
        default: break
        }
        publishStream(id)
        var agentMessageID = streamingMessage[id]
        handle(event, session: id, userMessageID: userMessageID, selection: selection, accepted: &accepted, agentMessageID: &agentMessageID)
        streamingMessage[id] = agentMessageID
        noteCommandChanges(event, session: id)
    }

    // MARK: Arquivos alterados por comandos

    private func trackCommandChanges(_ id: SessionID, directory: String, base: String, port: any WorkspaceCheckpointPort) {
        commandChanges.begin(id, directory: directory, base: base, port: port) { [weak self] item, command in
            guard let self, self.session(id)?.workingDirectory == directory else { return }
            self.mutate(id) { $0.insertActivity(item, after: command) }
        }
    }

    private func noteCommandChanges(_ event: AgentEvent, session id: SessionID) {
        switch event {
        case .activityStarted(let item), .subagentEvent(_, .activityStarted(let item)):
            commandChanges.started(item, in: id)
        case .activityCompleted(let update), .subagentEvent(_, .activityCompleted(let update)):
            guard let item = session(id)?.activities.last(where: { $0.id == update.id }) else { return }
            commandChanges.finished(item, in: id)
        default: break
        }
    }

    // MARK: Turnos iniciados pelo agente

    /// Execuções que já receberam o evento final e ainda não terminaram de fechar.
    @ObservationIgnored private var endingRuns: Set<SessionID> = []
    /// Turnos do agente que chegaram enquanto a execução anterior fechava.
    @ObservationIgnored private var waitingTurns: [SessionID: (runtime: any AgentRuntimePort, events: AsyncThrowingStream<AgentEvent, Error>, selection: AgentSelection)] = [:]
    /// Sessões em que o usuário mandou parar: as tarefas terminam uma a uma, e a lista parcial não traz a espera de volta.
    @ObservationIgnored private var stoppedBackground: Set<SessionID> = []
    @ObservationIgnored private var graceTasks: [SessionID: Task<Void, Never>] = [:]
    @ObservationIgnored private let observers = TaskBag()

    /// Cancela as tarefas quando o controlador sai da memória.
    private final class TaskBag {
        var tasks: [Task<Void, Never>] = []
        deinit { for task in tasks { task.cancel() } }
    }

    /// Acompanha o que o agente faz sem um pedido do usuário. Chame uma vez por runtime.
    public func observe(_ runtime: any AgentRuntimePort, account: AgentAccountRef? = nil) {
        let account = account ?? AgentAccountRef(runtime.providerID, .main)
        let signals = runtime.sessionSignals()
        observers.tasks.append(Task { [weak self] in
            for await signal in signals { self?.receive(signal, from: runtime, account: account) }
        })
    }

    private func receive(_ signal: AgentSessionSignal, from runtime: any AgentRuntimePort, account: AgentAccountRef) {
        switch signal {
        case .turnStarted(let id, let events):
            guard let s = session(id) else { return }
            guard s.selection.account == account else { return sequenceLostTrack(s, of: account) }
            if runTasks[id] == nil {
                startAgentTurn(id, runtime: runtime, events: events, selection: s.selection)
            } else if endingRuns.contains(id) || s.activeRunID != nil {
                waitingTurns[id] = (runtime, events, s.selection)
            } else {
                // A mensagem do usuário saiu no mesmo instante: o runtime a segura e manda o resto deste turno na execução dela.
                joinAgentTurn(id, events: events, selection: s.selection)
            }
        case .backgroundTasksChanged(let id, let tasks):
            guard let s = session(id) else { return }
            guard s.selection.account == account else { return tasks.isEmpty ? () : sequenceLostTrack(s, of: account) }
            backgroundChanged(s, tasks)
        case .goalChanged(let id, let goal):
            guard let s = session(id), s.selection.account == account, s.goal != goal else { return }
            mutate(id) { $0.goal = goal }
        }
    }

    private func startAgentTurn(_ id: SessionID, runtime: any AgentRuntimePort, events: AsyncThrowingStream<AgentEvent, Error>,
                                selection: AgentSelection) {
        // Não há mensagem do usuário: um id próprio não casa com nenhuma.
        let turnID = UUID()
        graceTasks.removeValue(forKey: id)?.cancel()
        runRuntimes[id] = runtime
        runSelections[id] = selection
        streamingMessage[id] = nil
        runTasks[id] = Task { [weak self] in
            var started = false
            guard await Self.follow(events, runtime: runtime, session: id, userMessageID: turnID, selection: selection, controller: { self },
                                    onStart: {
                started = true
                self?.beginAgentTurn(id)
            }) != .released else { return }
            self?.publishStream(id)
            guard started else {
                self?.finishEmptyRun(id)
                return
            }
            await self?.commandChanges.settle(id)
            await self?.extendCheckpoint(id)
            await self?.compareProject(id)
            self?.finishRun(id, userMessageID: turnID)
        }
    }

    private func beginAgentTurn(_ id: SessionID) {
        prepareBackground(id)
        // Sem pedido do usuário não há ponto próprio: a comparação parte do fim do turno anterior.
        if let port = checkpointPort, let s = session(id), let last = s.fileCheckpoints.last, last.directory == s.workingDirectory,
           let base = last.after {
            trackCommandChanges(id, directory: last.directory, base: base, port: port)
        }
        mutate(id) { s in
            s.status = .running
            s.runStartedAt = Date()
            s.lastError = nil
            s.promptSuggestion = nil
        }
    }

    private func joinAgentTurn(_ id: SessionID, events: AsyncThrowingStream<AgentEvent, Error>, selection: AgentSelection) {
        observers.tasks.append(Task { [weak self] in
            var accepted = true
            do {
                for try await event in events {
                    switch event {
                    case .accepted, .completed, .failed, .cancelled: continue
                    default: self?.apply(event, session: id, userMessageID: UUID(), selection: selection, accepted: &accepted)
                    }
                }
            } catch {} // A falha do processo chega também à execução do usuário.
        })
    }

    /// As alterações do agente entram no diff do último turno do usuário.
    private func extendCheckpoint(_ id: SessionID) async {
        guard let port = checkpointPort, let s = session(id), let last = s.fileCheckpoints.last, last.directory == s.workingDirectory,
              let after = try? await port.checkpoint(at: last.directory, ref: AuxiliaryText.checkpointRef(id, message: last.messageID, after: true))
        else { return }
        mutate(id) { $0.completeCheckpoint(messageID: last.messageID, after: after) }
    }

    // MARK: Tarefas em segundo plano

    private func backgroundChanged(_ s: AgentSession, _ tasks: [BackgroundTask]) {
        let id = s.id
        guard !tasks.isEmpty else {
            stoppedBackground.remove(id)
            guard s.backgroundWork != nil else { return }
            // O agente ainda está no turno e pode contar o resultado nele mesmo.
            if runTasks[id] != nil, !endingRuns.contains(id) { return mutate(id) { $0.backgroundWork = nil } }
            mutate(id) { $0.backgroundWork?.tasks = [] }
            if runTasks[id] == nil { waitForResume(id) }
            return
        }
        guard !stoppedBackground.contains(id), s.backgroundWork?.tasks != tasks else { return }
        graceTasks.removeValue(forKey: id)?.cancel()
        let since = s.backgroundWork?.since ?? tasks.map(\.startedAt).min() ?? Date()
        mutate(id) { $0.backgroundWork = BackgroundWork(tasks: tasks, since: since) }
    }

    /// Sem tarefas, o agente costuma retomar logo em seguida. Esperar evita um aviso antes da resposta final.
    private func waitForResume(_ id: SessionID) {
        graceTasks[id]?.cancel()
        let grace = backgroundGrace
        graceTasks[id] = Task { [weak self] in
            try? await Task.sleep(for: grace)
            guard !Task.isCancelled, let self else { return }
            self.graceTasks[id] = nil
            guard self.runTasks[id] == nil, let s = self.session(id), s.backgroundWork?.tasks.isEmpty == true else { return }
            let waited = s.isAwaitingBackground
            self.mutate(id) { $0.backgroundWork = nil }
            if self.session(id)?.isRunningSequence == true {
                self.sequenceTurnEnded(id, succeeded: true)
            } else if waited {
                self.conclude(id)
            }
        }
    }

    /// Um turno começa: a parada pedida antes não vale mais, e a espera sem tarefas acabou.
    private func prepareBackground(_ id: SessionID) {
        stoppedBackground.remove(id)
        graceTasks.removeValue(forKey: id)?.cancel()
        if session(id)?.backgroundWork?.tasks.isEmpty == true { mutate(id) { $0.backgroundWork = nil } }
    }

    private func stopBackground(_ id: SessionID) async {
        guard let s = session(id), s.backgroundWork != nil else { return }
        graceTasks.removeValue(forKey: id)?.cancel()
        stoppedBackground.insert(id)
        mutate(id) { $0.backgroundWork = nil }
        await runtime(for: s.selection.account)?.stopBackgroundTasks(sessionID: id)
    }

    private func forgetBackground(_ id: SessionID) {
        graceTasks.removeValue(forKey: id)?.cancel()
        stoppedBackground.remove(id)
        endingRuns.remove(id)
        waitingTurns[id] = nil
    }

    /// Interrompe o turno em andamento ou, sem turno, encerra o que o agente deixou em segundo plano.
    public func cancel(_ id: SessionID) async {
        if session(id)?.isRunningSequence == true { sequenceStops.insert(id) }
        guard runTasks[id] != nil, let s = session(id) else {
            // Uma gravação ou um reinício em curso termina antes: a parada vale na volta.
            if sequenceGaps[id] == nil { interruptSequence(id) }
            return await stopBackground(id)
        }
        guard let runID = s.activeRunID, let runtime = runtimeFor(run: id) else {
            pendingCancel.insert(id)
            return
        }
        await runtime.cancelTurn(runID: runID)
    }

    public func respond(_ id: SessionID, approval: ApprovalRequest, decision: ApprovalDecision) async {
        guard let s = session(id), let runtime = runtimeFor(run: id) ?? runtime(for: s.selection.account) else { return }
        noteProjectUse(id)
        mutate(id) { s in
            s.pendingApprovals.removeAll { $0.id == approval.id }
            s.resumeIfAnswered()
        }
        // A autorização dada na análise não pode valer na implementação.
        await runtime.respond(to: approval, decision: s.isRefining && decision == .approveForSession ? .approve : decision)
    }

    /// Responde uma pergunta do agente. Resposta inválida ou repetida é ignorada.
    public func respond(_ id: SessionID, question: QuestionRequest, response: QuestionResponse) async {
        guard question.isBlocking else { return answerWithMessage(id, question, response) }
        guard let s = session(id), let runtime = runtimeFor(run: id) ?? runtime(for: s.selection.account),
              settle(id, question, response) else { return }
        noteProjectUse(id)
        await runtime.respond(to: question, response: response)
    }

    /// O agente não esperou: a resposta orienta o turno em andamento ou abre outro. Se não puder ser enviada,
    /// a pergunta continua no lugar. Dispensar só tira o cartão.
    private func answerWithMessage(_ id: SessionID, _ question: QuestionRequest, _ response: QuestionResponse) {
        guard let s = session(id), question.accepts(response), s.pendingQuestions.contains(where: { $0.id == question.id }) else { return }
        let text: String
        switch response {
        case .dismissed:
            settle(id, question, response)
            noteProjectUse(id)
            return
        case .reply(let reply): text = reply
        case .answers: text = question.record(of: response)
        }
        if runTasks[id] != nil {
            deliver(id, QueuedMessage(text: text, context: [], attachments: []))
        } else {
            guard s.status != .paused, startTurn(id, text: text, context: []) else { return }
        }
        mutate(id) { $0.pendingQuestions.removeAll { $0.id == question.id } }
        noteProjectUse(id)
    }

    /// Tira a pergunta da espera e registra a resposta na conversa.
    @discardableResult
    private func settle(_ id: SessionID, _ question: QuestionRequest, _ response: QuestionResponse) -> Bool {
        guard question.accepts(response), session(id)?.pendingQuestions.contains(where: { $0.id == question.id }) == true else { return false }
        publishStream(id)
        mutate(id) { s in
            s.pendingQuestions.removeAll { $0.id == question.id }
            if response == .dismissed, s.isRefining { s.refinement?.noteDismissed(question.questions.map(\.text)) }
            s.messages.append(Message(role: .system, text: question.record(of: response), runID: s.activeRunID))
            s.resumeIfAnswered()
        }
        return true
    }

    private static func refuse(_ approvals: [ApprovalRequest], _ questions: [QuestionRequest], runtime: any AgentRuntimePort) async {
        for approval in approvals { await runtime.respond(to: approval, decision: .decline) }
        for question in questions { await runtime.respond(to: question, response: .dismissed) }
    }

    // MARK: Uso

    public func runtimeCapabilities(_ provider: ConnectorID) -> AgentRuntimeCapabilities {
        runtimeCapabilities(AgentAccountRef(provider, .main))
    }

    public func runtimeCapabilities(_ ref: AgentAccountRef) -> AgentRuntimeCapabilities {
        runtime(for: ref)?.runtimeCapabilities ?? .none
    }

    // MARK: Espera (testes e encerramento)

    public func waitUntilIdle(_ id: SessionID) async {
        if let task = runTasks[id] { await task.value }
    }

    public func waitForStatus(_ id: SessionID, _ status: SessionStatus, timeout: Duration = .seconds(2)) async {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while session(id)?.status != status, clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    // MARK: Internos

    @ObservationIgnored private var pendingCancel: Set<SessionID> = []
    @ObservationIgnored private var runRuntimes: [SessionID: any AgentRuntimePort] = [:]
    /// Seleção com que o turno em andamento começou: a conta dele não muda até o fim.
    @ObservationIgnored private var runSelections: [SessionID: AgentSelection] = [:]
    /// Mensagem do agente que recebe o texto em streaming, por sessão.
    @ObservationIgnored private var streamingMessage: [SessionID: UUID] = [:]
    private func runtimeFor(run id: SessionID) -> (any AgentRuntimePort)? { runRuntimes[id] }

    // MARK: Trechos em andamento

    /// Trechos recebidos e ainda não publicados na sessão. Cada publicação refaz as telas que observam as
    /// sessões; juntar os trechos evita que a interface fique para trás do agente.
    private struct PendingStream {
        /// Limites do que espera fora da sessão. Ao chegar a um deles, os trechos entram nela, sem ir à tela.
        static let byteLimit = 256 * 1024
        static let eventLimit = 512

        let selection: AgentSelection
        var text = ""
        var outputs: [(activityID: String, delta: String)] = []
        var usage: [UsageRecord] = []
        var bytes = 0
        var events = 0

        var isFull: Bool { bytes >= Self.byteLimit || events >= Self.eventLimit }
    }

    /// O que já está na sessão e as telas ainda não receberam.
    private struct UnshownStream {
        /// Entrou uma mensagem nova.
        var isStructural = false
        var message: UUID?
        var activities: [String] = []
    }

    @ObservationIgnored private var pendingStreams: [SessionID: PendingStream] = [:]
    @ObservationIgnored private var unshownStreams: [SessionID: UnshownStream] = [:]
    @ObservationIgnored private var streamBatches: [SessionID: PacedBatch] = [:]

    func hasPendingStream(_ id: SessionID) -> Bool { pendingStreams[id] != nil }

    /// Publica já tudo o que chegou (ex.: antes de salvar o estado).
    public func flushStreams() {
        for id in Set(pendingStreams.keys).union(unshownStreams.keys) { publishStream(id) }
    }

    /// Pede aos comandos do usuário a saída que ainda não está na sessão; `nil` pede a de todas.
    @ObservationIgnored var absorbCommands: ((SessionID?) -> Void)?

    /// Leva à sessão tudo o que chegou, sem avisar as telas nem mexer nos prazos delas. Para gravar.
    public func absorbStreams() {
        absorbCommands?(nil)
        for id in Array(pendingStreams.keys) { absorbStream(id) }
    }

    /// Sessão com tudo o que já chegou, para ações que usam o conteúdo. A tela continua no ritmo dela.
    public func currentSession(_ id: SessionID) -> AgentSession? {
        absorbCommands?(id)
        absorbStream(id)
        return session(id)
    }

    /// Troca a saída de um comando do usuário. Sem `shows`, as telas só ficam sabendo na próxima publicação.
    func setCommandOutput(_ text: String, cut: Bool, of activity: String, in id: SessionID, shows: Bool) {
        guard let i = _sessions.firstIndex(where: { $0.id == id }) else { return }
        _sessions[i].setOutput(text, cut: cut, of: activity)
        _sessions[i].updatedAt = Date()
        guard shows else { return }
        withMutation(keyPath: \.sessions) {}
        sync(at: i, .stream(message: nil, activities: [activity]))
        if onStreamInput == nil { changed() }
    }

    private var currentStreamInterval: Duration? { activity == .focused ? streamInterval : RefreshPace(activity).stream }

    /// Troca o ritmo. Quando uma janela volta à vista ou ao foco, o que chegou aparece de uma vez.
    /// - Parameters:
    ///   - new: janela mais ativa do app, que decide os lotes de dados.
    ///   - threads: janela mais ativa entre as que mostram cada conversa. As que não estão aqui ficam como estão.
    public func setActivity(_ new: WindowActivity, threads: [SessionID: WindowActivity] = [:]) {
        // Primeiro os dados, com a tela segura; depois a tela, já com tudo. Assim cada conversa muda uma vez só.
        for id in threads.keys { projections[id]?.holdTimeline() }
        if new != activity {
            let catchesUp = new.catchesUp(from: activity)
            activity = new
            for batch in streamBatches.values {
                if catchesUp { batch.flush() }
                batch.setInterval(currentStreamInterval)
            }
        }
        for (id, activity) in threads {
            // Outra janela já mantinha os lotes, mas esta conversa volta agora: não espera o próximo.
            if activity.isOnScreen, let batch = streamBatches[id], projections[id]?.catchesUp(to: activity) == true { batch.flush() }
            projections[id]?.setActivity(activity)
        }
    }

    /// Guarda texto, saída de comando e uso, que chegam em trechos. O primeiro aparece na hora; os seguintes esperam
    /// o intervalo. Retorna `false` para os demais eventos, que são tratados na hora.
    private func receiveChunk(_ event: AgentEvent, session id: SessionID, userMessageID: UUID, selection: AgentSelection) -> Bool {
        // Fora do dicionário enquanto muda: assim o texto acumulado não é copiado a cada trecho.
        var pending = pendingStreams.removeValue(forKey: id) ?? PendingStream(selection: selection)
        var keepsPending = true
        defer { if keepsPending, pending.events > 0 { pendingStreams[id] = pending } }
        switch event {
        case .textDelta(let delta):
            pending.text += delta
            pending.bytes += delta.utf8.count
        case .activityUpdated(let update), .subagentEvent(_, .activityUpdated(let update)):
            guard let delta = update.outputDelta, update == ActivityUpdate(id: update.id, outputDelta: delta) else { return false }
            if let last = pending.outputs.indices.last, pending.outputs[last].activityID == update.id {
                pending.outputs[last].delta += delta
            } else {
                pending.outputs.append((update.id, delta))
            }
            pending.bytes += delta.utf8.count
        case .usageUpdated(let usage):
            // A execução, o modelo e a data são os de agora, mesmo que o lote saia depois.
            guard let s = session(id) else { return true }
            pending.usage.append(UsageRecord(runID: s.activeRunID ?? RunID("sem-execucao-\(userMessageID.uuidString)"),
                                             providerID: selection.providerID, accountID: selection.account.accountID,
                                             modelID: runtimeInfo(of: selection.account, in: s)?.model ?? selection.modelID,
                                             date: Date(), usage: usage))
        case .usageLimitsUpdated(let windows):
            // A cota é da conta: não muda a sessão, a data dela nem o que é salvo.
            noteUsageLimits(windows, for: selection.account)
            return true
        default:
            return false
        }
        guard session(id) != nil else { return true }
        pending.events += 1
        keepsPending = false
        pendingStreams[id] = pending
        let isFull = pending.isFull
        pending = PendingStream(selection: selection)
        if isFull { absorbStream(id) }
        streamBatch(id).note()
        onStreamInput?()
        return true
    }

    private func streamBatch(_ id: SessionID) -> PacedBatch {
        if let batch = streamBatches[id] { return batch }
        let batch = PacedBatch(scheduler: pace, interval: currentStreamInterval) { [weak self] in self?.publishStream(id) }
        streamBatches[id] = batch
        return batch
    }

    /// O que o runtime informou à conta, também enquanto outra está selecionada.
    func runtimeInfo(of account: AgentAccountRef, in s: AgentSession) -> RuntimeSessionInfo? {
        s.selection.account == account ? s.runtimeInfo : s.binding(account)?.runtimeInfo
    }

    /// Leva os trechos guardados para a sessão e para as telas numa única mudança.
    private func publishStream(_ id: SessionID) {
        absorbStream(id)
        showStream(id)
    }

    /// Leva os trechos guardados para a sessão. Usa `_sessions`, que não avisa tela nenhuma; `showStream` avisa depois.
    private func absorbStream(_ id: SessionID) {
        guard let pending = pendingStreams.removeValue(forKey: id), let i = _sessions.firstIndex(where: { $0.id == id }) else { return }
        var unshown = unshownStreams.removeValue(forKey: id) ?? UnshownStream()
        if !pending.text.isEmpty {
            // A mensagem em andamento é quase sempre a última; o ID confirma a posição.
            if let mid = streamingMessage[id], let j = _sessions[i].messages.lastIndex(where: { $0.id == mid }) {
                _sessions[i].messages[j].text += pending.text
            } else {
                let m = Message(role: .agent, text: pending.text, state: .streaming, selection: pending.selection,
                                runID: _sessions[i].activeRunID)
                streamingMessage[id] = m.id
                _sessions[i].messages.append(m)
                unshown.isStructural = true
            }
            // Texto em duas mensagens desde a última vez: a conversa compara tudo.
            if let known = unshown.message, known != streamingMessage[id] { unshown.isStructural = true }
            unshown.message = streamingMessage[id]
        }
        for output in pending.outputs {
            _sessions[i].updateActivity(ActivityUpdate(id: output.activityID, outputDelta: output.delta))
            if !unshown.activities.contains(output.activityID) { unshown.activities.append(output.activityID) }
        }
        for record in pending.usage { _sessions[i].recordUsage(record) }
        _sessions[i].updatedAt = Date()
        unshownStreams[id] = unshown
    }

    /// Avisa as telas do que entrou na sessão desde a última vez.
    private func showStream(_ id: SessionID) {
        streamBatches[id]?.settle()
        guard let unshown = unshownStreams.removeValue(forKey: id), let i = _sessions.firstIndex(where: { $0.id == id }) else { return }
        withMutation(keyPath: \.sessions) {}
        sync(at: i, unshown.isStructural ? .all : .stream(message: unshown.message, activities: unshown.activities))
        if onStreamInput == nil { changed() }
    }

    private func endStream(_ id: SessionID) {
        streamBatches.removeValue(forKey: id)?.cancel()
        pendingStreams[id] = nil
        unshownStreams[id] = nil
    }

    // MARK: Eventos

    private func handle(_ event: AgentEvent, session id: SessionID, userMessageID: UUID, selection: AgentSelection,
                        accepted: inout Bool, agentMessageID: inout UUID?) {
        guard var s = session(id) else { return }
        var notices: [SessionNotice] = []
        func setUserState(_ state: Message.State) {
            if let i = s.messages.firstIndex(where: { $0.id == userMessageID }) { s.messages[i].state = state }
        }
        func finishTiming(_ outcome: TurnTiming.Outcome) {
            if let i = s.messages.firstIndex(where: { $0.id == userMessageID }) {
                s.messages[i].turnTiming?.finish(outcome, at: Date())
            }
        }
        let wasAccepted = accepted
        /// Antes do aceite, o texto enviado pelo campo volta a ele.
        func returnDraftIfRefused() {
            guard !wasAccepted, draftHandoffs.remove(userMessageID) != nil,
                  let text = s.messages.first(where: { $0.id == userMessageID })?.text else { return }
            restoreDraft(&s, text: text)
        }
        /// O agente nem recebeu o pedido de implementar: o plano volta a esperar a decisão.
        func reopenPlanIfRefused() {
            guard !wasAccepted, s.planProposal?.implementationMessageID == userMessageID else { return }
            s.planProposal?.implementationMessageID = nil
            s.reopenApproval(userMessageID)
        }
        let abandoned = abandonedRuns.contains(id)
        /// Fora do refinamento, devolve o pedido como veio.
        func restricted(_ approval: ApprovalRequest) -> ApprovalRequest {
            guard s.isRefining || abandoned else { return approval }
            var approval = approval
            approval.allowsSessionApproval = false
            return approval
        }
        func stopRefining(_ phase: RequirementRefinement.Phase, _ error: NormalizedError? = nil) {
            guard s.refinement?.phase == .refining else { return }
            if !wasAccepted, s.refinement?.latestRevision != nil, s.planProposal != nil {
                s.refinement?.move(to: .reviewing) // O pedido de ajuste nem chegou: a revisão continua esperando a decisão.
                return
            }
            if !wasAccepted, s.refinement?.startMessageID == userMessageID { s.refinement?.startMessageID = nil }
            s.refinement?.move(to: phase)
            s.refinement?.error = error
        }
        func closeAgentMessage(_ state: Message.State) {
            if let mid = agentMessageID, let i = s.messages.firstIndex(where: { $0.id == mid }), s.messages[i].state == .streaming {
                s.messages[i].state = state
            }
        }
        switch event {
        case .accepted(let runID, let ref):
            accepted = true
            draftHandoffs.remove(userMessageID)
            s.activeRunID = runID
            if let i = s.messages.firstIndex(where: { $0.id == userMessageID }) { s.messages[i].runID = runID }
            noteProviderSession(&s, ref: ref, userMessageID: userMessageID, account: selection.account)
            setUserState(.completed)
            if s.refinement?.approval?.messageID == userMessageID { s.refinement?.move(to: .implementing) }
            if let sent = s.messages.first(where: { $0.id == userMessageID }) { s.referencePicks.subtract(sent.contextSnapshot.map(\.id)) }
            s.draft = s.draft.trimmingCharacters(in: .whitespacesAndNewlines) == s.messages.first(where: { $0.id == userMessageID && $0.isTyped })?.text ? "" : s.draft
            // A mensagem que esperou um turno do agente é aceita de novo no turno dela.
            if !wasAccepted, let text = s.messages.first(where: { $0.id == userMessageID && $0.isTyped })?.text { s.promptHistory.append(text) }
            s.status = .running
        case .delivery(let step):
            noteDelivery(&s, step, userMessageID: userMessageID)
        case .textDelta:
            break // Chega por `receiveChunk` e entra na sessão em `publishStream`.
        case .messageCompleted(let text):
            if let mid = agentMessageID, let i = s.messages.firstIndex(where: { $0.id == mid }) {
                s.messages[i].text = text
                s.messages[i].state = .completed
            } else {
                s.messages.append(Message(role: .agent, text: text, state: .completed, selection: selection, runID: s.activeRunID))
            }
            agentMessageID = nil
        case .question(let text):
            openQuestions.insert(id)
            closeAgentMessage(.completed)
            agentMessageID = nil
            s.messages.append(Message(role: .agent, text: text, selection: selection, runID: s.activeRunID))
            s.status = .awaitingAction
        case .approvalRequested(let request):
            let approval = restricted(request)
            s.pendingApprovals.append(approval)
            s.status = .awaitingAction
            notices.append(.approval(approval, session: s))
        case .questionRequested(let question):
            s.pendingQuestions.append(question)
            if question.isBlocking {
                // O texto depois da resposta fica numa mensagem nova, abaixo dela.
                closeAgentMessage(.completed)
                agentMessageID = nil
                s.status = .awaitingAction
            }
            notices.append(.question(question, session: s))
        case .subagent(let info):
            s.trackSubagent(info)
        case .subagentEvent(let subagentID, let inner):
            switch inner {
            case .activityStarted(var item):
                item.subagentID = subagentID
                if item.runID == nil { item.runID = s.activeRunID }
                s.startActivity(item)
            case .activityUpdated(let update):
                s.updateActivity(update)
            case .activityCompleted(var update):
                if update.state == nil || update.state == .running { update.state = .completed }
                s.updateActivity(update)
            case .approvalRequested(let request):
                var approval = restricted(request)
                approval.subagentID = subagentID
                s.pendingApprovals.append(approval)
                s.status = .awaitingAction
                notices.append(.approval(approval, session: s))
            default:
                break
            }
        case .activityStarted(var item):
            // Texto que chegou antes da ação fica numa mensagem própria, acima dela.
            closeAgentMessage(.completed)
            agentMessageID = nil
            if item.runID == nil { item.runID = s.activeRunID }
            s.startActivity(item)
        case .activityUpdated(let update):
            s.updateActivity(update)
        case .activityCompleted(var update):
            if update.state == nil || update.state == .running { update.state = .completed }
            s.updateActivity(update)
        case .usageUpdated, .usageLimitsUpdated:
            break // Chegam por `receiveChunk`.
        case .planUpdated(var plan):
            if plan.runID == nil { plan.runID = s.activeRunID }
            s.plan = plan
        case .planProposed(let text):
            closeAgentMessage(.completed)
            agentMessageID = nil
            if s.isRefining {
                s.receiveRefinementPlan(text, selection: selection)
            } else {
                s.proposePlan(text, selection: selection)
                if abandoned { s.planProposal = nil }
            }
        case .sessionInfo(let info):
            if s.selection.account == selection.account {
                s.runtimeInfo = (s.runtimeInfo ?? RuntimeSessionInfo()).merged(with: info)
            } else {
                s.updateBinding(selection.account) { $0.runtimeInfo = ($0.runtimeInfo ?? RuntimeSessionInfo()).merged(with: info) }
            }
        case .goalUpdated(let goal):
            s.goal = goal
        case .checkpoint(let point):
            // A resposta do turno é a última mensagem do agente deste run.
            if let i = s.messages.lastIndex(where: { $0.role == .agent && (agentMessageID == nil || $0.id == agentMessageID || $0.runID == s.activeRunID) }) {
                s.messages[i].providerCheckpoint = point
            }
        case .providerNotice(let notice):
            let text = notice.level == .warning ? AppText("notice.agentWarning", "Aviso do agente: \(notice.text)", notice.text) : notice.text
            if s.messages.last?.text != text.source {
                s.messages.append(Message(notice: text, runID: s.activeRunID))
            }
        case .completed:
            if accepted { succeededRuns.insert(id) }
            // Terminar o turno confirma que a mensagem chegou, mesmo num agente que não informa a entrega.
            noteDelivery(&s, .received, userMessageID: userMessageID)
            finishTiming(.completed)
            closeAgentMessage(.completed)
            if runtimeFor(run: id)?.runtimeCapabilities.turnIsCheckpoint == true, let run = s.activeRunID,
               let i = s.messages.lastIndex(where: { $0.role == .agent && $0.runID == run }), s.messages[i].providerCheckpoint == nil {
                s.messages[i].providerCheckpoint = run.rawValue
            }
            s.closeRunningActivities(runID: s.activeRunID, state: .completed)
            setUserState(.completed)
            if s.pendingQuestions.contains(where: \.isBlocking) { openQuestions.insert(id) }
            s.pendingQuestions.removeAll(where: \.isBlocking)
            if s.status != .awaitingAction || s.pendingApprovals.isEmpty { s.status = .completed }
            if s.refinement?.phase == .refining {
                s.noteRefinementReply(s.messages.last { $0.role == .agent && $0.runID == s.activeRunID }?.text)
            }
            s.activeRunID = nil
            s.runStartedAt = nil
        case .failed(let failure):
            // O erro fica salvo na conversa, então sai sem a pasta e a identidade da conta.
            let error = accounts?.redacting(failure, for: selection.account) ?? failure
            finishTiming(.failed)
            closeAgentMessage(.failed)
            s.closeRunningActivities(runID: s.activeRunID, state: .failed)
            let undelivered = closeDelivery(&s, userMessageID: userMessageID, accepted: accepted, cancelled: false)
            setUserState(accepted && !undelivered ? .completed : .failed)
            returnDraftIfRefused()
            reopenPlanIfRefused()
            s.status = .failed
            s.lastError = error
            stopRefining(.failed, error)
            notices.append(SessionNotice(sessionID: id, kind: .failed, title: AppText("core.failedTitle", "Falhou: \(s.title)", s.titleText), body: error.shownMessage))
            s.activeRunID = nil
            s.runStartedAt = nil
            s.pendingApprovals = []
            s.pendingQuestions = []
        case .cancelled:
            finishTiming(.interrupted)
            closeAgentMessage(.cancelled)
            s.closeRunningActivities(runID: s.activeRunID, state: .declined)
            _ = closeDelivery(&s, userMessageID: userMessageID, accepted: accepted, cancelled: true)
            setUserState(accepted ? .completed : .cancelled)
            returnDraftIfRefused()
            reopenPlanIfRefused()
            // No refinamento, quem retoma é o cartão: a sessão continua utilizável, e a fila espera.
            if s.isRefining { abandonedRuns.insert(id) }
            s.status = s.isRefining || abandoned ? .available : .paused
            stopRefining(.interrupted)
            s.activeRunID = nil
            s.runStartedAt = nil
            s.pendingApprovals = []
            s.pendingQuestions = []
            s.messages.append(Message(notice: AppText("core.runInterrupted", "Execução interrompida.")))
        }
        s.updatedAt = Date()
        replace(s)
        for notice in notices { onNotice?(notice) }
    }

    @ObservationIgnored private var suggestionRuns: Set<SessionID> = []

    /// Depois de um turno concluído, pega a sugestão do próximo prompt (texto fantasma no compositor vazio).
    private func fetchSuggestion(_ id: SessionID, runtime: any AgentRuntimePort) {
        Task { [weak self] in
            guard let suggestion = await runtime.promptSuggestion(sessionID: id)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !suggestion.isEmpty, let self else { return }
            guard self.runTasks[id] == nil, let s = self.session(id), s.draft.isEmpty, s.queuedMessages.isEmpty else { return }
            self.mutate(id) { $0.promptSuggestion = suggestion }
        }
    }

    private func finishRun(_ id: SessionID, userMessageID: UUID) {
        let inSequence = session(id)?.isRunningSequence == true
        let succeeded = succeededRuns.remove(id) != nil
        if suggestionRuns.remove(id) != nil, !inSequence, session(id)?.status == .completed, let runtime = runRuntimes[id],
           session(id)?.queuedMessages.isEmpty == true {
            fetchSuggestion(id, runtime: runtime)
        }
        let account = runSelections[id]?.account
        releaseRun(id)
        let holdsQueue = abandonedRuns.remove(id) != nil
        mutate(id) { s in
            settleHandoff(&s, account: account)
            if let index = s.messages.firstIndex(where: { $0.id == userMessageID }),
               s.messages[index].turnTiming?.outcome == nil {
                s.messages[index].turnTiming?.finish(.interrupted, at: Date())
                s.closeRunningActivities(runID: s.activeRunID, state: .declined)
                s.activeRunID = nil
            }
            s.runStartedAt = nil
            switch s.refinement?.phase {
            case .refining?: s.refinement?.move(to: .interrupted)
            case .implementing?: s.refinement?.move(to: .finished)
            // O agente encerrou sem aceitar o pedido de implementar.
            case .reviewing?:
                if s.refinement?.approval?.messageID == userMessageID { s.planProposal?.implementationMessageID = nil }
                s.reopenApproval(userMessageID)
            default: break
            }
            s.pendingQuestions.removeAll(where: \.isBlocking)
            if s.status == .running || (s.status == .awaitingAction && s.pendingApprovals.isEmpty && s.activeRunID == nil) {
                s.status = .completed
            }
        }
        if !inSequence, let s = session(id), s.status == .completed {
            onTurnCompleted?(id)
            if !s.isAwaitingBackground { conclude(id) }
        }
        if session(id)?.backgroundWork?.tasks.isEmpty == true { waitForResume(id) }
        if inSequence, !succeeded { sequenceTurnEnded(id, succeeded: false) }
        if startWaitingTurn(id) { return }
        if inSequence { return sequenceTurnEnded(id, succeeded: true) }
        // A fila só anda depois de um turno concluído; após falha ou interrupção, espera o usuário.
        guard !holdsQueue else { return }
        advanceQueue(id)
    }

    private func releaseRun(_ id: SessionID) {
        runTasks[id] = nil
        runRuntimes[id] = nil
        runSelections[id] = nil
        streamingMessage[id] = nil
        deliveries[id] = nil
        endStream(id)
        pendingCancel.remove(id)
        endingRuns.remove(id)
    }

    /// O runtime entregou este turno à execução do usuário: aqui não aconteceu nada.
    private func finishEmptyRun(_ id: SessionID) {
        releaseRun(id)
        if session(id)?.backgroundWork?.tasks.isEmpty == true { waitForResume(id) }
        if startWaitingTurn(id) { return }
        if session(id)?.isRunningSequence == true { return sequenceTurnEnded(id, succeeded: true) }
        advanceQueue(id)
    }

    private func startWaitingTurn(_ id: SessionID) -> Bool {
        guard let next = waitingTurns.removeValue(forKey: id), session(id) != nil else { return false }
        startAgentTurn(id, runtime: next.runtime, events: next.events, selection: next.selection)
        return true
    }

    /// O trabalho terminou, sem nada em segundo plano: avisa o usuário e a sessão que delegou.
    func conclude(_ id: SessionID) {
        guard let s = session(id) else { return }
        let last = s.messages.last { $0.role == .agent }.map { AppText.verbatim(String($0.text.prefix(200))) } ?? AppText("core.theAgentFinishedTheTurn", "O agente terminou o turno.")
        onNotice?(SessionNotice(sessionID: id, kind: .completed, title: s.awaitsPlanDecision ? AppText("notice.planReady", "Plano pronto: \(s.title)", s.titleText) : AppText("notice.completed", "Concluída: \(s.title)", s.titleText), body: last))
        reportDelegationResult(id)
    }

    func advanceQueue(_ id: SessionID) {
        // A sequência ocupa a vez inteira; interrompida, espera a pessoa.
        guard session(id)?.commandSequence == nil else { return }
        // Comandos locais (ex.: `/clear`) rodam na hora e a fila segue para o próximo item.
        while let s = session(id), s.status == .completed || s.status == .available, runTasks[id] == nil,
              let next = s.queuedMessages.first {
            mutate(id) { $0.queuedMessages.removeFirst() }
            // No mesmo agente e conta, valem o modelo e o esforço de agora; noutro, os de quando a mensagem foi escrita.
            let destination = next.selection.flatMap { $0.account == s.selection.account ? nil : $0 }
            if var sequence = next.sequence {
                sequence.selection = destination ?? s.selection
                if !beginSequence(id, sequence, queued: next) { enqueue(id, next, atFront: true) }
                return
            }
            switch dispatch(id, text: next.text, context: next.context, attachments: next.attachmentList, selection: destination) {
            case .local: continue
            case .turn:
                if let sent = session(id)?.messages.last(where: { $0.role == .user }), unsentTurns.contains(sent.id) {
                    queuedTurns[sent.id] = next
                }
                return
            case .rejected:
                enqueue(id, next, atFront: true)
                return
            }
        }
    }

    private func defaultSelection() -> AgentSelection {
        if let current = selectedSession?.selection, accounts?.isRemoved(current.account) != true { return current }
        // Sem conversa aberta, cada agente entra com a conta padrão dele.
        let models = catalog.filter { model in
            model.isAvailable && (model.accountID ?? .main) == (accounts?.defaultAccount(of: model.providerID) ?? .main)
        }
        if let model = models.first(where: \.isDefault) ?? models.first ?? catalog.first(where: \.isAvailable) {
            return AgentSelection(providerID: model.providerID, accountID: model.accountID, modelID: model.id, effort: model.defaultEffort)
        }
        return AgentSelection(providerID: ConnectorID("codex"), modelID: "")
    }

    /// O que uma mudança pode ter afetado nas telas.
    enum Change {
        /// Qualquer coisa: a projeção compara tudo e publica só o que mudou.
        case all
        /// Nada na conversa: rascunho e ajustes.
        case info
        /// Só acréscimo ao texto de uma mensagem ou à saída de atividades que já existem.
        case stream(message: UUID?, activities: [String])
    }

    func mutate(_ id: SessionID, _ change: Change = .all, _ body: (inout AgentSession) -> Void) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        let previousStatus = SessionOrganizer.eventStatus(sessions[i])
        body(&sessions[i])
        recordSidebarEvent(at: i, previousStatus: previousStatus)
        sessions[i].updatedAt = Date()
        sync(at: i, change)
        changed()
    }

    private func replace(_ s: AgentSession) {
        guard let i = sessions.firstIndex(where: { $0.id == s.id }) else { return }
        let previousStatus = SessionOrganizer.eventStatus(sessions[i])
        sessions[i] = s
        recordSidebarEvent(at: i, previousStatus: previousStatus)
        sync(at: i, .all)
        changed()
    }

    private func recordSidebarEvent(at index: Int, previousStatus: SessionStatus?) {
        let currentStatus = SessionOrganizer.eventStatus(sessions[index])
        guard previousStatus != currentStatus else { return }
        sessions[index].sidebarEventAt = currentStatus == nil ? nil : now()
    }

    // MARK: Projeções

    private func sync(at index: Int, _ change: Change) {
        let session = _sessions[index]
        guard let projection = projections[session.id] else { return }
        switch change {
        case .all:
            projection.syncAll(session)
            unshownStreams[session.id] = nil
            searchRevision += 1
        case .info: projection.syncInfo(session)
        case .stream(let message, let activities):
            projection.syncStream(session, message: message, activities: activities)
            if message != nil { searchRevision += 1 }
        }
        if lastTouched != session.id {
            lastTouched = session.id
            orderRevision += 1
        }
    }

    /// Acompanha a entrada e a saída de sessões. `refreshing` são as que também mudaram de conteúdo (`nil`: todas).
    private func syncList(refreshing: Set<SessionID>?) {
        let ids = _sessions.map(\.id)
        for session in _sessions {
            if let projection = projections[session.id] {
                if refreshing?.contains(session.id) ?? true { projection.syncAll(session) }
            } else {
                // `_sessions` não registra a tela que pede a conversa como leitora de todas as sessões.
                let projection = SessionProjection(session, isRunning: runTasks[session.id] != nil, hidesActivity: hidesActivity) {
                    [weak self] id in self?._sessions.first { $0.id == id }
                }
                projection.revealPacing = revealPacing
                projections[session.id] = projection
            }
        }
        if projections.count != ids.count {
            let kept = Set(ids)
            projections = projections.filter { kept.contains($0.key) }
        }
        if sessionIDs != ids { sessionIDs = ids }
        lastTouched = nil
        orderRevision += 1
        searchRevision += 1
    }

    /// Mensagens de uma sessão para a busca. Quem lê é avisado por `searchRevision`, não a cada tecla.
    func searchableMessages() -> [SessionID: [Message]] {
        _ = searchRevision
        return Dictionary(_sessions.map { ($0.id, $0.messages) }, uniquingKeysWith: { first, _ in first })
    }

    /// Data exata da última mudança de cada sessão, sem registrar a tela como leitora.
    func updatedAt(_ id: SessionID) -> Date? { projections[id]?.updatedAt }

    private func changed() { onChange?() }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
