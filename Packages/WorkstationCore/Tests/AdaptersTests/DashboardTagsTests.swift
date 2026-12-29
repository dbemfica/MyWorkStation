import Foundation
import Testing
import Domain
import Application
import TestSupport
@testable import Adapters

@Suite("Tags no Dashboard")
struct DashboardTagsTests {
    /// Item 1 com tags, 2 sem o campo e 3 concluído na semana.
    private struct HTTP: HTTPClient {
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let url = request.url!, path = url.path
            let sent = request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
            let body = if path.hasSuffix("connectionData") { AzureFixture.text("connection") }
            else if path.hasSuffix("/wiql") { sent.contains("ClosedDate") ? #"{"workItems":[{"id":3}]}"# : #"{"workItems":[{"id":1},{"id":2}]}"# }
            else if path.hasSuffix("/workitemsbatch") {
                """
                {"value":[
                {"id":1,"fields":{"System.TeamProject":"Projeto","System.Title":"Um","System.WorkItemType":"Bug","System.State":"New","System.Tags":"checkout; web ;urgente"}},
                {"id":2,"fields":{"System.TeamProject":"Projeto","System.Title":"Dois","System.WorkItemType":"Bug","System.State":"New"}},
                {"id":3,"fields":{"System.TeamProject":"Projeto","System.Title":"Três","System.WorkItemType":"Bug","System.State":"Done","System.Tags":"portal","Microsoft.VSTS.Common.ClosedDate":"2026-12-16T10:00:00Z"}}]}
                """
            } else { #"{"value":[]}"# }
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    private func connector() async -> AzureDevOpsConnector {
        let c = AzureDevOpsConnector(http: HTTP(), secrets: InMemorySecretStore([AzureDevOpsConnectorTests.org: "pat-ficticio"]))
        await c.apply(configuration: ["organization": AzureDevOpsConnectorTests.org, "project": "Projeto"])
        return c
    }

    @Test("as tags do Azure Boards chegam ao plano; sem o campo, a lista fica vazia")
    func plan() async throws {
        let plan = try await connector().dashboardPlan()
        #expect(plan.assigned.map(\.tags) == [["checkout", "web", "urgente"], []])
    }

    @Test("as tags chegam aos itens concluídos")
    func history() async throws {
        let week = DashboardWeek.containing(try Date("2026-12-16T12:00:00Z", strategy: .iso8601), timeZone: .gmt)
        #expect(try await connector().dashboardHistory(in: week).completed.map(\.tags) == [["portal"]])
    }

    @Test("o cache guarda as tags e descarta o arquivo anterior a elas")
    func cache() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mw-tags-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let id = ConnectorID("azure")
        let item = DashboardItem(source: id, service: "Azure Boards", kind: .task, kindLabel: "Bug", reference: "#1", project: "Projeto", title: "Um", tags: ["web"])
        await JSONDashboardStore(directory: folder).save([id: DashboardSnapshot(account: "conta", plan: DashboardPlan(assigned: [item]))])
        #expect(await JSONDashboardStore(directory: folder).load()[id]?.plan?.assigned.first?.tags == ["web"])

        try Data(#"{"version":1,"snapshots":{"azure":{"account":"conta"}}}"#.utf8).write(to: folder.appendingPathComponent("dashboard.json"))
        #expect(await JSONDashboardStore(directory: folder).load().isEmpty)
    }
}
