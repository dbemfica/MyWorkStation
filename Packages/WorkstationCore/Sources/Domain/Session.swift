import Foundation

/// Estado de uma sessão de agente. Cada caso tem rótulo e ícone próprios na interface.
public enum SessionStatus: String, CaseIterable, Sendable, Codable {
    case available
    case running
    case awaitingAction
    case paused
    case completed
    case failed

    public var isActive: Bool { self == .running || self == .awaitingAction }
}

extension ContextItem {
    /// Citação de uma resposta do agente, com comentário opcional.
    public static func quote(_ text: String, comment: String? = nil) -> ContextItem {
        let flat = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        let short = flat.count > 60 ? String(flat.prefix(60)) + "…" : flat
        return ContextItem(kind: .quote, source: nil, title: "Citação: \(short)", externalID: nil, scope: text,
                           comment: comment?.isEmpty == true ? nil : comment)
    }
}

public struct ContextItem: Hashable, Sendable, Codable, Identifiable {
    public enum Kind: String, Sendable, Codable, CaseIterable {
        case workItem, issue, repository, pullRequest, pipeline, thread, file, note
        /// Trecho citado de uma resposta (`scope` guarda o texto).
        case quote
    }
    public var id: UUID
    public var kind: Kind
    public var source: ConnectorID?
    public var title: String
    public var externalID: String?
    public var scope: String?
    public var isAvailable: Bool
    public var unavailableReason: String?
    /// Comentário do usuário sobre o item (ex.: sobre uma citação).
    public var comment: String?

    public init(id: UUID = UUID(), kind: Kind, source: ConnectorID?, title: String, externalID: String?, scope: String?,
                isAvailable: Bool = true, unavailableReason: String? = nil, comment: String? = nil) {
        self.comment = comment
        self.id = id
        self.kind = kind
        self.source = source
        self.title = title
        self.externalID = externalID
        self.scope = scope
        self.isAvailable = isAvailable
        self.unavailableReason = unavailableReason
    }
}

public struct Message: Hashable, Sendable, Codable, Identifiable {
    public enum Role: String, Sendable, Codable { case user, agent, system }
    public enum State: String, Sendable, Codable { case sending, streaming, completed, failed, cancelled }

    public var id: UUID
    public var role: Role
    public var text: String
    public var createdAt: Date
    public var state: State
    /// Agente e modelo efetivamente usados neste envio.
    public var selection: AgentSelection?
    /// Instantâneo do contexto enviado com a mensagem.
    public var contextSnapshot: [ContextItem]
    public var runID: RunID?
    /// Marcas do turno, guardadas na mensagem que o iniciou.
    public var turnTiming: TurnTiming?
    /// Marca mensagens de sistema com papel estrutural (ex.: divisor "Nova sessão").
    public var marker: Marker?
    /// Ponto da sessão do provedor ao fim desta resposta (turno do Codex, mensagem do Claude Code),
    /// usado para rebobinar ou bifurcar a partir daqui.
    public var providerCheckpoint: String?
    /// Imagens e textos colados enviados com a mensagem (`attachmentList`).
    public var attachments: [Attachment]?
    /// Instrução que foi ao agente quando a conversa mostra outro texto (comando personalizado).
    public var delivered: String?
    /// Etapa automática de um comando personalizado.
    public var step: CommandStepMark?
    /// Comando digitado que abriu uma sequência. Não vai ao agente: quem vai são as etapas.
    public var startsSequence: Bool?
    /// Aviso escrito pelo app: a tela mostra no idioma da interface. `text` guarda o texto fonte.
    public private(set) var notice: AppText?

    public enum Marker: String, Sendable, Codable {
        /// `/clear`: a partir daqui o provedor começa uma sessão nova.
        case newProviderSession
    }

