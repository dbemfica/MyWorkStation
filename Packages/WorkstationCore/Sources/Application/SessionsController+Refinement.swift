import Foundation
import Domain

/// Oferta de **Refinar antes de executar** para o rascunho atual.
public struct RefinementOffer: Hashable, Sendable {
    /// Por que a ação está desabilitada.
    public enum Block: Hashable, Sendable {
        case running, paused, agentDisconnected, noPlanning, noFolder
        case cardDisconnected(String)

        public var message: AppText {
            switch self {
            case .running: AppText("core.waitForTheCurrentTurnTo", "Aguarde o turno em andamento terminar.")
            case .paused: AppText("core.resumeTheSessionToRefine", "Retome a sessão para refinar.")
            case .agentDisconnected: AppText("core.connectTheSessionsAgentToRefine", "Conecte o agente da sessão para refinar.")
            case .noPlanning: AppText("core.thisAgentDoesntOfferPlanningMode", "Este agente não oferece o modo de planejamento.")
            case .noFolder: AppText("core.chooseAFolderForTheSession", "Escolha uma pasta para a sessão antes de refinar.")
            case .cardDisconnected(let service): AppText("core.reconnectServiceToReadTheCard", "Reconecte o \(service) para ler o card.", service)
            }
        }
    }

    public var cards: [RefinementCardReference]
    public var block: Block?
}

/// Refinamento de requisitos: lê o card, conduz o agente em planejamento e só sai dele por aprovação ou cancelamento.
extension SessionsController {
    // MARK: Início

    /// `nil` quando o rascunho não tem card escolhido, é um comando ou já há um refinamento em curso.
    public func refinementOffer(_ id: SessionID) -> RefinementOffer? {
        guard let p = projection(id), !p.info.isRefining, !p.draftIsCommand, p.draftMode == .message else { return nil }
        let cards = p.info.refinableCards
        guard !cards.isEmpty else { return nil }
        return RefinementOffer(cards: cards, block: refinementBlock(p, cards: cards))
    }

    private func refinementBlock(_ p: SessionProjection, cards: [RefinementCardReference]) -> RefinementOffer.Block? {
        if p.isRunning || p.info.status.isActive || p.info.isRunningSequence { return .running }
        if p.info.status == .paused { return .paused }
        guard isRuntimeAvailable(p.info.selection.account) else { return .agentDisconnected }
        guard runtimeCapabilities(p.info.selection.account).planMode else { return .noPlanning }
        guard p.info.workingDirectory != nil else { return .noFolder }
        guard cards.contains(where: canRead) else { return .cardDisconnected(cards[0].originName) }
        return nil
    }

    /// O serviço do card está conectado.
    public func canRead(_ card: RefinementCardReference) -> Bool {
        refinementAccount(card.source) != nil && refinementCards(card.source) != nil
    }

    /// Lê o card e abre o primeiro turno, já em planejamento. O rascunho só sai do compositor quando o agente aceita.
    @discardableResult
    public func startRefinement(_ id: SessionID, card: RefinementCardReference) -> Bool {
        guard let offer = refinementOffer(id), offer.block == nil, offer.cards.contains(card), canRead(card) else { return false }
        mutate(id) { s in
            s.refinement = RequirementRefinement(card: card, account: refinementAccount(card.source), wasPlanning: s.isPlanning)
            s.isPlanning = true
            s.planProposal = nil
            s.lastError = nil
        }
        readCard(id)
        return true
    }

    private func readCard(_ id: SessionID) {
        guard let refinement = session(id)?.refinement, refinement.phase == .loading else { return }
        guard let port = refinementCards(refinement.card.source) else {
            failRefinement(id, refinement.id, Self.disconnected(refinement.card))
            return
        }
        Task { [weak self] in
            do {
                let card = try await port.refinementCard(refinement.card).limited()
                self?.received(card, session: id, refinement: refinement)
            } catch {
                self?.failRefinement(id, refinement.id, Self.normalized(error))
            }
        }
    }

