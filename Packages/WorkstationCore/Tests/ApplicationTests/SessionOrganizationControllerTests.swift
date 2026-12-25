import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Organização das sessões: arquivar, adiar, paralelo, delegação e avisos")
struct SessionOrganizationControllerTests {
    let codex = ConnectorID("codex")
    let claude = ConnectorID("claude-code")

    final class Clock { var now = Date(timeIntervalSince1970: 1_800_000_000) }

    func makeController(_ runtimes: [FakeAgentRuntime], clock: Clock = Clock()) -> SessionsController {
        let controller = SessionsController(runtimeResolver: { id in runtimes.first { $0.providerID == id } })
        controller.now = { clock.now }
        controller.catalog = runtimes.map {
            ModelDescriptor(id: "m-\($0.providerID.rawValue)", providerID: $0.providerID, displayName: $0.providerID.rawValue,
                            vendor: "Teste", efforts: [], defaultEffort: nil, speeds: [], isDefault: $0.providerID.rawValue == "codex")
        }
        return controller
    }

    func selection(_ provider: ConnectorID) -> AgentSelection { AgentSelection(providerID: provider, modelID: "m-\(provider.rawValue)") }

    @Test func archiveHidesAndUnarchiveRestores() {
        let controller = makeController([FakeAgentRuntime(providerID: codex)])
        let a = controller.createSession(project: "Portal")
        controller.archive(a)
        #expect(controller.session(a)?.archivedAt != nil)
        #expect(controller.visibleSections(filter: SessionFilter()).flatMap(\.sessions).isEmpty)
        controller.unarchive(a)
        #expect(controller.session(a)?.archivedAt == nil)
    }

    @Test func snoozeReturnsAutomaticallyWithSimulatedClock() {
        let clock = Clock()
        let controller = makeController([FakeAgentRuntime(providerID: codex)], clock: clock)
        var notices: [SessionNotice] = []
        controller.onNotice = { notices.append($0) }
        let a = controller.createSession(project: "Portal")
        controller.snooze(a, until: clock.now.addingTimeInterval(3600))
        #expect(controller.visibleSections(filter: SessionFilter()).flatMap(\.sessions).isEmpty)

        clock.now = clock.now.addingTimeInterval(1800)
        #expect(controller.wakeSnoozed().isEmpty)
        #expect(controller.session(a)?.snoozedUntil != nil)

        clock.now = clock.now.addingTimeInterval(1801)
        #expect(controller.wakeSnoozed() == [a])
        #expect(controller.session(a)?.snoozedUntil == nil)
        #expect(controller.visibleSections(filter: SessionFilter()).flatMap(\.sessions).map(\.id) == [a])
        #expect(notices.map(\.kind) == [.snoozeEnded])
    }

    @Test func markDoneCompletesAndArchives() {
        let controller = makeController([FakeAgentRuntime(providerID: codex)])
        let a = controller.createSession(project: "Portal")
        controller.markDone(a)
        #expect(controller.session(a)?.status == .completed)
        #expect(controller.session(a)?.archivedAt != nil)
    }

    @Test func mergedPullRequestCompletesSessionWithRule() {
        let controller = makeController([FakeAgentRuntime(providerID: codex)])
        let a = controller.createSession(project: "Portal")
        controller.setCompletionRule(a, .pullRequestMerged)
        controller.setLinkedPullRequest(a, LinkedPullRequest(connector: ConnectorID("github"),
                                                             pullRequest: PullRequest(number: 1, title: "PR", repository: "o/r")))
        #expect(controller.session(a)?.archivedAt == nil)
        controller.setLinkedPullRequest(a, LinkedPullRequest(connector: ConnectorID("github"),
                                                             pullRequest: PullRequest(number: 1, title: "PR", repository: "o/r", state: .merged)))
        #expect(controller.session(a)?.archivedAt != nil)
        #expect(controller.session(a)?.status == .completed)
    }

    @Test func parallelRunsStartSameTaskOnEachModelInLinkedSessions() async {
        let first = FakeAgentRuntime(providerID: codex)
        let second = FakeAgentRuntime(providerID: claude)
        let controller = makeController([first, second])
        let a = controller.createSession(project: "Portal", workingDirectory: "/tmp/portal")
        controller.setSelection(a, selection(codex))
        controller.updateDraft(a, "Corrija o teste")
        let ids = controller.startParallel(a, selections: [selection(codex), selection(claude)])
        #expect(ids.count == 2)
        #expect(ids.first == a)
        await first.waitForRequests(1)
        await second.waitForRequests(1)
        #expect(first.requests.first?.text == "Corrija o teste")
        #expect(second.requests.first?.text == "Corrija o teste")
        let sessions = ids.compactMap(controller.session)
        let group = sessions.first?.parallelGroupID
        #expect(group != nil)
        #expect(sessions.allSatisfy { $0.parallelGroupID == group })
        #expect(sessions.map(\.selection.providerID) == [codex, claude])
        #expect(sessions.allSatisfy { $0.workingDirectory == "/tmp/portal" })
        #expect(controller.parallelSiblings(of: a).map(\.id) == [ids[1]])
        #expect(controller.selectedSessionID != ids[1])
    }