    public init(id: UUID = UUID(), role: Role, text: String, createdAt: Date = Date(), state: State = .completed,
                selection: AgentSelection? = nil, contextSnapshot: [ContextItem] = [], runID: RunID? = nil,
                marker: Marker? = nil) {
        self.marker = marker
        self.id = id
        self.role = role
        self.text = text
        self.createdAt = createdAt
        self.state = state
        self.selection = selection
        self.contextSnapshot = contextSnapshot
        self.runID = runID
    }

    /// Aviso do app na conversa.
    public init(notice: AppText, createdAt: Date = Date(), marker: Marker? = nil, runID: RunID? = nil) {
        self.init(role: .system, text: notice.source, createdAt: createdAt, runID: runID, marker: marker)
        if !notice.key.isEmpty { self.notice = notice }
    }

    /// Troca o aviso no lugar: o item da conversa continua o mesmo.
    public mutating func replaceNotice(_ notice: AppText) {
        text = notice.source
        self.notice = notice.key.isEmpty ? nil : notice
    }
}

public struct SubagentInfo: Hashable, Sendable, Codable, Identifiable {
    public var id: String
    public var title: String
    public var status: SessionStatus
    /// Nome dado pelo app, quando o agente não informou um. `title` guarda o texto fonte.
    public private(set) var appTitle: AppText?

    public static let unnamed = AppText("activity.subagent", "Subagente")

    public init(id: String, title: String, status: SessionStatus) {
        self.id = id
        self.title = title
        self.status = status
    }

    public init(id: String, title: AppText, status: SessionStatus) {
        self.init(id: id, title: title.source, status: status)
        appTitle = title.ownText
    }

    mutating func keepTitle(of other: SubagentInfo) {
        title = other.title
        appTitle = other.appTitle
    }
}

/// Turno que chamou um subagente e quando ele trabalhou.
public struct SubagentRun: Hashable, Sendable, Codable {
    public var runID: RunID?
    public var startedAt: Date
    public var completedAt: Date?
    public init(runID: RunID?, startedAt: Date, completedAt: Date? = nil) {
        self.runID = runID
        self.startedAt = startedAt
        self.completedAt = completedAt
    }
}

public struct ApprovalRequest: Hashable, Sendable, Codable, Identifiable {
    /// Pedido cujo resumo é texto do app.
    public init(id: String, runID: RunID, summary: AppText, detail: String?, allowsSessionApproval: Bool? = nil, subagentID: String? = nil) {
        self.init(id: id, runID: runID, summary: summary.source, detail: detail, allowsSessionApproval: allowsSessionApproval, subagentID: subagentID)
        if !summary.key.isEmpty { summaryText = summary }
    }

    public var shownSummary: AppText { summaryText ?? .verbatim(summary) }

    public var id: String
    public var runID: RunID
    public var summary: String
    /// Resumo escrito pelo app; `summary` guarda o texto fonte.
    public private(set) var summaryText: AppText?
    public var detail: String?
    public var allowsSessionApproval: Bool?
    /// Subagente que pediu a aprovação, quando não é o agente principal.
    public var subagentID: String?
    public init(id: String, runID: RunID, summary: String, detail: String?, allowsSessionApproval: Bool? = nil,
                subagentID: String? = nil) {
        self.subagentID = subagentID
        self.id = id
        self.runID = runID
        self.summary = summary
        self.detail = detail
        self.allowsSessionApproval = allowsSessionApproval
    }
}

public enum ApprovalDecision: String, Sendable, Codable, Hashable { case approve, approveForSession, decline }

/// De onde veio o título. Só o que o app escreveu muda com o idioma; sem origem (estado antigo), ele é literal.
public indirect enum SessionTitleOrigin: Hashable, Sendable, Codable {
    /// Título padrão, trocado pela primeira mensagem.
    case provisional
    /// Tirado da mensagem ou gerado por um agente.
    case generated
    /// Digitado pela pessoa.
    case explicit
    case copy(of: String, origin: SessionTitleOrigin?)

    public static func text(_ title: String, _ origin: SessionTitleOrigin?) -> AppText {
        switch origin {
        case .provisional: AppText("session.defaultTitle", title)
        case .copy(let original, let origin): AppText("session.copyTitle", title, text(original, origin))
        case .generated, .explicit, nil: .verbatim(title)
        }
    }
}

