import Foundation
import Domain

/// Aviso do sistema sobre uma sessão (fim, falha, aprovação ou retorno de adiamento).
public struct SessionNotice: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable { case completed, failed, awaitingApproval, awaitingAnswer, snoozeEnded }
    public var sessionID: SessionID
    public var kind: Kind
    public var titleText: AppText
    public var bodyText: AppText
    public var title: String { titleText.source }
    public var body: String { bodyText.source }

    public init(sessionID: SessionID, kind: Kind, title: AppText, body: AppText) {
        self.sessionID = sessionID
        self.kind = kind
        titleText = title
        bodyText = body
    }

    static func approval(_ approval: ApprovalRequest, session: AgentSession) -> SessionNotice {
        let summary = approval.shownSummary
        let body = session.subagentName(for: approval.subagentID)
            .map { AppText("notice.approvalFromSubagent", "\(summary) (subagente \($0))", summary, $0) } ?? summary
        return SessionNotice(sessionID: session.id, kind: .awaitingApproval,
                             title: AppText("core.approvalRequestedTitle", "Aprovação pedida: \(session.title)", session.titleText), body: body)
    }

    static func question(_ request: QuestionRequest, session: AgentSession) -> SessionNotice {
        SessionNotice(sessionID: session.id, kind: .awaitingAnswer, title: AppText("core.questionFromTheAgentTitle", "Pergunta do agente: \(session.title)", session.titleText),
                      body: .verbatim(request.questions.first?.text ?? request.message ?? ""))
    }
}

extension SessionsController {
    // MARK: Lista

    public func visibleSections(filter: SessionFilter) -> [SessionSection] {
        // A busca lê também o texto das conversas; o resto vem das projeções, para digitar não refazer a lista.
        let words = filter.searchWords
        let now = now()
        guard !words.isEmpty else {
            searchIndex.clear()
            return SessionOrganizer.sections(matching: datedInfos.filter { filter.matchesCriteria($0, now: now) }, now: now)
        }
        let infos = datedInfos
        let messages = searchableMessages()
        searchIndex.keep(Set(infos.map(\.id)))
        let found = infos.filter { info in
            guard filter.matchesCriteria(info, now: now) else { return false }
            var searched = info
            searched.messages = messages[info.id] ?? []
            return searchIndex.matches(searched, words: words)
        }
        return SessionOrganizer.sections(matching: found, now: now)
    }

    /// Lista sem filtro. A busca terminou: a memória dela é devolvida.
    public func sidebarOrder() -> SidebarOrder {
        searchIndex.clear()
        return SessionOrganizer.sidebar(infos, now: now())
    }

    /// Sessões sem o conteúdo pesado, com a data exata da última mudança. A tela é avisada só quando a ordem pode ter mudado.
    private var datedInfos: [AgentSession] {
        _ = orderRevision
        return infos.map { info in
            var info = info
            info.updatedAt = updatedAt(info.id) ?? info.updatedAt
            return info
        }
    }

    // MARK: Uso

    /// Uso agregado das sessões, refeito só quando muda o consumo, um título, um agente, a lista ou o calendário.
    public func usageReport(calendar: Calendar = .current, filter: UsageReport.Filter = .all) -> UsageReport {
        let sources = sessionIDs.compactMap { projection($0) }.map { projection in
            UsageReport.Source(id: projection.id, title: projection.info.titleText, providerID: projection.info.selection.providerID,
                               records: projection.usageRecords)
        }
        let single = Set(sources.flatMap { $0.records.map(\.providerID) }).filter {
            accounts?.hasAccountHistory($0) == false
        }
        var reports: [UsageReport.Filter: UsageReport] = [:]
        if let known = knownUsageReport, known.calendar == calendar, known.single == single, known.sources == sources {
            if let report = known.reports[filter] { return report }
            // Guarda só o geral e o filtro aberto.
            reports = known.reports.filter { $0.key == .all }
        }
        let report = UsageReport(sources: sources, calendar: calendar, filter: filter, single: single)
        reports[filter] = report
        knownUsageReport = (sources, calendar, single, reports)
        usageReportBuilds += 1
        return report
    }

    // MARK: Arquivar, adiar e concluir

    public func archive(_ id: SessionID) {
        mutate(id) { $0.archivedAt = self.now(); $0.snoozedUntil = nil }
    }

    public func unarchive(_ id: SessionID) { mutate(id) { $0.archivedAt = nil } }

    public func snooze(_ id: SessionID, until date: Date) {
        mutate(id) { $0.snoozedUntil = date; $0.archivedAt = nil }
    }

    public func unsnooze(_ id: SessionID) { mutate(id) { $0.snoozedUntil = nil } }

    /// Devolve à lista as sessões cujo adiamento venceu. Chamado periodicamente pelo app.
    @discardableResult
    public func wakeSnoozed() -> [SessionID] {
        let current = now()
        let due = sessions.filter { s in s.snoozedUntil.map { $0 <= current } ?? false }
        for s in due {
            mutate(s.id) { $0.snoozedUntil = nil }
            onNotice?(SessionNotice(sessionID: s.id, kind: .snoozeEnded, title: AppText("core.backTitle", "De volta: \(s.title)", s.titleText),
                                    body: AppText("core.theSnoozeEnded", "O adiamento terminou.")))
        }
        return due.map(\.id)
    }

    /// Conclui a sessão e a tira da lista.
    public func markDone(_ id: SessionID) {
        mutate(id) { s in
            if !s.status.isActive { s.status = .completed }
            s.archivedAt = self.now()
            s.snoozedUntil = nil
        }
    }

