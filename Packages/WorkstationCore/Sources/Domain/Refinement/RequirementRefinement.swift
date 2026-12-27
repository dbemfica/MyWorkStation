import Foundation

/// Refinamento de um card na sessão: do pedido de leitura até a implementação aprovada.
/// O texto de cada revisão é uma mensagem do agente na conversa.
public struct RequirementRefinement: Hashable, Sendable, Codable, Identifiable {
    public enum Phase: String, Hashable, Sendable, Codable, CaseIterable {
        /// Lendo o card.
        case loading
        /// Turno em planejamento, inclusive com pergunta aberta.
        case refining
        /// O turno terminou sem especificação.
        case awaitingReply
        /// Há uma revisão para avaliar.
        case reviewing
        /// O agente aceitou o turno de implementação.
        case implementing
        case finished, failed, interrupted, cancelled

        var next: Set<Phase> {
            switch self {
            case .loading: [.refining, .failed, .interrupted, .cancelled]
            case .refining: [.awaitingReply, .reviewing, .failed, .interrupted, .cancelled]
            case .awaitingReply: [.refining, .cancelled]
            case .reviewing: [.refining, .implementing, .cancelled]
            case .implementing: [.finished]
            case .failed, .interrupted: [.loading, .refining, .cancelled]
            case .finished, .cancelled: []
            }
        }

        /// A sessão ainda está em refinamento e, portanto, em planejamento.
        public var isActive: Bool {
            switch self {
            case .loading, .refining, .awaitingReply, .reviewing, .failed, .interrupted: true
            case .implementing, .finished, .cancelled: false
            }
        }
    }

    public struct Revision: Hashable, Sendable, Codable, Identifiable {
        public var number: Int
        /// Mensagem do agente com o texto da especificação.
        public var messageID: UUID
        public var issues: [SpecificationIssue]
        public var date: Date
        public var id: Int { number }
        public var isValid: Bool { issues.isEmpty }

        public init(number: Int, messageID: UUID, issues: [SpecificationIssue], date: Date = Date()) {
            self.number = number
            self.messageID = messageID
            self.issues = issues
            self.date = date
        }
    }

    public struct Approval: Hashable, Sendable, Codable {
        public var revision: Int
        public var date: Date
        /// Mensagem do usuário que mandou implementar.
        public var messageID: UUID
        public init(revision: Int, date: Date, messageID: UUID) {
            self.revision = revision
            self.date = date
            self.messageID = messageID
        }
    }

    public struct Publication: Hashable, Sendable, Codable {
        public var revision: Int
        public var date: Date
        public init(revision: Int, date: Date) {
            self.revision = revision
            self.date = date
        }
    }

    /// Comparação dos arquivos do projeto com o início do refinamento.
    public enum ProjectChanges: Hashable, Sendable, Codable {
        /// Sem repositório Git ou sem ponto de partida.
        case unknown
        case files([String])
    }

    /// Identifica este refinamento: uma resposta atrasada de outro é descartada.
    public var id: UUID
    public var card: RefinementCardReference
    /// Conta conectada quando o card foi lido.
    public var account: String?
    public private(set) var phase: Phase
    public var snapshot: RefinementCardSnapshot?
    public var limits: RefinementCard.Limits
    /// `isPlanning` antes do refinamento, para restaurar ao cancelar.
    public var wasPlanning: Bool
    /// Mensagem do usuário que abriu o primeiro turno; `nil` enquanto o card não foi entregue ao agente.
    public var startMessageID: UUID?
    public private(set) var revisions: [Revision] = []
    /// A última resposta sem especificação termina com uma pergunta.
    public var replyIsQuestion = false
    /// Perguntas do agente que o usuário dispensou.
    public var dismissedQuestions: [String] = []
    public var approval: Approval?
    public var publication: Publication?
    /// Commit que guarda os arquivos no início, quando a pasta está num repositório.
    public var baseline: String?
    public var changes: ProjectChanges?
    public var error: NormalizedError?

    public init(id: UUID = UUID(), card: RefinementCardReference, account: String?, wasPlanning: Bool) {
        self.id = id
        self.card = card
        self.account = account
        self.wasPlanning = wasPlanning
        phase = .loading
        limits = RefinementCard.Limits()
    }

    public var isActive: Bool { phase.isActive }
    public var hasStarted: Bool { startMessageID != nil }
    /// Só a mais recente pode ser aprovada.
    public var latestRevision: Revision? { revisions.last }

    /// Muda de fase; recusa um passo que o fluxo não prevê.
    @discardableResult
    public mutating func move(to next: Phase) -> Bool {
        guard phase.next.contains(next) else { return false }
        phase = next
        return true
    }

