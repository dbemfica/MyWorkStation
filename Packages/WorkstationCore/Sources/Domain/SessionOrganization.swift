import Foundation

/// Regra que conclui a sessão sozinha quando o resultado esperado acontece.
public enum SessionCompletionRule: String, Hashable, Sendable, Codable, CaseIterable {
    /// O pull request ligado à sessão foi mesclado.
    case pullRequestMerged

    public var label: AppText {
        switch self {
        case .pullRequestMerged: AppText("domain.completeWhenThePrIsMerged", "Concluir quando o PR for mesclado")
        }
    }
}

/// Origem de uma sessão criada por delegação a partir de outra.
public struct SessionDelegation: Hashable, Sendable, Codable {
    public var parentSessionID: SessionID
    public var parentTitle: String
    public init(parentSessionID: SessionID, parentTitle: String) {
        self.parentSessionID = parentSessionID
        self.parentTitle = parentTitle
    }
}

/// Filtro da lista de sessões. A busca ignora acentos e maiúsculas e exige todas as palavras.
public struct SessionFilter: Hashable, Sendable, Codable {
    public var text: String
    public var providerID: ConnectorID?
    public var project: String?
    public var statuses: Set<SessionStatus>
    public var showArchived: Bool
    public var showSnoozed: Bool

    public init(text: String = "", providerID: ConnectorID? = nil, project: String? = nil,
                statuses: Set<SessionStatus> = [], showArchived: Bool = false, showSnoozed: Bool = false) {
        self.text = text
        self.providerID = providerID
        self.project = project
        self.statuses = statuses
        self.showArchived = showArchived
        self.showSnoozed = showSnoozed
    }

    /// Há algum critério além do padrão.
    public var isActive: Bool {
        !text.trimmingCharacters(in: .whitespaces).isEmpty || providerID != nil || project != nil || !statuses.isEmpty
            || showArchived || showSnoozed
    }

    public func matches(_ session: AgentSession, now: Date) -> Bool {
        guard matchesCriteria(session, now: now) else { return false }
        let words = searchWords
        guard !words.isEmpty else { return true }
        let haystack = ModelSearch.normalize(([session.title, session.project] + session.messages.map(\.text)).joined(separator: " "))
        return words.allSatisfy { haystack.contains($0) }
    }

    /// Palavras da busca, já normalizadas. Todas precisam aparecer.
    public var searchWords: [String] { ModelSearch.normalize(text).split(whereSeparator: \.isWhitespace).map(String.init) }

    /// Os critérios que não dependem do texto da busca.
    public func matchesCriteria(_ session: AgentSession, now: Date) -> Bool {
        if session.archivedAt != nil, !showArchived { return false }
        if session.isSnoozed(at: now), !showSnoozed { return false }
        if let providerID, session.selection.providerID != providerID { return false }
        if let project, session.project != project { return false }
        return statuses.isEmpty || statuses.contains(session.status)
    }
}

public struct SessionSection: Hashable, Sendable, Identifiable {
    public enum Kind: String, Hashable, Sendable { case working, sessions, snoozed, archived }
    public var id: String { "\(kind.rawValue):\(title)" }
    public var kind: Kind
    public var title: AppText
    public var sessions: [AgentSession]
}

/// Ordem da lista lateral sem filtro: paradas em cima, em execução embaixo.
public struct SidebarOrder: Hashable, Sendable {
    /// Eventos mais recentes primeiro, seguidos das demais sessões paradas.
    public var idle: [AgentSession]
    /// Em execução, soltas ou de projeto, da última da lista para a primeira.
    public var working: [AgentSession]
}

/// Monta as seções da lista: as sessões paradas numa seção única, depois adiadas e arquivadas
/// quando o filtro pede, e "Trabalhando" por último, na parte inferior.
public enum SessionOrganizer {
    public static func sidebar(_ sessions: [AgentSession], now: Date) -> SidebarOrder {
        let visible = sessions.filter { $0.archivedAt == nil && !$0.isSnoozed(at: now) }
        let stopped = visible.filter { !isWorking($0) }
        let awaiting = stopped.filter { $0.status == .awaitingAction }
        let finished = stopped.filter { $0.status == .completed || $0.status == .failed }
        let available = stopped.filter { $0.status == .available || $0.status == .paused }
        return SidebarOrder(idle: bySidebarEvent(awaiting + finished + available), working: visible.filter(isWorking).reversed())
    }