public struct AgentSession: Hashable, Sendable, Codable, Identifiable {
    public static let defaultTitle = "Nova sessão"

    public var id: SessionID
    public var title: String { didSet { if title != oldValue { titleOrigin = nil } } }
    /// Mude junto com o título, por `setTitle`.
    public private(set) var titleOrigin: SessionTitleOrigin?
    public var project: String
    public var projectID: ProjectID?
    public var workingDirectory: String?
    public var selection: AgentSelection
    public var status: SessionStatus
    public var messages: [Message]
    public var draft: String
    public var context: [ContextItem]
    public var promptHistory: [String]
    public var subagents: [SubagentInfo]
    /// Turno e horários de cada subagente, pelo id. Sessões antigas não têm este registro.
    public var subagentRuns: [String: SubagentRun]
    public var pendingApprovals: [ApprovalRequest]
    /// Perguntas do agente à espera de resposta.
    public var pendingQuestions: [QuestionRequest]
    public var activeRunID: RunID?
    /// Quando o turno atual começou (cronômetro do card); `nil` fora de execução.
    public var runStartedAt: Date?
    /// Última vez que o usuário abriu a sessão; separa "Concluído" e "Acordou" do que já foi visto.
    public var lastVisitedAt: Date?
    /// Sessão nativa de cada conta que já trabalhou aqui, no máximo uma por conta.
    public var bindings: [ProviderSessionBinding]
    /// Últimas entregas de histórico, da mais antiga à mais nova.
    public var handoffs: [HandoffRecord]
    /// Cresce quando o histórico deixa de valer (limpar, editar, mudar de pasta): o que foi pedido antes não altera o contexto de depois.
    public var contextGeneration: Int
    public var lastError: NormalizedError?
    public var createdAt: Date
    public var updatedAt: Date
    /// Quando a sessão concluiu, falhou ou passou a aguardar ação.
    public var sidebarEventAt: Date?
    /// Atividade do agente (comandos, arquivos, ferramentas…), intercalada com as mensagens.
    public var activities: [ActivityItem]
    /// Último plano publicado pelo agente.
    public var plan: AgentPlan?
    /// Uso de tokens por turno.
    public var usageRecords: [UsageRecord]
    /// Último estado da janela de contexto informado pelo runtime.
    public var contextUsage: TokenUsage?
    /// O que o runtime de fato usa (modelo, pasta, permissões, versão).
    public var runtimeInfo: RuntimeSessionInfo?
    /// Modo de permissão pedido para os próximos turnos.
    public var permissionMode: PermissionMode
    /// Modo de planejamento: o agente propõe um plano e não altera o projeto. Independe de `permissionMode`.
    public var isPlanning: Bool
    /// Último plano proposto, até ser descartado ou substituído.
    public var planProposal: PlanProposal?
    /// Refinamento de um card, até ser substituído ou encerrado.
    public var refinement: RequirementRefinement?
    /// Itens de `context` escolhidos no menu `#` desde o último envio aceito.
    public var referencePicks: Set<UUID> = []
    /// Mensagens que esperam o fim do turno, na ordem de envio.
    public var queuedMessages: [QueuedMessage]
    /// Comando personalizado em execução ou interrompido, até o próximo envio.
    public var commandSequence: CommandSequence?
    /// Objetivo que o agente persegue entre turnos (`/goal`).
    public var goal: SessionGoal?
    /// Sessão do provedor a bifurcar no próximo turno (`/fork`), enquanto não há uma própria.
    public var forkSourceRef: String?
    /// Último turno da origem incluído na bifurcação.
    public var forkSourceRunID: RunID?
    /// Última mensagem que a sessão de origem conhecia; `nil` quando ela conhecia todas as copiadas.
    public var forkSourceThrough: UUID?
    /// O próximo turno leva ao agente um resumo do histórico (troca de agente ou rebobinar sem suporte).
    public var pendingHandoff: Bool
    /// Próximo prompt sugerido pelo agente ao fim do turno (texto fantasma no compositor).
    public var promptSuggestion: String?
    /// Anexos do compositor, enviados com a próxima mensagem.
    public var draftAttachments: [Attachment]
    /// Pontos de restauração dos arquivos, um por turno, do mais antigo ao mais novo.
    public var fileCheckpoints: [FileCheckpoint]
    /// Worktree próprio, quando a sessão foi criada em um.
    public var worktree: SessionWorktree?
    /// Pull request aberto a partir da sessão.
    public var linkedPullRequest: LinkedPullRequest?
    /// Issue que originou a sessão.
    public var linkedIssue: LinkedIssue?
    /// Arquivada: fora da lista até ser restaurada.
    public var archivedAt: Date?
    /// Adiada até este horário; volta à lista sozinha.
    public var snoozedUntil: Date?
    /// Regra que conclui e arquiva a sessão sozinha.
    public var completionRule: SessionCompletionRule?
    /// Grupo de execuções paralelas da mesma tarefa.
    public var parallelGroupID: UUID?
    /// Sessão que delegou esta tarefa.
    public var delegation: SessionDelegation?
    /// Visão só de leitura (ex.: subagente); não persiste.
    public var isReadOnly = false
    /// Tarefas em segundo plano do agente; não persiste, porque elas morrem com o app.
    public var backgroundWork: BackgroundWork?

