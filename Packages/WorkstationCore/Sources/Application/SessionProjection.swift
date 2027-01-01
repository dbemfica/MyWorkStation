import Foundation
import Observation
import Domain

/// O que as telas leem de uma sessão, separado pelo que muda junto. A `AgentSession` continua sendo a
/// autoridade: o controlador atualiza a projeção depois de cada mudança, e cada propriedade só é publicada
/// quando o valor muda. Assim, digitar não refaz a conversa e a resposta em andamento não refaz a lista.
@MainActor
@Observable
public final class SessionProjection: Identifiable {
    public nonisolated let id: SessionID

    /// Sessão sem rascunho, mensagens, atividades, histórico de prompts nem uso, que ficam vazios aqui, e com o refinamento resumido. `updatedAt` é fixo.
    public private(set) var info: AgentSession
    public private(set) var draft: String
    /// Há texto no rascunho, sem contar espaços.
    public private(set) var hasDraft: Bool
    /// O rascunho é um comando de barra.
    public private(set) var draftIsCommand: Bool
    /// Mensagem para o agente ou comando do terminal (`!`).
    public private(set) var draftMode: DraftMode
    /// Há um turno em andamento.
    public private(set) var isRunning = false
    public private(set) var contextUsage: TokenUsage?
    /// Consumo por turno, lido só pelo relatório de uso.
    public private(set) var usageRecords: [UsageRecord]
    public private(set) var thread: ThreadContext
    /// Quanto demorou o último turno, se ele foi concluído.
    public private(set) var lastTurnDuration: TimeInterval?
    /// Cards, issues e PRs que o usuário citou na conversa.
    public private(set) var references: [SessionReference]
    /// Refinamento completo, para o cartão e a aba; `info` traz só um resumo.
    public private(set) var refinement: RequirementRefinement?
    private var signals: SessionBadgeSignals

    /// Última mudança exata, para ordenar a lista sem publicar cada tecla.
    @ObservationIgnored private(set) var updatedAt: Date
    /// O que as referências leram por último; sem mudança aqui, o texto não é analisado de novo.
    @ObservationIgnored private var referenceSource: ReferenceSource
    @ObservationIgnored private weak var liveTimeline: SessionTimeline?
    @ObservationIgnored private let source: (SessionID) -> AgentSession?
    @ObservationIgnored private var hidesActivity: Bool
    @ObservationIgnored var revealPacing = RevealPacing()
    /// Janela mais ativa entre as que mostram esta conversa.
    @ObservationIgnored private var activity = WindowActivity.focused

    private struct ReferenceSource: Equatable {
        let messages: [UUID]
        let issue: LinkedIssue?

        init(_ session: AgentSession) {
            messages = session.messages.lazy.filter(\.isTyped).map(\.id)
            issue = session.linkedIssue
        }
    }

    /// O que a conversa lê da sessão além dos blocos.
    public struct ThreadContext: Hashable, Sendable {
        public let isEmpty: Bool
        public let subagents: [SubagentInfo]
        public let checkpoints: [FileCheckpoint]
        public let approvals: [ApprovalRequest]
        public let questions: [QuestionRequest]
        /// Plano da execução mais recente, que continua visível depois do turno. Num turno concluído e sem pergunta aberta,
        /// o último passo em andamento aparece fechado; a sessão guarda o plano como o agente o enviou.
        public let plan: AgentPlan?
        /// Mensagem do plano proposto que espera a decisão do usuário.
        public let planDecision: UUID?

        init(_ session: AgentSession) {
            isEmpty = session.messages.isEmpty && !session.activities.contains(where: \.isUserCommand)
            subagents = session.subagents
            checkpoints = session.fileCheckpoints
            approvals = session.pendingApprovals
            questions = session.pendingQuestions
            planDecision = session.awaitsPlanDecision && !session.isRefining ? session.planProposal?.messageID : nil
            let lastRunID = session.messages.last { $0.runID != nil }?.runID ?? session.activities.last?.runID
            let isFinished = session.status == .completed && session.pendingQuestions.isEmpty && session.backgroundWork == nil
            plan = session.plan.flatMap { plan in
                guard !plan.steps.isEmpty, plan.runID == nil || plan.runID == session.activeRunID || plan.runID == lastRunID else { return nil }
                return isFinished ? plan.closingLastStep : plan
            }
        }

        public func subagentName(for id: String?) -> String? {
            guard let id else { return nil }
            return subagents.first { $0.id == id }?.title
        }

        public func checkpoint(for messageID: UUID) -> FileCheckpoint? { checkpoints.last { $0.messageID == messageID } }
    }

    init(_ session: AgentSession, isRunning: Bool, hidesActivity: Bool, source: @escaping (SessionID) -> AgentSession?) {
        id = session.id
        info = Self.summary(session)
        draft = session.draft
        hasDraft = Self.hasText(session.draft)
        draftIsCommand = SlashCommand.parse(session.draft) != nil
        draftMode = ShellDraft.mode(of: session.draft)
        self.isRunning = isRunning
        contextUsage = session.contextUsage
        usageRecords = session.usageRecords
        thread = ThreadContext(session)
        lastTurnDuration = session.lastTurnDuration
        updatedAt = session.updatedAt
        references = SessionReferences.mentioned(in: session)
        referenceSource = ReferenceSource(session)
        refinement = session.refinement
        signals = SessionBadgeSignals(session)
        self.hidesActivity = hidesActivity
        self.source = source
    }