    /// Só a sessão em execução, ou à espera do que o agente deixou em segundo plano, fica embaixo:
    /// a que aguarda ação precisa do usuário e sobe com as paradas.
    /// Uma sequência de comandos conta até a última etapa.
    private static func isWorking(_ session: AgentSession) -> Bool {
        session.status == .running || session.isAwaitingBackground || (session.isRunningSequence && session.status != .awaitingAction)
    }

    /// Estado que pode registrar um evento na seção superior.
    public static func eventStatus(_ session: AgentSession) -> SessionStatus? {
        guard !isWorking(session) else { return nil }
        switch session.status {
        case .awaitingAction, .completed, .failed: return session.status
        default: return nil
        }
    }

    private static func bySidebarEvent(_ sessions: [AgentSession]) -> [AgentSession] {
        sessions.sorted { lhs, rhs in
            guard let leftDate = lhs.sidebarEventAt else { return false }
            guard let rightDate = rhs.sidebarEventAt else { return true }
            if leftDate != rightDate { return leftDate > rightDate }
            return lhs.id.description < rhs.id.description
        }
    }

    public static func sections(_ sessions: [AgentSession], filter: SessionFilter, now: Date) -> [SessionSection] {
        sections(matching: sessions.filter { filter.matches($0, now: now) }, now: now)
    }

    /// Seções das sessões que já passaram pelo filtro.
    public static func sections(matching sessions: [AgentSession], now: Date) -> [SessionSection] {
        let visible = sessions.sorted { $0.updatedAt > $1.updatedAt }
        let archived = visible.filter { $0.archivedAt != nil }
        let snoozed = visible.filter { $0.archivedAt == nil && $0.isSnoozed(at: now) }
        let rest = visible.filter { $0.archivedAt == nil && !$0.isSnoozed(at: now) }
        let working = rest.filter(isWorking)
        let idle = rest.filter { !isWorking($0) }

        var result: [SessionSection] = []
        if !idle.isEmpty { result.append(SessionSection(kind: .sessions, title: AppText("domain.sessions", "Sessões"), sessions: bySidebarEvent(idle))) }
        if !snoozed.isEmpty { result.append(SessionSection(kind: .snoozed, title: AppText("domain.snoozed", "Adiadas"), sessions: snoozed)) }
        if !archived.isEmpty { result.append(SessionSection(kind: .archived, title: AppText("domain.archived", "Arquivadas"), sessions: archived)) }
        if !working.isEmpty { result.append(SessionSection(kind: .working, title: AppText("domain.working", "Trabalhando"), sessions: working)) }
        return result
    }
}

extension AgentSession {
    public func isSnoozed(at now: Date) -> Bool { snoozedUntil.map { $0 > now } ?? false }

    /// A regra de conclusão da sessão já foi cumprida.
    public var satisfiesCompletionRule: Bool {
        switch completionRule {
        case .pullRequestMerged: linkedPullRequest?.pullRequest.state == .merged
        case nil: false
        }
    }

    public func subagentName(for id: String?) -> String? {
        guard let id else { return nil }
        return subagents.first { $0.id == id }?.title
    }

    /// Sessão só de leitura com a atividade de um subagente.
    public func subagentView(_ subagentID: String) -> AgentSession? {
        guard let info = subagents.first(where: { $0.id == subagentID }) else { return nil }
        var view = AgentSession(id: id, title: info.title, project: project, workingDirectory: workingDirectory,
                                selection: selection, status: info.status, projectID: projectID)
        view.activities = activities.filter { $0.subagentID == subagentID }.map { item in
            var item = item
            item.afterMessageID = nil
            return item
        }
        view.pendingApprovals = pendingApprovals.filter { $0.subagentID == subagentID }
        view.isReadOnly = true
        return view
    }
}