    /// Máximo de atividades guardadas por sessão; as mais antigas saem primeiro.
    public static let activityLimit = 2000

    public init(id: SessionID = SessionID(), title: String, project: String, workingDirectory: String? = nil,
                selection: AgentSelection, status: SessionStatus = .available, projectID: ProjectID? = nil) {
        self.id = id
        self.title = title
        self.project = project
        self.projectID = projectID
        self.workingDirectory = workingDirectory
        self.selection = selection
        self.status = status
        self.messages = []
        self.draft = ""
        self.context = []
        self.promptHistory = []
        self.subagents = []
        self.subagentRuns = [:]
        self.pendingApprovals = []
        self.pendingQuestions = []
        self.activeRunID = nil
        self.bindings = []
        self.handoffs = []
        self.contextGeneration = 0
        self.lastError = nil
        self.createdAt = Date()
        self.updatedAt = Date()
        self.activities = []
        self.plan = nil
        self.usageRecords = []
        self.contextUsage = nil
        self.runtimeInfo = nil
        self.permissionMode = .supervised
        self.isPlanning = false
        self.planProposal = nil
        self.queuedMessages = []
        self.goal = nil
        self.forkSourceRef = nil
        self.forkSourceRunID = nil
        self.forkSourceThrough = nil
        self.pendingHandoff = false
        self.promptSuggestion = nil
        self.draftAttachments = []
        self.fileCheckpoints = []
        self.worktree = nil
        self.linkedPullRequest = nil
        self.linkedIssue = nil
    }

    /// Título para mostrar.
    public var titleText: AppText { SessionTitleOrigin.text(title, titleOrigin) }

    /// Ainda com o título padrão. Estado antigo não guarda a origem, então vale o texto.
    public var hasDefaultTitle: Bool { titleOrigin == .provisional || (titleOrigin == nil && title == Self.defaultTitle) }

    public mutating func setTitle(_ title: String, origin: SessionTitleOrigin) {
        self.title = title
        titleOrigin = origin
    }

