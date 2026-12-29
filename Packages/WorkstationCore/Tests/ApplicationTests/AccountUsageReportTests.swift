import Foundation
import Testing
import Domain
@testable import Application

@Suite("Consumo por conta no relatório")
struct AccountUsageReportTests {
    let agent = ConnectorID("a"), b = AccountID("b")

    @Test("consumo sem conta entra no total e fica separado")
    func unidentifiedIsKept() {
        var session = AgentSession(title: "S", project: "P", selection: AgentSelection(providerID: agent, modelID: "m"))
        func record(_ run: String, _ account: AccountID?, _ tokens: Int) -> UsageRecord {
            UsageRecord(runID: RunID(run), providerID: agent, accountID: account, modelID: "m", date: Date(timeIntervalSince1970: 0),
                        usage: TokenUsage(inputTokens: tokens))
        }
        session.recordUsage(record("1", nil, 5))
        session.recordUsage(record("2", .main, 10))
        session.recordUsage(record("3", b, 20))
        let report = UsageReport(sessions: [session])
        #expect(report.total.totalTokens == 35)
        #expect(report.usage(of: agent).totalTokens == 35)
        #expect(report.usage(of: agent, account: nil).totalTokens == 5)
        #expect(report.usage(of: agent, account: .main).totalTokens == 10)
        #expect(report.usage(of: agent, account: b).totalTokens == 20)
    }

    @Test("preferências guardam as contas e as antigas abrem sem elas")
    func preferencesKeepAccounts() throws {
        #expect(try JSONDecoder().decode(Preferences.self, from: Data("{}".utf8)).agentAccounts == AgentAccountBook())
        var preferences = Preferences()
        let ref = try preferences.agentAccounts.add(to: agent, name: "Empresa", folder: "/tmp/contas/b")
        preferences.agentAccounts.setDefault(ref)
        let copy = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(preferences))
        #expect(copy.agentAccounts == preferences.agentAccounts)
    }

    @Test("nenhum agente oferece várias contas sem declarar")
    func capabilityIsOptIn() {
        #expect(!AgentRuntimeCapabilities.none.multipleAccounts)
        #expect(AgentRuntimeCapabilities(multipleAccounts: true).multipleAccounts)
    }
}