    /// Só vale para o mesmo pedido e a mesma conta.
    private func received(_ card: RefinementCard, session id: SessionID, refinement: RequirementRefinement) {
        guard let current = session(id)?.refinement, current.id == refinement.id, current.phase == .loading else { return }
        guard refinementAccount(refinement.card.source) == refinement.account else {
            failRefinement(id, refinement.id, NormalizedError(code: "refinement-account", message: AppText("core.theOriginNameAccountChangedWhileReading", "A conta do \(refinement.card.originName) mudou durante a leitura.", refinement.card.originName)))
            return
        }
        mutate(id) { s in
            s.refinement?.snapshot = RefinementCardSnapshot(card)
            s.refinement?.limits = card.limits
        }
        if card.limits.commentsUnavailable { cardsAwaitingChoice[id] = card } else { begin(id, card) }
    }

    /// Segue com o card lido, sem os comentários; a limitação vai nas instruções.
    public func continueWithoutComments(_ id: SessionID) {
        guard session(id)?.refinement?.phase == .loading, let card = cardsAwaitingChoice.removeValue(forKey: id) else { return }
        begin(id, card)
    }

    private func begin(_ id: SessionID, _ card: RefinementCard) {
        guard let s = session(id), let refinement = s.refinement, !isRunning(id) else { return }
        let draft = s.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let isMessage = !draft.isEmpty && SlashCommand.parse(draft) == nil && ShellDraft.mode(of: draft) == .message
        let text = isMessage ? draft : "Refine os requisitos de \(refinement.card.label) \(refinement.card.title)."
        let attachments = s.draftAttachments
        guard startTurn(id, text: text, context: s.context, attachments: attachments, refining: card) else {
            failRefinement(id, refinement.id, session(id)?.lastError
                ?? NormalizedError(code: "refinement-start", message: AppText("core.couldntStartTheRefinement", "Não foi possível iniciar o refinamento.")))
            return
        }
        mutate(id) { s in
            s.draftAttachments.removeAll { item in attachments.contains { $0.id == item.id } }
            s.pendingQuestions = []
        }
    }

    private func failRefinement(_ id: SessionID, _ refinement: UUID, _ error: NormalizedError) {
        guard session(id)?.refinement?.id == refinement else { return }
        mutate(id) { s in
            if s.refinement?.move(to: .failed) == true { s.refinement?.error = error }
        }
    }

    // MARK: Continuação

    /// Tenta de novo depois de falha ou interrupção. Antes do primeiro turno, relê o card; depois, abre um turno em planejamento.
    public func resumeRefinement(_ id: SessionID) {
        guard !isRunning(id), let s = session(id), let refinement = s.refinement else { return }
        let waitsForChoice = refinement.phase == .loading && cardsAwaitingChoice[id] != nil
        guard waitsForChoice || refinement.phase == .failed || refinement.phase == .interrupted else { return }
        if s.status == .paused { resume(id) }
        guard !refinement.hasStarted else {
            _ = startTurn(id, text: "Continue o refinamento de \(refinement.card.label).", context: [])
            return
        }
        cardsAwaitingChoice[id] = nil
        guard canRead(refinement.card) else {
            mutate(id) { $0.refinement?.error = Self.disconnected(refinement.card) }
            return
        }
        mutate(id) { s in
            s.refinement?.move(to: .loading)
            s.refinement?.error = nil
            s.refinement?.limits = RefinementCard.Limits()
            s.refinement?.account = refinementAccount(refinement.card.source)
        }
        readCard(id)
    }

