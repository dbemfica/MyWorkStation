import Foundation
import Testing
import Domain
@testable import Application

@Suite("Fase 1: linha do tempo, uso e contexto")
struct SessionInsightsTests {
    let codex = ConnectorID("codex")
    let claude = ConnectorID("claude-code")

    func session(_ title: String, provider: ConnectorID, records: [(String, Date, TokenUsage)]) -> AgentSession {
        var s = AgentSession(title: title, project: "P", selection: AgentSelection(providerID: provider, modelID: "m"))
        for (i, r) in records.enumerated() {
            s.recordUsage(UsageRecord(runID: RunID("\(title)-\(i)"), providerID: provider, modelID: r.0, date: r.1, usage: r.2))
        }
        return s
    }

    // MARK: Blocos da linha do tempo

    @Test func consecutiveActivitiesFormOneGroupBetweenMessages() {
        var s = AgentSession(title: "A", project: "P", selection: AgentSelection(providerID: codex, modelID: "m"))
        s.messages.append(Message(role: .user, text: "x"))
        s.startActivity(ActivityItem(id: "c1", kind: .command, title: "ls"))
        s.startActivity(ActivityItem(id: "f1", kind: .fileChange, title: "a.swift"))
        s.messages.append(Message(role: .agent, text: "y"))
        s.startActivity(ActivityItem(id: "c2", kind: .command, title: "swift test"))
        let blocks = TimelineBlocks.make(s.timeline, hideActivity: false)
        #expect(blocks.map(\.id) == ["m-\(s.messages[0].id.uuidString)", "g-c1", "m-\(s.messages[1].id.uuidString)", "g-c2"])
        guard case .activities(_, let items) = blocks[1] else { Issue.record("esperava grupo"); return }
        #expect(items.map(\.id) == ["c1", "f1"])
    }

    @Test func hidingToolCallsLeavesOnlyMessages() {
        var s = AgentSession(title: "A", project: "P", selection: AgentSelection(providerID: codex, modelID: "m"))
        s.messages.append(Message(role: .user, text: "x"))
        s.startActivity(ActivityItem(id: "c1", kind: .command, title: "ls"))
        #expect(TimelineBlocks.make(s.timeline, hideActivity: true).count == 1)
    }

    @Test func groupSummaryCountsByKindInPortuguese() {
        let items = [ActivityItem(id: "1", kind: .command, title: "a"), ActivityItem(id: "2", kind: .command, title: "b"),
                     ActivityItem(id: "3", kind: .fileChange, title: "c"), ActivityItem(id: "4", kind: .webSearch, title: "d")]
        #expect(TimelineBlocks.summary(items) == "2 comandos, 1 arquivo, 1 busca na web")
        #expect(TimelineBlocks.summary([ActivityItem(id: "1", kind: .reasoning, title: "r")]) == "1 raciocínio")
    }

    // MARK: Uso

    @Test func usageReportAggregatesBySessionModelAndDay() {
        let cal = Calendar(identifier: .gregorian)
        let day1 = cal.date(from: DateComponents(timeZone: .gmt, year: 2026, month: 12, day: 19, hour: 10))!
        let day1b = day1.addingTimeInterval(3600)
        let day2 = day1.addingTimeInterval(86_400)
        let a = session("A", provider: codex, records: [("gpt", day1, TokenUsage(inputTokens: 100, cachedInputTokens: 300, outputTokens: 10)),
                                                       ("gpt", day2, TokenUsage(inputTokens: 50, outputTokens: 5))])
        let b = session("B", provider: claude, records: [("sonnet", day1b, TokenUsage(inputTokens: 10, outputTokens: 1, costUSD: 0.25))])
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let report = UsageReport(sessions: [a, b], calendar: utc)
        #expect(report.total.totalTokens == 476)
        #expect(report.bySession.map(\.title) == ["A", "B"])
        #expect(report.bySession[0].usage.inputTokens == 150)
        #expect(report.byModel.map(\.modelID) == ["gpt", "sonnet"])
        #expect(report.byModel[0].providerID == codex)
        #expect(report.byDay.map(\.usage.totalTokens) == [476 - 55, 55])
        #expect(report.byDay.first.map { utc.component(.day, from: $0.day) } == 19)
        #expect(report.total.costUSD == 0.25)
        #expect(report.costIsPartial)
        #expect(report.total.cacheHitRate == 300.0 / 460.0)
    }

    @Test func emptyUsageReport() {
        let report = UsageReport(sessions: [], calendar: .current)
        #expect(report.isEmpty)
        #expect(report.total.costUSD == nil)
        #expect(!report.costIsPartial)
    }

    // MARK: Formatação

    @Test func tokenCountsAreShortInPortuguese() {
        #expect(TokenFormat.short(950) == "950")
        #expect(TokenFormat.short(35_545) == "35,5 mil")
        #expect(TokenFormat.short(1_000_000) == "1 mi")
        #expect(TokenFormat.short(1_250_000) == "1,25 mi")
    }

    @Test func contextMeterDescription() {
        let usage = TokenUsage(contextTokens: 35_545, contextWindow: 1_000_000)
        #expect(TokenFormat.context(usage) == "35,5 mil de 1 mi tokens (4%)")
        #expect(TokenFormat.context(TokenUsage()) == nil)
    }

    // MARK: Preferências e rota

    @Test func newPreferencesHaveDefaultsAndOldDataDecodes() throws {
        let prefs = try JSONDecoder().decode(Preferences.self, from: Data(#"{"dictationLocale":"en-US"}"#.utf8))
        #expect(prefs.hideToolCalls == false)
        #expect(prefs.showContextMeter == true)
        #expect(prefs.dictationLocale == "en-US")
    }

    @Test func usageRouteSurvivesRailChanges() {
        let items = RailComposer.compose(entries: [])
        #expect(RailComposer.resolve(route: .usage, in: items) == .usage)
        #expect(items.contains { $0.destination == .usage })
    }
}