    public func setCompletionRule(_ id: SessionID, _ rule: SessionCompletionRule?) {
        mutate(id) { $0.completionRule = rule }
        applyCompletionRule(id)
    }

    func applyCompletionRule(_ id: SessionID) {
        guard let s = session(id), s.archivedAt == nil, s.satisfiesCompletionRule else { return }
        markDone(id)
        appendSystemMessage(id, AppText("notice.sessionDoneByRule", "Sessão concluída: concluir quando o pr for mesclado."))
    }

    // MARK: Execuções paralelas

    /// Inicia o rascunho da sessão em vários modelos ao mesmo tempo. A seleção do agente da
    /// sessão usa a própria sessão, em qualquer posição; as outras ganham sessões irmãs ligadas pelo mesmo grupo. A sessão
    /// nunca muda de agente: sem uma seleção dele, ela e o rascunho ficam como estão. Devolve as sessões iniciadas.
    @discardableResult
    public func startParallel(_ id: SessionID, selections: [AgentSelection]) -> [SessionID] {
        guard let origin = session(id), !selections.isEmpty,
              !origin.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let group = origin.parallelGroupID ?? UUID()
        let previousSelection = selectedSessionID
        var ids: [SessionID] = []
        // A primeira troca muda a própria origem: as contas saem todas do que ela era.
        let selections = selections.map { selection in
            var result = selection
            if accounts != nil { result.accountID = preferredAccount(for: selection.providerID, in: id) }
            return result
        }
        guard selections.allSatisfy({ canSelect(id, $0.account) && isRuntimeAvailable($0.account) && accounts?.block($0.account) == nil }) else { return [] }
        let own = selections.firstIndex { $0.account == origin.selection.account }
        for (index, selection) in selections.enumerated() {
            let target = index == own ? id : sibling(of: origin)
            mutate(target) { $0.parallelGroupID = group }
            _ = setSelection(target, selection)
            if info(target)?.selection.account == selection.account && send(target) { ids.append(target) }
        }
        if own == nil, !ids.isEmpty { mutate(id) { $0.parallelGroupID = group } }
        selectedSessionID = previousSelection
        return ids
    }

    /// Envia o rascunho numa sessão nova, em segundo plano, sem trocar a sessão aberta.
    @discardableResult
    public func startInBackground(_ id: SessionID) -> SessionID? {
        guard let origin = session(id), !origin.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let previousSelection = selectedSessionID
        let target = sibling(of: origin)
        _ = setSelection(target, origin.selection)
        let ok = send(target)
        selectedSessionID = previousSelection
        guard ok else { deleteSession(target); return nil }
        mutate(id) { $0.draft = ""; $0.draftAttachments = [] }
        return target
    }

    public func parallelSiblings(of id: SessionID) -> [AgentSession] {
        guard let group = info(id)?.parallelGroupID else { return [] }
        return infos.filter { $0.parallelGroupID == group && $0.id != id }
    }

    func sibling(of origin: AgentSession) -> SessionID {
        let new = origin.projectID.flatMap { createSession(in: $0) }
            ?? createSession(project: origin.project, workingDirectory: origin.workingDirectory)
        mutate(new) { s in
            s.draft = origin.draft
            s.context = origin.context
            s.draftAttachments = origin.draftAttachments
            s.permissionMode = origin.permissionMode
            s.isPlanning = origin.isPlanning
            s.workingDirectory = origin.workingDirectory
        }
        return new
    }

    // MARK: Delegação

    /// Entrega uma tarefa a outro agente numa sessão nova ligada a esta. O resultado volta
    /// como mensagem de sistema na sessão de origem.
    @discardableResult
    public func delegate(from parentID: SessionID, to selection: AgentSelection, task: String) -> SessionID? {
        let text = task.trimmingCharacters(in: .whitespacesAndNewlines)
        let selection = helperSelection(selection, from: parentID)
        guard let parent = session(parentID), !text.isEmpty, isRuntimeAvailable(selection.account) else { return nil }
        let previousSelection = selectedSessionID
        let child = parent.projectID.flatMap { createSession(in: $0) }
            ?? createSession(project: parent.project, workingDirectory: parent.workingDirectory)
        mutate(child) { s in
            s.workingDirectory = parent.workingDirectory
            s.delegation = SessionDelegation(parentSessionID: parentID, parentTitle: parent.title)
            s.suggestTitle(for: text)
            s.draft = "Tarefa delegada pela sessão “\(parent.title)”:\n\n\(text)"
        }
        _ = setSelection(child, selection)
        let ok = send(child)
        selectedSessionID = previousSelection
        guard ok else { deleteSession(child); return nil }
        let agent = model(for: selection)?.displayName ?? selection.providerID.rawValue
        let account = accountSuffix(selection.account), title = AgentSession.suggestedTitle(for: text)
        appendSystemMessage(parentID, AppText("notice.taskDelegated", "Tarefa delegada a \(agent)\(account): \(title)", agent, account, title))
        return child
    }

    func reportDelegationResult(_ id: SessionID) {
        guard let s = session(id), let delegation = s.delegation, session(delegation.parentSessionID) != nil else { return }
        let answer = s.messages.last { $0.role == .agent }.map { AppText.verbatim($0.text) } ?? AppText("core.noResponse", "Sem resposta.")
        let agent = model(for: s.selection)?.displayName ?? s.selection.providerID.rawValue
        appendSystemMessage(delegation.parentSessionID, AppText("core.resultOfTheTaskDelegatedTo", "Resultado da tarefa delegada a \(agent) (“\(s.title)”):\n\n\(answer)", agent, s.titleText, answer))
    }
}
