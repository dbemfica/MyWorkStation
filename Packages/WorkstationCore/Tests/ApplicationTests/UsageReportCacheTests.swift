import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// O relatório de uso só é refeito quando muda algo que ele mostra.
@MainActor
@Suite("Relatório de uso guardado")
struct UsageReportCacheTests {
    let a = ConnectorID("a"), b = ConnectorID("b")
    let day = Date(timeIntervalSince1970: 1_800_000_000)
    var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }

    private func make() -> (SessionsController, [SessionID]) {
        var one = AgentSession(title: "Um", project: "P", selection: AgentSelection(providerID: a, modelID: "m"))
        one.messages = [Message(role: .agent, text: "oi")]
        one.recordUsage(UsageRecord(runID: RunID("1"), providerID: a, modelID: "m", date: day, usage: TokenUsage(inputTokens: 10, outputTokens: 1, costUSD: 0.5)))
        one.recordUsage(UsageRecord(runID: RunID("2"), providerID: b, modelID: "n", date: day.addingTimeInterval(86_400), usage: TokenUsage(inputTokens: 100, outputTokens: 1)))
        var two = AgentSession(title: "Dois", project: "P", selection: AgentSelection(providerID: b, modelID: "n"))
        two.recordUsage(UsageRecord(runID: RunID("3"), providerID: b, modelID: "n", date: day, usage: TokenUsage(inputTokens: 40, outputTokens: 2)))
        let controller = SessionsController(runtimeResolver: { _ in nil })
        controller.restore(sessions: [one, two], selected: nil, favorites: [])
        return (controller, [one.id, two.id])
    }

    private func check(_ controller: SessionsController, builds: Int, line: Int = #line) {
        let report = controller.usageReport(calendar: utc)
        let expected = UsageReport(sessions: controller.sessions, calendar: utc)
        #expect(report.total == expected.total)
        #expect(report.bySession == expected.bySession)
        #expect(report.byModel == expected.byModel)
        #expect(report.byDay == expected.byDay)
        #expect(report.costIsPartial == expected.costIsPartial)
        #expect(controller.usageReportBuilds == builds, "linha \(line)")
    }

    @Test("texto, rascunho e situação não refazem; consumo, título, provedor, sessões e calendário refazem")
    func rebuildsOnlyForWhatItShows() {
        let (controller, ids) = make()
        check(controller, builds: 1)
        controller.updateDraft(ids[0], "rascunho")
        controller.mutate(ids[0]) { $0.messages[0].text += " mais" }
        controller.mutate(ids[0]) { $0.status = .completed }
        check(controller, builds: 1)

        // O mesmo turno com valor corrigido substitui, sem somar duas vezes.
        controller.mutate(ids[0]) {
            $0.recordUsage(UsageRecord(runID: RunID("1"), providerID: a, modelID: "m", date: day, usage: TokenUsage(inputTokens: 20, outputTokens: 1, costUSD: 0.6)))
        }
        check(controller, builds: 2)
        #expect(controller.usageReport(calendar: utc).total.inputTokens == 160)
        controller.mutate(ids[1]) { $0.title = "Novo" }
        check(controller, builds: 3)
        controller.mutate(ids[1]) { $0.selection = AgentSelection(providerID: a, modelID: "m") }
        check(controller, builds: 4)
        controller.deleteSession(ids[1])
        check(controller, builds: 5)
        var tokyo = utc
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        _ = controller.usageReport(calendar: tokyo)
        #expect(controller.usageReportBuilds == 6)
    }

    @Test("máximos e consumo por agente saem prontos do relatório")
    func maximaCoverEverything() {
        let (controller, _) = make()
        let report = controller.usageReport(calendar: utc)
        #expect(report.maxDayTokens == report.byDay.map(\.usage.totalTokens).max())
        #expect(report.maxModelTokens == report.byModel.map(\.usage.totalTokens).max())
        #expect(report.maxSessionTokens == report.bySession.map(\.usage.totalTokens).max())
        #expect(report.usage(of: b).inputTokens == 140)
        #expect(report.usage(of: ConnectorID("c")).totalTokens == 0)
        #expect(UsageReport(sessions: []).maxDayTokens == 0)
    }

    @Test("a tela é avisada do consumo e não do texto")
    func observationFollowsUsage() {
        let (controller, ids) = make()
        final class Flag: @unchecked Sendable { var fired = false }
        func fires(_ change: () -> Void) -> Bool {
            let flag = Flag()
            withObservationTracking { _ = controller.usageReport(calendar: utc) } onChange: { flag.fired = true }
            change()
            return flag.fired
        }
        #expect(fires { controller.mutate(ids[0], .stream(message: nil, activities: [])) { $0.messages[0].text += "x" } } == false)
        #expect(fires { controller.mutate(ids[0]) { $0.recordUsage(UsageRecord(runID: RunID("9"), providerID: a, modelID: "m", date: day, usage: TokenUsage(inputTokens: 1))) } } == true)
    }
}
