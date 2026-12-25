import Foundation
import Testing
@testable import Domain

@Suite("Execução dos subagentes")
struct SubagentRunTests {
    private let run = RunID("r1")
    private let start = Date(timeIntervalSince1970: 100)

    private func session() -> AgentSession {
        var s = AgentSession(title: "Teste", project: "Exemplo", selection: AgentSelection(providerID: ConnectorID("sintetico"), modelID: "m"))
        s.activeRunID = run
        return s
    }

    @Test func trackingRecordsTurnAndTimes() {
        var s = session()
        s.trackSubagent(SubagentInfo(id: "a", title: "Revisor", status: .running), at: start)
        #expect(s.subagentRuns["a"] == SubagentRun(runID: run, startedAt: start))
        s.trackSubagent(SubagentInfo(id: "a", title: "Subagente", status: .completed), at: start.addingTimeInterval(5))
        #expect(s.subagents == [SubagentInfo(id: "a", title: "Revisor", status: .completed)])
        #expect(s.subagentRuns["a"] == SubagentRun(runID: run, startedAt: start, completedAt: start.addingTimeInterval(5)))
        // Aviso repetido de fim não muda a duração.
        s.trackSubagent(SubagentInfo(id: "a", title: "Subagente", status: .completed), at: start.addingTimeInterval(9))
        #expect(s.subagentRuns["a"]?.completedAt == start.addingTimeInterval(5))
    }

    @Test(arguments: [(ActivityItem.State.completed, SessionStatus.completed), (.failed, .failed), (.declined, .paused)])
    func closingTheTurnClosesItsSubagents(_ state: ActivityItem.State, _ expected: SessionStatus) {
        var s = session()
        s.trackSubagent(SubagentInfo(id: "a", title: "A", status: .running), at: start)
        s.trackSubagent(SubagentInfo(id: "b", title: "B", status: .failed), at: start)
        s.activeRunID = RunID("outro")
        s.trackSubagent(SubagentInfo(id: "c", title: "C", status: .running), at: start)
        s.closeRunningActivities(runID: run, state: state, at: start.addingTimeInterval(3))
        #expect(s.subagents.map(\.status) == [expected, .failed, .running])
        #expect(s.subagentRuns["a"]?.completedAt == start.addingTimeInterval(3))
        #expect(s.subagentRuns["c"]?.completedAt == nil)
    }

    @Test func runsPersistAndOldSessionsStillLoad() throws {
        var s = session()
        s.trackSubagent(SubagentInfo(id: "a", title: "A", status: .running), at: start)
        let data = try JSONEncoder().encode(s)
        #expect(try JSONDecoder().decode(AgentSession.self, from: data).subagentRuns == s.subagentRuns)
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["subagentRuns"] = nil
        let old = try JSONDecoder().decode(AgentSession.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(old.subagents == s.subagents)
        #expect(old.subagentRuns.isEmpty)
    }
}