    /// O app fechou durante a operação: a leitura ou o turno espera a retomada; a implementação já tinha começado.
    public mutating func interrupt() {
        if phase == .implementing { move(to: .finished) } else { move(to: .interrupted) }
    }

    /// Sem o texto do card nem as revisões, para as telas que só mostram o estado.
    public var summary: RequirementRefinement {
        var copy = self
        copy.snapshot = nil
        copy.revisions = []
        copy.dismissedQuestions = []
        copy.changes = nil
        return copy
    }

    /// Guarda as perguntas dispensadas, sem repetir.
    public mutating func noteDismissed(_ questions: [String]) {
        for question in questions where !dismissedQuestions.contains(question) { dismissedQuestions.append(question) }
    }

    mutating func restore(phase: Phase) { self.phase = phase }

    mutating func addRevision(messageID: UUID, issues: [SpecificationIssue], at date: Date = Date()) {
        revisions.append(Revision(number: (revisions.last?.number ?? 0) + 1, messageID: messageID, issues: issues, date: date))
    }

    /// O refinamento numa conversa que ficou só com estas mensagens; `nil` quando a mensagem inicial saiu.
    /// Se o pedido de implementação saiu, a revisão volta a esperar a decisão.
    func keeping(_ messages: Set<UUID>) -> RequirementRefinement? {
        guard let startMessageID else { return isActive ? self : nil }
        guard messages.contains(startMessageID) else { return nil }
        var copy = self
        copy.revisions.removeAll { !messages.contains($0.messageID) }
        if let publication, !copy.revisions.contains(where: { $0.number == publication.revision }) { copy.publication = nil }
        let implemented = approval.map { messages.contains($0.messageID) } ?? false
        if !implemented { copy.approval = nil }
        guard !implemented, phase != .cancelled else { return copy }
        copy.error = nil
        copy.phase = copy.revisions.isEmpty ? .awaitingReply : .reviewing
        return copy
    }
}

extension AgentSession {
    /// Há um refinamento em curso: a sessão só sai do planejamento por aprovação ou cancelamento.
    public var isRefining: Bool { refinement?.isActive == true }

    /// Itens da barra de contexto que podem ser refinados agora.
    public var refinableCards: [RefinementCardReference] { RefinementEligibility.cards(in: context, picks: referencePicks) }

    /// Recebe o plano do agente durante o refinamento. Um texto sem nenhum dos títulos fixos é uma resposta, não uma revisão.
    public mutating func receiveRefinementPlan(_ text: String, selection: AgentSelection) {
        proposePlan(text, selection: selection)
        guard let messageID = planProposal?.messageID, refinement != nil else { return }
        guard Specification.looksLikeOne(text) else {
            planProposal = nil
            noteRefinementReply(text)
            return
        }
        refinement?.move(to: .reviewing)
        refinement?.addRevision(messageID: messageID, issues: SpecificationValidator.issues(in: text))
    }

    /// O turno terminou sem especificação.
    public mutating func noteRefinementReply(_ text: String?) {
        refinement?.replyIsQuestion = text?.trimmingCharacters(in: CharacterSet(charactersIn: " \n\t*_`")).hasSuffix("?") == true
        refinement?.move(to: .awaitingReply)
    }

    /// O agente não aceitou o pedido de implementar: a revisão volta a esperar a decisão, em planejamento.
    public mutating func reopenApproval(_ messageID: UUID) {
        guard refinement?.phase == .reviewing, refinement?.approval?.messageID == messageID else { return }
        refinement?.approval = nil
        isPlanning = true
    }

    /// Numa cópia da conversa ficam as revisões mantidas, sem aprovação nem publicação.
    public mutating func forkRefinement(keeping messages: Set<UUID>) {
        guard refinement?.hasStarted == true else {
            if isRefining { isPlanning = refinement?.wasPlanning ?? false }
            refinement = nil
            return
        }
        keepRefinement(messages)
        refinement?.id = UUID()
        refinement?.approval = nil
        refinement?.publication = nil
        if refinement?.phase == .implementing { refinement?.move(to: .finished) }
    }

    /// Ajusta o refinamento às mensagens que ficaram na conversa.
    mutating func keepRefinement(_ messages: Set<UUID>) {
        guard let current = refinement else { return }
        guard let kept = current.keeping(messages) else {
            refinement = nil
            if current.isActive {
                isPlanning = current.wasPlanning
                planProposal = nil
            }
            return
        }
        refinement = kept
        guard kept.isActive, kept.hasStarted else { return }
        isPlanning = true
        planProposal = kept.phase == .reviewing ? kept.latestRevision.map { PlanProposal(messageID: $0.messageID) } : nil
    }
}
