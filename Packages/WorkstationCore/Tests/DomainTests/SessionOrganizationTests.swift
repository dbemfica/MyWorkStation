import Foundation
import Testing
@testable import Domain

@Suite("Organização das sessões: busca, filtros e grupos")
struct SessionOrganizationTests {
    let codex = ConnectorID("codex")
    let claude = ConnectorID("claude-code")
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func session(_ title: String, project: String = "Portal", provider: ConnectorID? = nil,
                 status: SessionStatus = .available, updated: TimeInterval = 0) -> AgentSession {
        var s = AgentSession(title: title, project: project,
                             selection: AgentSelection(providerID: provider ?? codex, modelID: "m"), status: status)
        s.updatedAt = now.addingTimeInterval(updated)
        return s
    }

    @Test func textSearchIgnoresAccentsAndCase() {
        let list = [session("Revisão do login"), session("Pipeline quebrado")]
        let filter = SessionFilter(text: "REVISAO login")
        #expect(list.filter { filter.matches($0, now: now) }.map(\.title) == ["Revisão do login"])
    }

    @Test func searchAlsoLooksAtProjectAndMessages() {
        var a = session("Tarefa A", project: "Cliente Ágil")
        a.messages = [Message(role: .agent, text: "O teste de integração falhou")]
        let b = session("Tarefa B")
        #expect(SessionFilter(text: "agil").matches(a, now: now))
        #expect(SessionFilter(text: "integracao").matches(a, now: now))
        #expect(!SessionFilter(text: "integracao").matches(b, now: now))
    }

    @Test func filtersByAgentProjectAndStatus() {
        let list = [
            session("A", project: "Portal", provider: codex, status: .running),
            session("B", project: "Portal", provider: claude, status: .failed),
            session("C", project: "Cliente", provider: claude, status: .failed),
        ]
        let filter = SessionFilter(providerID: claude, project: "Portal", statuses: [.failed])
        #expect(list.filter { filter.matches($0, now: now) }.map(\.title) == ["B"])
        #expect(filter.isActive)
        #expect(!SessionFilter().isActive)
    }

    @Test func archivedAndSnoozedAreHiddenUnlessAsked() {
        var archived = session("Arquivada")
        archived.archivedAt = now
        var snoozed = session("Adiada")
        snoozed.snoozedUntil = now.addingTimeInterval(3600)
        var expired = session("Adiamento vencido")
        expired.snoozedUntil = now.addingTimeInterval(-1)
        let filter = SessionFilter()
        #expect(!filter.matches(archived, now: now))
        #expect(!filter.matches(snoozed, now: now))
        #expect(filter.matches(expired, now: now))
        #expect(SessionFilter(showArchived: true).matches(archived, now: now))
        #expect(SessionFilter(showSnoozed: true).matches(snoozed, now: now))
    }

    @Test func idleSessionsShareOneListAndWorkingSectionStaysAtTheBottom() {
        let list = [
            session("Ociosa Portal", project: "Portal", updated: 1),
            session("Rodando", project: "Cliente", status: .running),
            session("Aprovação", project: "Portal", status: .awaitingAction),
            session("Ociosa Cliente", project: "Cliente", updated: 5),
            session("Mais nova Portal", project: "Portal", updated: 9),
        ]
        let sections = SessionOrganizer.sections(list, filter: SessionFilter(), now: now)
        #expect(sections.map(\.title) == ["Sessões", "Trabalhando"])
        #expect(sections[0].sessions.map(\.title) == ["Mais nova Portal", "Ociosa Cliente", "Ociosa Portal", "Aprovação"])
        #expect(sections.last?.kind == .working)
        #expect(sections.last?.sessions.map(\.title) == ["Rodando"])
    }

    @Test func idleSessionsShareOneSection() {
        let list = [session("A", project: "Portal"), session("B", project: "Cliente", updated: 2)]
        let sections = SessionOrganizer.sections(list, filter: SessionFilter(), now: now)
        #expect(sections.map(\.kind) == [.sessions])
        #expect(sections[0].sessions.map(\.title) == ["B", "A"])
    }

    @Test func snoozedAndArchivedGetTheirOwnSectionsWhenShown() {
        var archived = session("Arquivada")
        archived.archivedAt = now
        var snoozed = session("Adiada")
        snoozed.snoozedUntil = now.addingTimeInterval(60)
        let sections = SessionOrganizer.sections([archived, snoozed, session("Livre")],
                                                 filter: SessionFilter(showArchived: true, showSnoozed: true),
                                                 now: now)
        #expect(sections.map(\.kind) == [.sessions, .snoozed, .archived])
        #expect(sections.map(\.title) == ["Sessões", "Adiadas", "Arquivadas"])
    }

    @Test("em andamento fica abaixo até das adiadas e arquivadas")
    func workingSectionComesAfterSnoozedAndArchived() {
        var archived = session("Arquivada")
        archived.archivedAt = now
        var snoozed = session("Adiada")
        snoozed.snoozedUntil = now.addingTimeInterval(60)
        let sections = SessionOrganizer.sections([session("Rodando", status: .running), archived, snoozed, session("Livre")],
                                                 filter: SessionFilter(showArchived: true, showSnoozed: true),
                                                 now: now)
        #expect(sections.map(\.kind) == [.sessions, .snoozed, .archived, .working])
    }

