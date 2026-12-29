import Foundation
import Testing
import Domain
import Application

@Test func azureAssignedSectionsFilterProjectAndUseCompletionDate() {
    let now = Date(timeIntervalSince1970: 1_767_225_600)
    let zone = TimeZone(secondsFromGMT: 0)!
    let previous = DashboardWeek.containing(now, timeZone: zone).previous(timeZone: zone)
    let items = [
        WorkItem(number: 1, title: "Revisar", scope: "Exemplo", state: "Active", isOpen: true),
        WorkItem(number: 2, title: "Revisar", scope: "Exemplo", state: "Done", isOpen: false,
                 updatedAt: now, completedAt: previous.start),
        WorkItem(number: 3, title: "Revisar", scope: "Exemplo", state: "Done", isOpen: false,
                 completedAt: previous.start.addingTimeInterval(-1)),
        WorkItem(number: 4, title: "Revisar", scope: "Outro", state: "Active", isOpen: true),
        WorkItem(number: 5, title: "Revisar", scope: "Exemplo", state: "Done", isOpen: false,
                 completedAt: now),
    ]
    let sections = WorkBoard(items: items).assignedSections(
        scope: "Exemplo", kind: "Issue", search: "Revisar", now: now, timeZone: zone)
    #expect(sections.map { $0.items.map(\.number) } == [[1], [5], [2], [3]])
}