    /// Pede a especificação que ainda não veio ou a correção da que veio incompleta.
    @discardableResult
    public func requestSpecification(_ id: SessionID) -> Bool {
        guard !isRunning(id), let s = session(id), !s.status.isActive, !s.isRunningSequence, s.status != .paused, let refinement = s.refinement else { return false }
        switch refinement.phase {
        case .awaitingReply:
            return startTurn(id, text: "Entregue a especificação completa.", context: [])
        case .reviewing:
            guard let issues = refinement.latestRevision?.issues, !issues.isEmpty else { return false }
            return startTurn(id, text: "Corrija a especificação:\n" + issues.map { "- " + $0.message.source }.joined(separator: "\n"), context: [])
        default: return false
        }
    }

    // MARK: Saída

    /// Interrompe o turno, volta ao modo anterior e descarta a proposta. A conversa fica; nada é implementado.
    public func cancelRefinement(_ id: SessionID) {
        guard let s = session(id), s.isRefining else { return }
        cardsAwaitingChoice[id] = nil
        refinementChecks[id] = nil
        let running = isRunning(id)
        if running { abandonedRuns.insert(id) }
        mutate(id) { s in
            s.isPlanning = s.refinement?.wasPlanning ?? false
            s.planProposal = nil
            s.refinement?.move(to: .cancelled)
            s.refinement?.error = nil
            s.refinement?.approval = nil
            if s.refinement?.hasStarted == true { s.messages.append(Message(notice: AppText("core.refinementCanceled", "Refinamento cancelado."))) }
        }
        if running { Task { await cancel(id) } }
    }

    // MARK: Apoio ao turno

    /// Instruções que acompanham a mensagem num turno comum do refinamento.
    /// Quem ainda não viu o card ou a última revisão recebe os dois; os demais, só o lembrete das regras.
    func refinementInstructions(_ s: AgentSession, plan: HandoffPlan) -> String? {
        guard s.isRefining, let refinement = s.refinement else { return nil }
        let unseen = Set(plan.entries.compactMap(\.id) + plan.omitted)
        let missed = [refinement.startMessageID, refinement.latestRevision?.messageID].contains { $0.map(unseen.contains) ?? false }
        guard missed || (plan.mode == .fresh && s.pendingHandoff) else { return RefinementInstructions.followUp(refinement) }
        let latest = refinement.latestRevision.flatMap { revision in s.messages.last { $0.id == revision.messageID }?.text }
        return RefinementInstructions.restart(refinement, specification: latest)
    }

    /// Arquivos do projeto que mudaram desde o início do refinamento.
    func compareProject(_ id: SessionID) async {
        guard let s = session(id), let refinement = s.refinement, refinement.phase == .reviewing else { return }
        var changes = RequirementRefinement.ProjectChanges.unknown
        if let baseline = refinement.baseline, let directory = s.workingDirectory, let port = checkpointPort,
           let patch = try? await port.diff(from: baseline, to: nil, at: directory) {
            changes = .files(await Self.changedFiles(patch))
        }
        guard session(id)?.refinement?.id == refinement.id else { return }
        mutate(id) { $0.refinement?.changes = changes }
    }

    @concurrent private nonisolated static func changedFiles(_ patch: String) async -> [String] { PatchFile.split(patch).map(\.path) }

    private static func disconnected(_ card: RefinementCardReference) -> NormalizedError {
        NormalizedError(code: "refinement-disconnected", message: AppText("core.originNameIsDisconnected", "O \(card.originName) está desconectado.", card.originName),
                        recovery: AppText("core.reconnectTheAccountInSettingsAnd", "Reconecte a conta em Configurações e tente de novo."))
    }

    static func normalized(_ error: any Error) -> NormalizedError {
        if let error = error as? NormalizedError { return error }
        switch error as? WorkError {
        case .failed(let error): return error
        case .notPermitted(let message): return NormalizedError(code: "refinement-permission", message: message)
        case .conflict: return NormalizedError(code: "refinement-conflict", message: AppText("core.theCardChangedInTheService", "O card mudou no serviço."))
        case nil: return NormalizedError(code: "refinement-read", message: AppText("core.couldntReadTheCard", "Não foi possível ler o card."))
        }
    }
}