    @Test func completionRuleMatchesMergedPullRequest() {
        var s = session("PR")
        s.completionRule = .pullRequestMerged
        #expect(!s.satisfiesCompletionRule)
        s.linkedPullRequest = LinkedPullRequest(connector: ConnectorID("github"), pullRequest: pullRequest(.merged))
        #expect(s.satisfiesCompletionRule)
        s.completionRule = nil
        #expect(!s.satisfiesCompletionRule)
    }

    @Test func newFieldsSurviveCodingAndOldDataDecodes() throws {
        var s = session("Ida e volta")
        s.archivedAt = now
        s.snoozedUntil = now
        s.completionRule = .pullRequestMerged
        s.parallelGroupID = UUID()
        s.delegation = SessionDelegation(parentSessionID: SessionID(), parentTitle: "Pai")
        let decoded = try JSONDecoder().decode(AgentSession.self, from: JSONEncoder().encode(s))
        #expect(decoded == s)

        var activity = ActivityItem(id: "a", kind: .command, title: "ls")
        activity.subagentID = "toolu_task"
        #expect(try JSONDecoder().decode(ActivityItem.self, from: JSONEncoder().encode(activity)).subagentID == "toolu_task")
    }

    @Test func subagentTranscriptKeepsOnlyItsActivity() {
        var s = session("Pai")
        s.subagents = [SubagentInfo(id: "sub", title: "Explorar código", status: .running)]
        var mine = ActivityItem(id: "1", kind: .command, title: "ls")
        mine.subagentID = "sub"
        s.activities = [ActivityItem(id: "0", kind: .command, title: "pwd"), mine]
        let view = s.subagentView("sub")
        #expect(view?.title == "Explorar código")
        #expect(view?.activities.map(\.id) == ["1"])
        #expect(view?.isReadOnly == true)
        #expect(s.subagentView("outro") == nil)
    }

    func pullRequest(_ state: PullRequest.State) -> PullRequest {
        PullRequest(number: 1, title: "PR", repository: "org/repo", state: state)
    }
}

@Suite("Ordem da lista lateral sem filtro")
struct SidebarOrderTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func session(_ title: String, _ status: SessionStatus, project: ProjectID? = nil) -> AgentSession {
        AgentSession(title: title, project: "Portal", selection: AgentSelection(providerID: ConnectorID("codex"), modelID: "m"),
                     status: status, projectID: project)
    }

    @Test("sessão em andamento fica abaixo das paradas e sobe ao terminar")
    func workingSessionsStayAtTheBottomUntilTheyFinish() {
        let draft = session("Rascunho", .available)
        var task = session("Tarefa", .running)
        var order = SessionOrganizer.sidebar([draft, task], now: now)
        #expect(order.idle.map(\.title) == ["Rascunho"])
        #expect(order.working.map(\.title) == ["Tarefa"])

        task.status = .completed
        order = SessionOrganizer.sidebar([draft, task], now: now)
        #expect(order.idle.map(\.title) == ["Tarefa", "Rascunho"])
        #expect(order.working.isEmpty)
    }

    @Test("a sessão iniciada por último fica mais perto do fim da lista")
    func workingSessionsAreListedFromTheOldest() {
        let order = SessionOrganizer.sidebar([session("Nova", .running), session("Antiga", .running)], now: now)
        #expect(order.working.map(\.title) == ["Antiga", "Nova"])
    }

    @Test("sessão solta que aguarda ação sobe para o topo das paradas")
    func awaitingSessionMovesToTheTop() {
        let order = SessionOrganizer.sidebar([session("Rascunho", .available), session("Pronta", .completed),
                                              session("Aprovação", .awaitingAction), session("Rodando", .running)], now: now)
        #expect(order.idle.map(\.title) == ["Aprovação", "Pronta", "Rascunho"])
        #expect(order.working.map(\.title) == ["Rodando"])
    }

    @Test("sessões de projeto e soltas dividem a mesma ordem")
    func projectAndLooseSessionsShareTheOrder() {
        let project = ProjectID()
        let order = SessionOrganizer.sidebar([session("Rascunho", .available), session("Pronta", .completed, project: project),
                                              session("Falhou", .failed), session("Aprovação", .awaitingAction, project: project)], now: now)
        #expect(order.idle.map(\.title) == ["Aprovação", "Pronta", "Falhou", "Rascunho"])
    }

    @Test("arquivadas e adiadas ficam fora da lista; as de projeto entram")
    func hiddenSessionsAreLeftOutAndProjectSessionsAreListed() {
        let project = ProjectID()
        var archived = session("Arquivada", .completed)
        archived.archivedAt = now
        var snoozed = session("Adiada", .available)
        snoozed.snoozedUntil = now.addingTimeInterval(60)
        let inside = session("No projeto", .available, project: project)
        let order = SessionOrganizer.sidebar([archived, snoozed, inside], now: now)
        #expect(order.idle.map(\.title) == ["No projeto"])
        #expect(order.working.isEmpty)
    }
}
