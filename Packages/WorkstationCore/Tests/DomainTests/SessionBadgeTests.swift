import Foundation
import Testing
@testable import Domain

@Suite("Status do card da sessão")
struct SessionBadgeTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(_ status: SessionStatus = .available) -> AgentSession {
        AgentSession(title: "Tarefa", project: "App",
                     selection: AgentSelection(providerID: ConnectorID("codex"), modelID: "gpt-5.5"), status: status)
    }

    private func approval() -> ApprovalRequest { ApprovalRequest(id: "a", runID: RunID("r"), summary: "rm", detail: nil) }

    @Test func idleSessionHasNoBadge() {
        #expect(session().badge(now: now) == nil)
        #expect(session(.paused).badge(now: now) == nil)
    }

    @Test func runWithoutAcceptedRunIsPreparing() {
        var s = session(.running)
        s.runStartedAt = now.addingTimeInterval(-8)
        #expect(s.badge(now: now) == SessionBadge(kind: .preparing, since: s.runStartedAt))
    }

    @Test func acceptedRunIsWorkingWithStartTime() {
        var s = session(.running)
        s.activeRunID = RunID("r1")
        s.runStartedAt = now.addingTimeInterval(-240)
        #expect(s.badge(now: now) == SessionBadge(kind: .working, since: s.runStartedAt))
    }

    @Test func activeGoalTurnsWorkingIntoGoal() {
        var s = session(.running)
        s.activeRunID = RunID("r1")
        s.goal = SessionGoal(objective: "Entregar", status: .active)
        #expect(s.badge(now: now)?.kind == .goal)
    }

    @Test func runningSubagentWithoutMainActivityIsWaiting() {
        var s = session(.running)
        s.activeRunID = RunID("r1")
        s.subagents = [SubagentInfo(id: "x", title: "Revisor", status: .running)]
        #expect(s.badge(now: now)?.kind == .waiting)
        s.startActivity(ActivityItem(id: "c", runID: RunID("r1"), kind: .command, title: "ls", input: nil, output: ""))
        #expect(s.badge(now: now)?.kind == .working)
    }

    @Test func approvalBeatsEverythingElse() {
        var s = session(.awaitingAction)
        s.pendingApprovals = [approval()]
        s.goal = SessionGoal(objective: "x", status: .active)
        #expect(s.badge(now: now, connection: .offline)?.kind == .approval)
    }

    @Test func awaitingActionWithoutApprovalIsInput() {
        #expect(session(.awaitingAction).badge(now: now)?.kind == .input)
    }

    @Test func connectionProblemShowsWhenNothingNeedsTheUser() {
        #expect(session().badge(now: now, connection: .connecting)?.kind == .connecting)
        #expect(session().badge(now: now, connection: .offline)?.kind == .offline)
        var s = session(.awaitingAction)
        s.pendingApprovals = []
        #expect(s.badge(now: now, connection: .offline)?.kind == .input)
    }

    @Test func failureStaysUntilNextRun() {
        var s = session(.failed)
        s.lastError = NormalizedError(code: "boom", message: "x")
        s.lastVisitedAt = now
        #expect(s.badge(now: now)?.kind == .failed)
    }

    @Test func usageLimitIsLimitedNotFailed() {
        var s = session(.failed)
        s.lastError = NormalizedError(code: "usage_limit_reached", message: "x")
        #expect(s.badge(now: now)?.kind == .limited)
        var g = session()
        g.goal = SessionGoal(objective: "x", status: .limited)
        #expect(g.badge(now: now)?.kind == .limited)
    }

    @Test func completedShowsDoneOnlyUntilVisited() {
        var s = session(.completed)
        s.updatedAt = now.addingTimeInterval(-60)
        #expect(s.badge(now: now)?.kind == .done)
        s.lastVisitedAt = now.addingTimeInterval(-30)
        #expect(s.badge(now: now) == nil)
        s.updatedAt = now.addingTimeInterval(-10)
        #expect(s.badge(now: now)?.kind == .done)
    }

    @Test func wokeAfterSnoozeUntilVisited() {
        var s = session()
        s.snoozedUntil = now.addingTimeInterval(60)
        #expect(s.badge(now: now) == nil)
        s.snoozedUntil = now.addingTimeInterval(-60)
        #expect(s.badge(now: now)?.kind == .woke)
        s.lastVisitedAt = now
        #expect(s.badge(now: now) == nil)
    }

    @Test func durationLabelMatchesT3() {
        #expect(SessionBadge.durationLabel(-5) == "0s")
        #expect(SessionBadge.durationLabel(12) == "12s")
        #expect(SessionBadge.durationLabel(59.9) == "59s")
        #expect(SessionBadge.durationLabel(60) == "1m")
        #expect(SessionBadge.durationLabel(4 * 60 + 40) == "4m")
        #expect(SessionBadge.durationLabel(3600) == "1h 0m")
        #expect(SessionBadge.durationLabel(3600 + 12 * 60 + 5) == "1h 12m")
    }

    @Test func oldSessionsDecodeWithoutNewFields() throws {
        let data = try JSONEncoder().encode(session())
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "runStartedAt")
        json.removeValue(forKey: "lastVisitedAt")
        let decoded = try JSONDecoder().decode(AgentSession.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.runStartedAt == nil && decoded.lastVisitedAt == nil)
    }
}
