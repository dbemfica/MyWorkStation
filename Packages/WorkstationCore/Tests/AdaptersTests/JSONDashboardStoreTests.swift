import Foundation
import Testing
import Domain
@testable import Adapters

@Suite("Arquivo do Dashboard")
struct JSONDashboardStoreTests {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mw-dash-\(UUID().uuidString)")
    let id = ConnectorID("github")

    @Test func savesAndReadsBack() async {
        let date = Date(timeIntervalSince1970: 1_798_000_000)
        let week = DashboardWeek.containing(date, timeZone: .gmt)
        let item = DashboardItem(source: id, service: "GitHub", kind: .issue, kindLabel: "Issue", reference: "#1", project: "a/b", title: "Um", due: date)
        let snapshot = DashboardSnapshot(account: "conta", plan: DashboardPlan(assigned: [item]), planReadAt: date,
                                         history: DashboardHistory(week: week), historyReadAt: date)
        await JSONDashboardStore(directory: folder).save([id: snapshot])
        #expect(await JSONDashboardStore(directory: folder).load() == [id: snapshot])
    }

    @Test func corruptedOrNewerFileIsDiscarded() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("dashboard.json")
        for text in ["{quebrado", #"{"version":999,"snapshots":{}}"#] {
            try Data(text.utf8).write(to: file)
            #expect(await JSONDashboardStore(directory: folder).load().isEmpty)
        }
        await JSONDashboardStore(directory: folder).save([id: DashboardSnapshot(account: "conta")])
        #expect(await JSONDashboardStore(directory: folder).load().count == 1)
    }

    @Test func missingFileIsEmpty() async { #expect(await JSONDashboardStore(directory: folder).load().isEmpty) }
}
