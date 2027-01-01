import Foundation
import Domain

/// Conferência do card antes de implementar. Fica só em memória.
public enum RefinementCheck: Hashable, Sendable {
    case reading
    /// Mudou título, descrição, critérios ou estado: a revisão ficou velha.
    case changed(RefinementCard, [RefinementCardSnapshot.Field])
    /// Só há comentários novos: o usuário escolhe.
    case newComments(RefinementCard)
    case failed(NormalizedError)

    /// Card relido que ainda não foi levado ao agente.
    public var card: RefinementCard? {
        switch self {
        case .changed(let card, _), .newComments(let card): card
        case .reading, .failed: nil
        }
    }
}

/// Aprovação da especificação: relê o card, compara e só então implementa.
extension SessionsController {
    /// Por que a conta atual não serve para este refinamento; `nil` quando serve.
    public func refinementAccountIssue(_ id: SessionID) -> AppText? {
        guard let refinement = projection(id)?.info.refinement else { return nil }
        let service = refinement.card.originName
        guard canRead(refinement.card) else { return AppText("core.serviceIsDisconnectedReconnectTheSame", "O \(service) está desconectado. Reconecte a mesma conta para aprovar ou atualizar o card.", service) }
        guard refinementAccount(refinement.card.source) == refinement.account else {
            return AppText("core.theServiceAccountChangedGoBack", "A conta do \(service) mudou. Volte à conta que leu o card para aprovar ou atualizar.", service)
        }
        return nil
    }

    public func canApproveRefinement(_ id: SessionID) -> Bool {
        guard let p = projection(id), let refinement = p.refinement, refinement.phase == .reviewing,
              refinement.latestRevision?.isValid == true else { return false }
        return !p.isRunning && !p.info.status.isActive && !p.info.isRunningSequence && p.info.status != .paused && refinementChecks[id] != .reading
            && acceptsTurns(p.info.selection.account) && refinementAccountIssue(id) == nil
    }

    /// Relê o card e, se nada mudou, implementa a revisão mais recente. Cliques repetidos não têm efeito.
    public func approveRefinement(_ id: SessionID) {
        guard canApproveRefinement(id), let refinement = session(id)?.refinement, let snapshot = refinement.snapshot,
              let port = refinementCards(refinement.card.source) else { return }
        refinementChecks[id] = .reading
        Task { [weak self] in
            let result: Result<RefinementCard, NormalizedError>
            do { result = .success(try await port.refinementCard(refinement.card).limited()) } catch { result = .failure(Self.normalized(error)) }
            self?.checked(result, session: id, refinement: refinement, snapshot: snapshot)
        }
    }

    private func checked(_ result: Result<RefinementCard, NormalizedError>, session id: SessionID, refinement: RequirementRefinement,
                         snapshot: RefinementCardSnapshot) {
        guard refinementChecks[id] == .reading else { return }
        refinementChecks[id] = nil
        guard let current = session(id)?.refinement, current.id == refinement.id, current.phase == .reviewing,
              current.latestRevision?.number == refinement.latestRevision?.number, !isRunning(id) else { return }
        if let issue = refinementAccountIssue(id) {
            refinementChecks[id] = .failed(NormalizedError(code: "refinement-account", message: issue))
            return
        }
        switch result {
        case .failure(let error):
            refinementChecks[id] = .failed(error)
        case .success(let card) where card.limits.commentsUnavailable && snapshot.commentCount != nil:
            refinementChecks[id] = .failed(NormalizedError(code: "refinement-comments", message: AppText("core.theCardsCommentsCouldntBeRead", "Os comentários do card não puderam ser lidos.")))
        case .success(let card):
            switch snapshot.change(to: RefinementCardSnapshot(card)) {
            case .none: implementRefinement(id)
            case .newComments: refinementChecks[id] = .newComments(card)
            case .material(let fields): refinementChecks[id] = .changed(card, fields)
            }
        }
    }

    /// Segue com a revisão, apesar dos comentários novos.
    public func approveIgnoringComments(_ id: SessionID) {
        guard case .newComments? = refinementChecks[id], canApproveRefinement(id) else { return }
        implementRefinement(id)
    }

    /// Leva o card relido ao agente, que entrega outra revisão.
    @discardableResult
    public func reloadRefinement(_ id: SessionID) -> Bool {
        guard let card = refinementChecks[id]?.card, refinementAccountIssue(id) == nil, session(id)?.refinement?.phase == .reviewing,
              !isRunning(id), startTurn(id, text: "O card mudou. Revise a especificação.", context: [], refining: card) else { return false }
        mutate(id) { s in
            s.refinement?.snapshot = RefinementCardSnapshot(card)
            s.refinement?.limits = card.limits
        }
        return true
    }

    /// O card já tem o bloco desta revisão. A fase não muda: publicar não depende de aprovar.
    public func notePublication(_ id: SessionID, refinement: UUID, revision: Int) {
        guard let current = session(id)?.refinement, current.id == refinement,
              current.revisions.contains(where: { $0.number == revision }) else { return }
        mutate(id) { $0.refinement?.publication = .init(revision: revision, date: now()) }
    }

    /// Dispensa o aviso da última conferência.
    public func clearRefinementCheck(_ id: SessionID) {
        if refinementChecks[id] != .reading { refinementChecks[id] = nil }
    }

    private func implementRefinement(_ id: SessionID) {
        guard let s = session(id), let refinement = s.refinement, let revision = refinement.latestRevision, revision.isValid,
              let specification = s.messages.last(where: { $0.id == revision.messageID })?.text else { return }
        mutate(id) { s in
            s.isPlanning = false
            s.planProposal = PlanProposal(messageID: revision.messageID)
        }
        let instructions = RefinementInstructions.implementation(refinement.card, specification: specification)
        guard startTurn(id, text: "Implemente a especificação aprovada.", context: [], approvedPlan: instructions) else {
            mutate(id) { $0.isPlanning = true }
            return
        }
        noteProjectUse(id)
        mutate(id) { s in
            guard let messageID = s.planProposal?.implementationMessageID else { return }
            s.refinement?.approval = .init(revision: revision.number, date: now(), messageID: messageID)
        }
    }
}
