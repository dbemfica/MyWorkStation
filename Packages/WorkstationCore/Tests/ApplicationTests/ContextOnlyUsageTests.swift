import Foundation
import Testing
import Domain
@testable import Application

@Suite("Uso só com contexto")
struct ContextOnlyUsageTests {
    private func record(_ usage: TokenUsage) -> UsageRecord {
        UsageRecord(runID: RunID(UUID().uuidString), providerID: ConnectorID("a"), modelID: "m", date: Date(timeIntervalSince1970: 0), usage: usage)
    }

    /// Um agente que só informa o contexto não vira linha de "0 tokens" nem deixa o custo parcial.
    @Test func contextOnlyRecordsStayOutOfTheReport() {
        let context = record(TokenUsage(contextTokens: 10, contextWindow: 100))
        let paid = record(TokenUsage(inputTokens: 5, costUSD: 0.5))
        func source(_ records: [UsageRecord]) -> UsageReport.Source {
            UsageReport.Source(id: SessionID(), title: "S", providerID: ConnectorID("a"), records: records)
        }
        #expect(UsageReport(sources: [source([context])]).isEmpty)
        let report = UsageReport(sources: [source([context, paid])])
        #expect(report.total.totalTokens == 5)
        #expect(!report.costIsPartial)
    }
}