    @Test func backgroundRunKeepsCurrentSessionSelected() async {
        let runtime = FakeAgentRuntime(providerID: codex)
        let controller = makeController([runtime])
        let a = controller.createSession(project: "Portal")
        controller.setSelection(a, selection(codex))
        controller.selectedSessionID = a
        controller.updateDraft(a, "Gere o changelog")
        let b = controller.startInBackground(a)
        #expect(b != nil && b != a)
        await runtime.waitForRequests(1)
        #expect(controller.selectedSessionID == a)
        #expect(controller.session(a)?.draft == "")
        #expect(controller.session(b!)?.status == .running)
    }

    @Test func delegationRunsOnOtherAgentAndReportsBack() async {
        let first = FakeAgentRuntime(providerID: claude)
        let second = FakeAgentRuntime(providerID: codex)
        let controller = makeController([first, second])
        let parent = controller.createSession(project: "Portal")
        controller.setSelection(parent, selection(claude))
        controller.rename(parent, title: "Sessão Claude")
        let child = controller.delegate(from: parent, to: selection(codex), task: "Escreva os testes do parser")
        #expect(child != nil)
        await second.waitForRequests(1)
        #expect(second.requests.first?.text.contains("Escreva os testes do parser") == true)
        #expect(first.requests.isEmpty)
        #expect(controller.session(child!)?.delegation?.parentSessionID == parent)
        #expect(controller.session(parent)?.messages.last?.text.contains("Tarefa delegada") == true)

        second.emit(.accepted(runID: RunID("r1"), providerSessionRef: "t1"))
        second.emit(.messageCompleted("Testes escritos e passando."))
        second.emit(.completed)
        await controller.waitUntilIdle(child!)
        let report = controller.session(parent)?.messages.last
        #expect(report?.role == .system)
        #expect(report?.text.contains("Testes escritos e passando.") == true)
    }

    @Test func delegationToUnavailableAgentFails() {
        let controller = makeController([FakeAgentRuntime(providerID: claude)])
        let parent = controller.createSession(project: "Portal")
        #expect(controller.delegate(from: parent, to: selection(codex), task: "x") == nil)
    }

    @Test func noticesForCompletionFailureAndApproval() async {
        let runtime = FakeAgentRuntime(providerID: codex)
        let controller = makeController([runtime])
        var notices: [SessionNotice] = []
        controller.onNotice = { notices.append($0) }
        let a = controller.createSession(project: "Portal")
        controller.setSelection(a, selection(codex))
        controller.updateDraft(a, "Um")
        #expect(controller.send(a))
        await runtime.waitForRequests(1)
        runtime.emit(.accepted(runID: RunID("r1"), providerSessionRef: "t"))
        runtime.emit(.approvalRequested(ApprovalRequest(id: "ap", runID: RunID("r1"), summary: "Executar `ls`", detail: nil)))
        await controller.waitForStatus(a, .awaitingAction)
        let approval = controller.session(a)!.pendingApprovals[0]
        await controller.respond(a, approval: approval, decision: .approve)
        runtime.emit(.completed)
        await controller.waitUntilIdle(a)

        controller.updateDraft(a, "Dois")
        #expect(controller.send(a))
        await runtime.waitForRequests(2)
        runtime.emit(.failed(NormalizedError(code: "x", message: "Quebrou")))
        await controller.waitUntilIdle(a)
        #expect(notices.map(\.kind) == [.awaitingApproval, .completed, .failed])
        #expect(notices.allSatisfy { $0.sessionID == a })
        #expect(notices[0].body.contains("ls"))
    }

    @Test func subagentActivityAndApprovalsCarryTheSubagentName() async {
        let runtime = FakeAgentRuntime(providerID: codex)
        let controller = makeController([runtime])
        let a = controller.createSession(project: "Portal")
        controller.setSelection(a, selection(codex))
        controller.updateDraft(a, "Explore")
        #expect(controller.send(a))
        await runtime.waitForRequests(1)
        runtime.emit(.accepted(runID: RunID("r1"), providerSessionRef: "t"))
        runtime.emit(.subagent(SubagentInfo(id: "sub", title: "Explorar código", status: .running)))
        runtime.emit(.subagentEvent(subagentID: "sub", event: .activityStarted(ActivityItem(id: "x", kind: .command, title: "ls"))))
        runtime.emit(.subagentEvent(subagentID: "sub", event: .activityCompleted(ActivityUpdate(id: "x", output: "a.swift"))))
        runtime.emit(.subagentEvent(subagentID: "sub", event: .approvalRequested(
            ApprovalRequest(id: "ap", runID: RunID("r1"), summary: "Executar `rm`", detail: nil))))
        await controller.waitForStatus(a, .awaitingAction)
        let s = controller.session(a)!
        #expect(s.activities.first { $0.id == "x" }?.subagentID == "sub")
        #expect(s.activities.first { $0.id == "x" }?.state == .completed)
        #expect(s.pendingApprovals.first?.subagentID == "sub")
        #expect(s.subagentName(for: "sub") == "Explorar código")
        #expect(s.subagentView("sub")?.activities.map(\.id) == ["x"])
        runtime.emit(.completed)
        await controller.waitUntilIdle(a)
    }
}
