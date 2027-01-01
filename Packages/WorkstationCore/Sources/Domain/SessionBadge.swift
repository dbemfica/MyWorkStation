import Foundation

/// Estado de conexão do agente, como o card da sessão precisa dele.
public enum SessionBadgeConnection: Hashable, Sendable { case connecting, offline }

/// Status mostrado no canto superior direito do card da sessão (estados da barra do T3 Code, mais o plano à espera de decisão).
public struct SessionBadge: Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case connecting, offline, preparing, working, goal, waiting, approval, input, plan, failed, limited, woke, done

        /// Estados em que o cronômetro de execução aparece.
        public var showsElapsed: Bool { [.preparing, .working, .goal, .waiting].contains(self) }
    }

    public var kind: Kind
    /// Início da execução, para o cronômetro.
    public var since: Date?

    public init(kind: Kind, since: Date? = nil) {
        self.kind = kind
        self.since = kind.showsElapsed ? since : nil
    }

    /// Cronômetro como no T3 Code: segundos até 1 min, depois minutos inteiros, depois horas e minutos.
    public static func durationLabel(_ interval: TimeInterval) -> String {
        let seconds = interval.isFinite ? max(0, Int(interval)) : 0
        if seconds < 60 { return "\(seconds)s" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m" }
        return "\(minutes / 60)h \(minutes % 60)m"
    }
}

/// O que aparece no canto superior direito do card: um status ou, na sessão concluída, quanto a tarefa demorou.
public enum SessionCardStatus: Hashable, Sendable {
    case badge(SessionBadge)
    /// `isNew`: a sessão terminou depois da última visita.
    case duration(TimeInterval, isNew: Bool)
}

/// O que o status do card lê das atividades e da data da última mudança, já resumido.
public struct SessionBadgeSignals: Hashable, Sendable {
    /// O agente principal tem uma ação em andamento.
    public let mainWorks: Bool
    /// A sessão mudou depois da última visita.
    public let hasUnseenChange: Bool

    public init(_ session: AgentSession) {
        mainWorks = session.activities.contains { $0.state == .running && $0.subagentID == nil }
        hasUnseenChange = session.lastVisitedAt.map { $0 < session.updatedAt } ?? true
    }
}

extension AgentSession {
    /// Status do card, na mesma ordem de prioridade do T3 Code. `nil` quando não há nada novo.
    public func badge(now: Date, connection: SessionBadgeConnection? = nil) -> SessionBadge? {
        badge(now: now, connection: connection, signals: SessionBadgeSignals(self))
    }

    /// O mesmo status, com os sinais calculados antes.
    public func badge(now: Date, connection: SessionBadgeConnection?, signals: SessionBadgeSignals) -> SessionBadge? {
        if !pendingApprovals.isEmpty { return SessionBadge(kind: .approval) }
        if status == .awaitingAction { return SessionBadge(kind: .input) }
        if status != .failed, pendingQuestions.isEmpty, awaitsPlanDecision { return SessionBadge(kind: .plan) }
        if !status.isActive, refinement?.phase == .awaitingReply { return SessionBadge(kind: .input) }
        if let connection { return SessionBadge(kind: connection == .connecting ? .connecting : .offline) }
        if status == .running {
            if activeRunID == nil { return SessionBadge(kind: .preparing, since: runStartedAt) }
            if !signals.mainWorks, subagents.contains(where: { $0.status == .running }) {
                return SessionBadge(kind: .waiting, since: runStartedAt)
            }
            return SessionBadge(kind: goal?.status == .active ? .goal : .working, since: runStartedAt)
        }
        if isAwaitingBackground { return SessionBadge(kind: .working, since: backgroundWork?.since) }
        if isRunningSequence, pendingQuestions.isEmpty { return SessionBadge(kind: .working, since: runStartedAt) }
        // O turno acabou e a pergunta dele ainda espera resposta.
        if !pendingQuestions.isEmpty { return SessionBadge(kind: .input) }
        let hitLimit = goal?.status == .limited || (status == .failed && lastError?.code.contains("limit") == true)
        if hitLimit { return SessionBadge(kind: .limited) }
        if status == .failed { return SessionBadge(kind: .failed) }
        if let snoozedUntil, snoozedUntil <= now, lastVisitedAt.map({ $0 < snoozedUntil }) ?? true { return SessionBadge(kind: .woke) }
        if status == .completed, signals.hasUnseenChange { return SessionBadge(kind: .done) }
        return nil
    }

    /// Duração do último turno, quando ele foi concluído. Um turno em andamento, com falha ou interrompido não tem.
    public var lastTurnDuration: TimeInterval? {
        guard let timing = messages.last(where: { $0.role == .user && $0.turnTiming != nil })?.turnTiming,
              timing.outcome == .completed else { return nil }
        return timing.duration(at: timing.startedAt, isActive: false)
    }

    public func cardStatus(now: Date, connection: SessionBadgeConnection? = nil) -> SessionCardStatus? {
        cardStatus(now: now, connection: connection, signals: SessionBadgeSignals(self), lastTurnDuration: lastTurnDuration)
    }

    /// Na sessão concluída, a duração só cede lugar ao que pede atenção: a conexão do agente não a esconde.
    public func cardStatus(now: Date, connection: SessionBadgeConnection?, signals: SessionBadgeSignals,
                           lastTurnDuration: TimeInterval?) -> SessionCardStatus? {
        if status == .completed, !isRunningSequence, let lastTurnDuration {
            switch badge(now: now, connection: nil, signals: signals)?.kind {
            case nil: return .duration(lastTurnDuration, isNew: false)
            case .done: return .duration(lastTurnDuration, isNew: true)
            default: break
            }
        }
        return badge(now: now, connection: connection, signals: signals).map(SessionCardStatus.badge)
    }
}