    /// Título tirado de um texto; sem texto, continua o padrão.
    public mutating func suggestTitle(for text: String) {
        let title = Self.suggestedTitle(for: text)
        setTitle(title, origin: title == Self.defaultTitle ? .provisional : .generated)
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, titleOrigin, project, projectID, workingDirectory, selection, status, messages, draft, context, promptHistory, subagents, subagentRuns
        case pendingApprovals, pendingQuestions, activeRunID, bindings, handoffs, contextGeneration, lastError, createdAt, updatedAt, sidebarEventAt
        case activities, plan, usageRecords, contextUsage, runtimeInfo, permissionMode, queuedMessages, commandSequence
        case isPlanning, planProposal, refinement, referencePicks
        case goal, forkSourceRef, forkSourceRunID, forkSourceThrough, pendingHandoff, promptSuggestion
        case draftAttachments, fileCheckpoints, worktree, linkedPullRequest, linkedIssue
        case runStartedAt, lastVisitedAt
        case archivedAt, snoozedUntil, completionRule, parallelGroupID, delegation
    }

    /// Campos que só estados antigos têm.
    private enum LegacyKeys: String, CodingKey { case providerSessionRef }

    /// Decodifica sessões do esquema 1 (só mensagens) e posteriores: campos novos são opcionais.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(SessionID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        titleOrigin = try? c.decodeIfPresent(SessionTitleOrigin.self, forKey: .titleOrigin)
        project = try c.decode(String.self, forKey: .project)
        projectID = try c.decodeIfPresent(ProjectID.self, forKey: .projectID)
        workingDirectory = try c.decodeIfPresent(String.self, forKey: .workingDirectory)
        selection = try c.decode(AgentSelection.self, forKey: .selection)
        status = try c.decode(SessionStatus.self, forKey: .status)
        messages = try c.decodeIfPresent([Message].self, forKey: .messages) ?? []
        draft = try c.decodeIfPresent(String.self, forKey: .draft) ?? ""
        context = try c.decodeIfPresent([ContextItem].self, forKey: .context) ?? []
        promptHistory = try c.decodeIfPresent([String].self, forKey: .promptHistory) ?? []
        subagents = try c.decodeIfPresent([SubagentInfo].self, forKey: .subagents) ?? []
        subagentRuns = try c.decodeIfPresent([String: SubagentRun].self, forKey: .subagentRuns) ?? [:]
        pendingApprovals = try c.decodeIfPresent([ApprovalRequest].self, forKey: .pendingApprovals) ?? []
        pendingQuestions = try c.decodeIfPresent([QuestionRequest].self, forKey: .pendingQuestions) ?? []
        activeRunID = try c.decodeIfPresent(RunID.self, forKey: .activeRunID)
        bindings = try c.decodeIfPresent([ProviderSessionBinding].self, forKey: .bindings) ?? []
        handoffs = try c.decodeIfPresent([HandoffRecord].self, forKey: .handoffs) ?? []
        contextGeneration = try c.decodeIfPresent(Int.self, forKey: .contextGeneration) ?? 0
        lastError = try c.decodeIfPresent(NormalizedError.self, forKey: .lastError)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        sidebarEventAt = try c.decodeIfPresent(Date.self, forKey: .sidebarEventAt)
        activities = try c.decodeIfPresent([ActivityItem].self, forKey: .activities) ?? []
        plan = try c.decodeIfPresent(AgentPlan.self, forKey: .plan)
        usageRecords = try c.decodeIfPresent([UsageRecord].self, forKey: .usageRecords) ?? []
        contextUsage = try c.decodeIfPresent(TokenUsage.self, forKey: .contextUsage)
        runtimeInfo = try c.decodeIfPresent(RuntimeSessionInfo.self, forKey: .runtimeInfo)
        permissionMode = try c.decodeIfPresent(PermissionMode.self, forKey: .permissionMode) ?? .supervised
        isPlanning = try c.decodeIfPresent(Bool.self, forKey: .isPlanning) ?? false
        planProposal = try c.decodeIfPresent(PlanProposal.self, forKey: .planProposal)
        refinement = try c.decodeIfPresent(RequirementRefinement.self, forKey: .refinement)
        referencePicks = try c.decodeIfPresent(Set<UUID>.self, forKey: .referencePicks) ?? []
        queuedMessages = try c.decodeIfPresent([QueuedMessage].self, forKey: .queuedMessages) ?? []
        commandSequence = try c.decodeIfPresent(CommandSequence.self, forKey: .commandSequence)
        goal = try c.decodeIfPresent(SessionGoal.self, forKey: .goal)
        forkSourceRef = try c.decodeIfPresent(String.self, forKey: .forkSourceRef)
        forkSourceRunID = try c.decodeIfPresent(RunID.self, forKey: .forkSourceRunID)
        forkSourceThrough = try c.decodeIfPresent(UUID.self, forKey: .forkSourceThrough)
        pendingHandoff = try c.decodeIfPresent(Bool.self, forKey: .pendingHandoff) ?? false
        promptSuggestion = try c.decodeIfPresent(String.self, forKey: .promptSuggestion)
        draftAttachments = try c.decodeIfPresent([Attachment].self, forKey: .draftAttachments) ?? []
        fileCheckpoints = try c.decodeIfPresent([FileCheckpoint].self, forKey: .fileCheckpoints) ?? []
        worktree = try c.decodeIfPresent(SessionWorktree.self, forKey: .worktree)
        linkedPullRequest = try c.decodeIfPresent(LinkedPullRequest.self, forKey: .linkedPullRequest)
        linkedIssue = try c.decodeIfPresent(LinkedIssue.self, forKey: .linkedIssue)
        runStartedAt = try c.decodeIfPresent(Date.self, forKey: .runStartedAt)
        lastVisitedAt = try c.decodeIfPresent(Date.self, forKey: .lastVisitedAt)
        archivedAt = try c.decodeIfPresent(Date.self, forKey: .archivedAt)
        snoozedUntil = try c.decodeIfPresent(Date.self, forKey: .snoozedUntil)
        completionRule = try c.decodeIfPresent(SessionCompletionRule.self, forKey: .completionRule)
        parallelGroupID = try c.decodeIfPresent(UUID.self, forKey: .parallelGroupID)
        delegation = try c.decodeIfPresent(SessionDelegation.self, forKey: .delegation)
        // Havia uma referência só, apagada a cada troca: ela é da conta selecionada, que conhecia a conversa inteira.
        if bindings.isEmpty, let ref = try decoder.container(keyedBy: LegacyKeys.self).decodeIfPresent(String.self, forKey: .providerSessionRef) {
            providerSessionRef = ref
        }
    }

    // MARK: Pedidos ao usuário

    /// Volta a trabalhar quando não resta aprovação nem pergunta segurando o turno.
    public mutating func resumeIfAnswered() {
        if pendingApprovals.isEmpty, !pendingQuestions.contains(where: \.isBlocking), status == .awaitingAction { status = .running }
    }

    // MARK: Linha do tempo

    /// Mensagens intercaladas com a atividade, na ordem em que aconteceram. Cada atividade
    /// aparece depois da mensagem que existia quando ela começou.
    public var timeline: [TimelineEntry] {
        var byAnchor: [UUID?: [ActivityItem]] = [:]
        for item in activities { byAnchor[item.afterMessageID, default: []].append(item) }
        let known = Set(messages.map(\.id))
        var entries: [TimelineEntry] = (byAnchor[nil] ?? []).map(TimelineEntry.activity)
        // Atividades cuja mensagem âncora não existe mais vão para o início, sem se perder.
        for (anchor, items) in byAnchor { if let anchor, !known.contains(anchor) { entries += items.map(TimelineEntry.activity) } }
        for message in messages {
            entries.append(.message(message))
            entries += (byAnchor[message.id] ?? []).map(TimelineEntry.activity)
        }
        return entries
    }

    // MARK: Rebobinar

    /// Remove a mensagem do usuário e tudo depois dela; devolve a mensagem removida.
    /// A atividade ancorada nas mensagens removidas sai junto.
    @discardableResult
    public mutating func rewind(toBefore messageID: UUID) -> Message? {
        guard let index = messages.firstIndex(where: { $0.id == messageID }), messages[index].isTyped else { return nil }
        let removed = messages[index]
        let gone = Set(messages[index...].map(\.id))
        // Só esquece quem já tinha visto o que saiu; os outros agentes continuam de onde estavam.
        let accounts = messages[index...].map { $0.role == .system ? nil : $0.selection?.account }
        let hasUnsigned = messages[index...].contains { $0.role != .system && $0.selection == nil }
        bindings.removeAll { binding in
            hasUnsigned || accounts.contains(binding.account) || [binding.confirmedThrough, binding.startedAt].contains { $0.map(gone.contains) ?? false }
        }
        contextGeneration += 1
        messages.removeSubrange(index...)
        activities.removeAll { $0.afterMessageID.map(gone.contains) ?? false }
        plan = nil
        let kept = Set(messages.map(\.id))
        planProposal = planProposal?.keeping(kept)
        keepRefinement(kept)
        return removed
    }

    /// Ponto do provedor da última resposta antes da mensagem (onde a conversa volta a seguir).
    public func checkpoint(before messageID: UUID) -> String? { checkpointMessage(before: messageID)?.providerCheckpoint }

    /// Atividade ancorada numa mensagem específica.
    public mutating func startActivityAnchored(_ item: ActivityItem, after messageID: UUID?) {
        var item = item
        item.afterMessageID = messageID
        activities.append(item)
    }

    /// Inicia (ou atualiza, se o id já existe) uma atividade, ancorada na última mensagem.
    public mutating func startActivity(_ item: ActivityItem) {
        if let i = activities.firstIndex(where: { $0.id == item.id }) {
            var merged = item
            merged.afterMessageID = activities[i].afterMessageID
            merged.startedAt = activities[i].startedAt
            merged.previewImage = item.previewImage ?? activities[i].previewImage
            if merged.output.isEmpty { merged.keepOutput(of: activities[i]) }
            activities[i] = merged
            return
        }
        var item = item
        item.afterMessageID = messages.last?.id
        activities.append(item)
        if activities.count > Self.activityLimit { activities.removeFirst(activities.count - Self.activityLimit) }
    }

    /// Acrescenta uma ação descoberta depois de outra terminar, ao lado dela, mesmo que a conversa já tenha seguido.
    /// O mesmo ID de novo soma a saída à da ação que já existe.
    public mutating func insertActivity(_ item: ActivityItem, after id: String) {
        guard let i = activities.lastIndex(where: { $0.id == id }) else { return }
        if let known = activities.firstIndex(where: { $0.id == item.id }) {
            activities[known].appendOutput("\n" + item.output)
            return
        }
        var item = item
        item.afterMessageID = activities[i].afterMessageID
        activities.insert(item, at: i + 1)
        if activities.count > Self.activityLimit { activities.removeFirst(activities.count - Self.activityLimit) }
    }

    public mutating func updateActivity(_ update: ActivityUpdate, at date: Date = Date()) {
        guard let i = activities.firstIndex(where: { $0.id == update.id }) else { return }
        activities[i].apply(update, at: date)
    }

    /// Troca a saída de um comando do usuário; `cut` avisa que o começo já tinha sido descartado.
    public mutating func setOutput(_ text: String, cut: Bool, of id: String) {
        guard let i = activities.lastIndex(where: { $0.id == id }) else { return }
        activities[i].replaceOutput(keepingEndOf: text)
        if cut { activities[i].outputTruncated = true }
    }

    /// Registra o início ou a mudança de estado de um subagente, no turno atual.
    public mutating func trackSubagent(_ info: SubagentInfo, at date: Date = Date()) {
        if let i = subagents.firstIndex(where: { $0.id == info.id }) {
            // O fim do subagente pode chegar sem título; mantém o nome já conhecido.
            var merged = info
            // Estado antigo não tem a marca, então vale também o texto.
            if info.appTitle != nil || info.title == SubagentInfo.unnamed.source { merged.keepTitle(of: subagents[i]) }
            subagents[i] = merged
        } else {
            subagents.append(info)
        }
        var run = subagentRuns[info.id] ?? SubagentRun(runID: activeRunID, startedAt: date)
        run.completedAt = info.status.isActive ? nil : run.completedAt ?? date
        subagentRuns[info.id] = run
    }

    /// Fecha subagentes que ainda constam em andamento: depois do turno, o fim deles não chega mais.
    public mutating func closeRunningSubagents(runID: RunID?, status: SessionStatus, at date: Date = Date()) {
        for i in subagents.indices where subagents[i].status.isActive {
            let id = subagents[i].id
            guard runID == nil || subagentRuns[id]?.runID == nil || subagentRuns[id]?.runID == runID else { continue }
            subagents[i].status = status
            subagentRuns[id]?.completedAt = date
        }
    }

    /// Fecha atividades e subagentes ainda em andamento de uma execução (turno terminou, falhou ou foi interrompido).
    public mutating func closeRunningActivities(runID: RunID?, state: ActivityItem.State, at date: Date = Date()) {
        for i in activities.indices where activities[i].state == .running && !activities[i].isUserCommand && (runID == nil || activities[i].runID == runID || activities[i].runID == nil) {
            activities[i].state = state
            activities[i].completedAt = date
        }
        let status: SessionStatus? = switch state {
        case .running: nil
        case .completed: .completed
        case .failed: .failed
        case .declined: .paused
        }
        if let status { closeRunningSubagents(runID: runID, status: status, at: date) }
    }

    /// Fecha os comandos do usuário que constam em andamento: ao reabrir o app, os processos não existem mais.
    public mutating func closeUserCommands(at date: Date = Date()) {
        for i in activities.indices where activities[i].state == .running && activities[i].isUserCommand {
            activities[i].state = .declined
            activities[i].completedAt = date
        }
    }

    /// Registra o uso de um turno (substitui o registro anterior da mesma execução).
    public mutating func recordUsage(_ record: UsageRecord) {
        if let i = usageRecords.firstIndex(where: { $0.runID == record.runID }) {
            usageRecords[i] = record
        } else {
            usageRecords.append(record)
        }
        guard record.usage.contextTokens != nil || record.usage.contextWindow != nil else { return }
        func merged(_ current: TokenUsage?) -> TokenUsage {
            var context = current ?? TokenUsage()
            context.contextTokens = record.usage.contextTokens ?? context.contextTokens
            context.contextWindow = record.usage.contextWindow ?? context.contextWindow
            return context
        }
        // A janela é da sessão nativa de quem fez o turno: a de outra conta não aparece no indicador da selecionada.
        let account = AgentAccountRef(record.providerID, record.accountID ?? .main)
        if account == selection.account {
            contextUsage = merged(contextUsage)
        } else {
            updateBinding(account) { $0.contextUsage = merged($0.contextUsage) }
        }
    }

    public var totalUsage: TokenUsage { usageRecords.reduce(TokenUsage()) { $0 + $1.usage } }

    public func makeUserMessage(text: String) -> Message {
        Message(role: .user, text: text, state: .sending, selection: selection, contextSnapshot: context)
    }

    public static func suggestedTitle(for text: String) -> String {
        let first = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").first.map(String.init) ?? ""
        let trimmed = first.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return defaultTitle }
        return trimmed.count > 60 ? String(trimmed.prefix(57)) + "…" : trimmed
    }
}
