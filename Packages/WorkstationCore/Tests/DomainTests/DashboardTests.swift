import Foundation
import Testing
@testable import Domain

@Suite("Dashboard: semana e resumo")
struct DashboardTests {
    static let zone = TimeZone(identifier: "America/Sao_Paulo")!
    static let github = ConnectorID("github")
    static let azure = ConnectorID("azure-devops")
    static func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }
    /// Quarta, 23 de dezembro de 2026, 10h em São Paulo.
    static let now = date("2026-12-23T10:00:00-03:00")

    static func item(_ number: Int, _ source: ConnectorID = github, kind: DashboardItem.Kind = .issue, phase: DashboardItem.Phase = .todo,
                     due: String? = nil, updated: String? = nil) -> DashboardItem {
        DashboardItem(source: source, service: source.rawValue, kind: kind, kindLabel: "Issue", reference: "#\(number)", project: "exemplo/app",
                      title: "Item \(number)", phase: phase, due: due.map(date), date: updated.map(date))
    }

    static func commit(_ id: String, _ source: ConnectorID, _ when: String) -> DashboardCommit {
        DashboardCommit(id: id, source: source, service: source.rawValue, project: "exemplo/app", title: id, date: date(when))
    }

    static func snapshot(plan: DashboardPlan? = nil, history: DashboardHistory? = nil) -> DashboardSnapshot {
        DashboardSnapshot(account: "conta", plan: plan, planReadAt: now, history: history, historyReadAt: now)
    }

    static func summary(_ snapshots: [ConnectorID: DashboardSnapshot], filter: ConnectorID? = nil, inSession: Set<String> = []) -> DashboardSummary {
        DashboardSummary(snapshots: snapshots, order: [github, azure], filter: filter, now: now, timeZone: zone, issuesInSession: inSession)
    }

    static let previous = DashboardWeek.containing(now, timeZone: zone).previous(timeZone: zone)

    // MARK: Semana

    @Test func weekRunsFromMondayToSundayInTheLocalZone() {
        let week = DashboardWeek.containing(Self.now, timeZone: Self.zone)
        #expect(week.start == Self.date("2026-12-21T00:00:00-03:00"))
        #expect(week.end == Self.date("2026-12-28T00:00:00-03:00"))
        #expect(week.previous(timeZone: Self.zone).start == Self.date("2026-12-14T00:00:00-03:00"))
        // Domingo às 23h ainda é da mesma semana, embora já seja segunda em UTC.
        #expect(DashboardWeek.containing(Self.date("2026-12-27T23:00:00-03:00"), timeZone: Self.zone) == week)
    }

    @Test func weekCrossesTheYear() {
        let week = DashboardWeek.containing(Self.date("2027-01-02T12:00:00-03:00"), timeZone: Self.zone)
        #expect(week.start == Self.date("2026-12-28T00:00:00-03:00"))
        #expect(week.days(timeZone: Self.zone).count == 7)
        #expect(week.days(timeZone: Self.zone).last == Self.date("2027-01-03T00:00:00-03:00"))
    }

    // MARK: Plano

    @Test func assignedItemsSplitByPhaseAndSessionsMakeAnIssueActive() {
        let plan = DashboardPlan(assigned: [Self.item(1), Self.item(2, phase: .active), Self.item(3)], authored: [Self.item(9, kind: .pullRequest)],
                                 reviews: [Self.item(7, kind: .pullRequest)])
        let summary = Self.summary([Self.github: Self.snapshot(plan: plan)], inSession: ["exemplo/app#3"])
        #expect(summary.planned.map(\.reference) == ["#1"])
        #expect(summary.active.map(\.reference) == ["#2", "#3"])
        #expect(summary.authored.count == 1)
        #expect(summary.workload == 4)
        #expect(summary.reviews.count == 1)
    }

    @Test func itemsAreSortedByDueDateThenByUpdate() {
        let plan = DashboardPlan(assigned: [Self.item(1, updated: "2026-12-01T10:00:00Z"), Self.item(2, updated: "2026-12-20T10:00:00Z"),
                                            Self.item(3, due: "2026-12-30T12:00:00Z"), Self.item(4, due: "2026-12-23T12:00:00Z")])
        #expect(Self.summary([Self.github: Self.snapshot(plan: plan)]).planned.map(\.reference) == ["#4", "#3", "#2", "#1"])
    }

    @Test func dueDatesComparedByDay() {
        func state(_ due: String) -> DashboardItem.DueState? { Self.item(1, due: due).dueState(now: Self.now, timeZone: Self.zone) }
        #expect(state("2026-12-23T23:00:00-03:00") == .today)
        #expect(state("2026-12-22T12:00:00-03:00") == .overdue)
        #expect(state("2026-12-24T12:00:00-03:00") == .later)
        // Meia-noite UTC é um dia sem hora: vale o dia escrito, não o anterior no fuso local.
        #expect(state("2026-12-23T00:00:00Z") == .today)
        #expect(Self.item(1).dueState(now: Self.now, timeZone: Self.zone) == nil)
        let plan = DashboardPlan(assigned: [Self.item(1, due: "2026-12-23T00:00:00Z"), Self.item(2, due: "2026-12-22T12:00:00Z")])
        #expect(Self.summary([Self.github: Self.snapshot(plan: plan)]).dueToday == 1)
    }

    @Test func filterKeepsOneSource() {
        let data = [Self.github: Self.snapshot(plan: DashboardPlan(assigned: [Self.item(1)])),
                    Self.azure: Self.snapshot(plan: DashboardPlan(assigned: [Self.item(2, Self.azure)]))]
        #expect(Self.summary(data).workload == 2)
        #expect(Self.summary(data, filter: Self.azure).planned.map(\.source) == [Self.azure])
    }

    // MARK: Semana anterior

    @Test func barsCountCommitsPerDayAndSource() {
        let gh = DashboardHistory(week: Self.previous, commits: [Self.commit("a", Self.github, "2026-12-14T09:00:00-03:00"),
                                                               Self.commit("b", Self.github, "2026-12-20T23:30:00-03:00")])
        let az = DashboardHistory(week: Self.previous, commits: [Self.commit("c", Self.azure, "2026-12-14T10:00:00-03:00")])
        let data = [Self.github: Self.snapshot(history: gh), Self.azure: Self.snapshot(history: az)]
        let all = Self.summary(data)
        #expect(all.bars.map(\.total) == [2, 0, 0, 0, 0, 0, 1])
        #expect(all.bars[0].counts.map(\.source) == [Self.github, Self.azure])
        #expect(all.commits.map(\.id) == ["b", "c", "a"])
        // A escala não muda com o filtro, para as barras continuarem comparáveis.
        let filtered = Self.summary(data, filter: Self.azure)
        #expect(filtered.bars.map(\.total) == [1, 0, 0, 0, 0, 0, 0])
        #expect(filtered.barScale == 2)
    }

    @Test func deliveredJoinsMergedAndCompletedByDate() {
        let history = DashboardHistory(week: Self.previous, merged: [Self.item(1, kind: .pullRequest, updated: "2026-12-15T10:00:00Z")],
                                       completed: [Self.item(2, updated: "2026-12-17T10:00:00Z")])
        let summary = Self.summary([Self.github: Self.snapshot(history: history)])
        #expect(summary.delivered.map(\.reference) == ["#2", "#1"])
        #expect(summary.hasHistory)
    }

    @Test func historyOfAnotherWeekIsNotShownAsThePreviousOne() {
        let old = DashboardHistory(week: Self.previous.previous(timeZone: Self.zone), commits: [Self.commit("a", Self.github, "2026-12-08T09:00:00-03:00")])
        let summary = Self.summary([Self.github: Self.snapshot(history: old)])
        #expect(!summary.hasHistory)
        #expect(summary.commits.isEmpty)
    }

    @Test func withoutDataNothingIsKnown() {
        let summary = Self.summary([:])
        #expect(!summary.hasPlan)
        #expect(!summary.hasHistory)
        #expect(summary.bars.count == 7)
    }
}