    /// Conversa montada desta sessão. É criada quando uma tela a pede e solta quando nenhuma a usa.
    public var timeline: SessionTimeline? {
        if let liveTimeline { return liveTimeline }
        guard let session = source(id) else { return nil }
        let new = SessionTimeline(session, hidesActivity: hidesActivity, pacing: revealPacing, activity: activity)
        liveTimeline = new
        return new
    }

    /// Status do card, com a mesma regra de `AgentSession.badge`.
    public func badge(now: Date, connection: SessionBadgeConnection? = nil) -> SessionBadge? {
        info.badge(now: now, connection: connection, signals: signals)
    }

    /// Canto do card, com a mesma regra de `AgentSession.cardStatus`.
    public func cardStatus(now: Date, connection: SessionBadgeConnection? = nil) -> SessionCardStatus? {
        info.cardStatus(now: now, connection: connection, signals: signals, lastTurnDuration: lastTurnDuration)
    }

    // MARK: Atualização pelo controlador

    func holdTimeline() { liveTimeline?.hold() }

    func catchesUp(to new: WindowActivity) -> Bool { new.catchesUp(from: activity) }

    func setActivity(_ new: WindowActivity) {
        activity = new
        liveTimeline?.setActivity(new)
    }

    /// Tudo o que é leve: rascunho, cabeçalho, permissões, avisos e selo.
    func syncInfo(_ session: AgentSession) {
        let summary = Self.summary(session)
        if info != summary { info = summary }
        if draft != session.draft {
            draft = session.draft
            let hasDraft = Self.hasText(session.draft)
            if self.hasDraft != hasDraft { self.hasDraft = hasDraft }
            let isCommand = SlashCommand.parse(session.draft) != nil
            if draftIsCommand != isCommand { draftIsCommand = isCommand }
            let mode = ShellDraft.mode(of: session.draft)
            if draftMode != mode { draftMode = mode }
        }
        if refinement != session.refinement { refinement = session.refinement }
        syncUsage(session)
        syncDate(session)
        let signals = SessionBadgeSignals(session)
        if self.signals != signals { self.signals = signals }
        let duration = session.lastTurnDuration
        if lastTurnDuration != duration { lastTurnDuration = duration }
    }

    func syncAll(_ session: AgentSession) {
        syncInfo(session)
        let thread = ThreadContext(session)
        if self.thread != thread { self.thread = thread }
        syncReferences(session)
        liveTimeline?.sync(session)
    }

    /// Texto ou saída acrescentados a itens que já existem.
    func syncStream(_ session: AgentSession, message: UUID?, activities: [String]) {
        syncDate(session)
        syncUsage(session)
        guard let liveTimeline, !liveTimeline.syncStream(session, message: message, activities: activities) else { return }
        liveTimeline.sync(session)
    }

    func setRunning(_ running: Bool) {
        if isRunning != running { isRunning = running }
    }

    func setHidesActivity(_ hides: Bool) {
        hidesActivity = hides
        if let liveTimeline, let session = source(id) { liveTimeline.setHidesActivity(hides, in: session) }
    }

    private func syncUsage(_ session: AgentSession) {
        if contextUsage != session.contextUsage { contextUsage = session.contextUsage }
        if usageRecords != session.usageRecords { usageRecords = session.usageRecords }
    }

    private func syncReferences(_ session: AgentSession) {
        let source = ReferenceSource(session)
        guard referenceSource != source else { return }
        referenceSource = source
        let references = SessionReferences.mentioned(in: session)
        if self.references != references { self.references = references }
    }

    private func syncDate(_ session: AgentSession) {
        updatedAt = session.updatedAt
    }

    private static func hasText(_ draft: String) -> Bool {
        draft.contains { !$0.isWhitespace }
    }

    private static func summary(_ session: AgentSession) -> AgentSession {
        var copy = session
        copy.draft = ""
        copy.messages = []
        copy.activities = []
        copy.promptHistory = []
        copy.usageRecords = []
        copy.contextUsage = nil
        // O avanço das entregas não aparece em tela nenhuma: só a referência da sessão nativa selecionada.
        copy.bindings = session.validBinding(session.selection.account).map {
            [ProviderSessionBinding(account: $0.account, ref: $0.ref, workingDirectory: $0.workingDirectory)]
        } ?? []
        copy.handoffs = []
        copy.contextGeneration = 0
        copy.refinement = session.refinement?.summary
        copy.commandSequence = session.commandSequence?.outline
        for index in copy.queuedMessages.indices { copy.queuedMessages[index].sequence = copy.queuedMessages[index].sequence?.outline }
        copy.updatedAt = session.createdAt
        return copy
    }
}
