import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Subagentes por turno da conversa")
struct TurnSubagentsTests {
    private let agent = ConnectorID("agente-sintetico")
    private let start = Date(timeIntervalSince1970: 1000)

    private func turns(_ session: AgentSession, hideActivity: Bool = false) -> [ConversationTurn] {
        ConversationTurn.blocks(in: session, hideActivity: hideActivity).compactMap { if case .turn(let turn) = $0 { turn } else { nil } }
    }

    private func session(runs: [String]) -> AgentSession {
        let selection = AgentSelection(providerID: agent, modelID: "m")
        var s = AgentSession(title: "Teste", project: "Exemplo", selection: selection)
        for run in runs {
            var prompt = Message(role: .user, text: "Pergunta \(run)", runID: RunID(run))
            prompt.turnTiming = TurnTiming(startedAt: start)
            s.messages += [prompt, Message(role: .agent, text: "Resposta \(run)", selection: selection, runID: RunID(run))]
        }
        return s
    }

    @Test func eachTurnHasOnlyItsSubagents() throws {
        var s = session(runs: ["r1", "r2"])
        for (run, id) in [("r1", "a"), ("r2", "b"), ("r2", "c")] {
            s.activeRunID = RunID(run)
            s.trackSubagent(SubagentInfo(id: id, title: id, status: .running), at: start)
        }
        s.trackSubagent(SubagentInfo(id: "c", title: "c", status: .completed), at: start.addingTimeInterval(4))
        let turns = turns(s)
        #expect(turns.map { $0.subagents.map(\.id) } == [["a"], ["b", "c"]])
        #expect(turns.last?.subagents.last?.duration == 4)
        #expect(turns.last?.subagents.first?.duration == nil)
        #expect(self.turns(s, hideActivity: true).allSatisfy { $0.subagents.isEmpty })
    }

    /// Sessões salvas antes do registro por turno: o turno e a duração vêm das ações do subagente.
    @Test func oldSessionsInferTheTurnFromActivities() throws {
        var s = session(runs: ["r1", "r2"])
        s.subagents = [SubagentInfo(id: "a", title: "A", status: .completed), SubagentInfo(id: "sem-acao", title: "B", status: .completed)]
        for (id, at) in [("1", 0.0), ("2", 5.0)] {
            var item = ActivityItem(id: id, runID: RunID("r2"), kind: .command, title: "ls", state: .completed,
                                    startedAt: start.addingTimeInterval(at), completedAt: start.addingTimeInterval(at + 2))
            item.subagentID = "a"
            s.activities.append(item)
        }
        let turns = turns(s)
        #expect(turns.map { $0.subagents.map(\.id) } == [[], ["a"]])
        #expect(turns.last?.subagents.first?.duration == 7)
    }

    /// O subagente pode começar e terminar sem ação nenhuma: a conversa aberta precisa saber mesmo assim.
    @Test func openConversationFollowsSubagentsWithoutActivities() async throws {
        let runtime = FakeAgentRuntime(providerID: agent)
        let sessions = SessionsController(runtimeResolver: { _ in runtime })
        let id = sessions.createSession(project: "Exemplo")
        sessions.setSelection(id, AgentSelection(providerID: agent, modelID: "m"))
        let timeline = try #require(sessions.projection(id)?.timeline)
        func shown() -> [SessionStatus] {
            timeline.blockIDs.compactMap { timeline.block($0)?.block }.flatMap { block -> [SessionStatus] in
                if case .turn(let turn) = block { turn.subagents.map(\.info.status) } else { [] }
            }
        }
        sessions.updateDraft(id, "Divida")
        #expect(sessions.send(id))
        await runtime.waitForRequests(1)
        runtime.emit(.accepted(runID: RunID("r"), providerSessionRef: nil))
        runtime.emit(.subagent(SubagentInfo(id: "a", title: "A", status: .running)))
        let deadline = ContinuousClock.now + .seconds(5)
        while shown() != [.running], ContinuousClock.now < deadline { await Task.yield() }
        #expect(shown() == [.running])
        runtime.emit(.cancelled)
        await sessions.waitUntilIdle(id)
        #expect(shown() == [.paused])
    }

    @Test func restoringNeverLeavesASubagentRunning() {
        for status in [SessionStatus.running, .completed] {
            var s = session(runs: ["r1"])
            s.status = status
            s.subagents = [SubagentInfo(id: "a", title: "A", status: .running)]
            let restored = PersistedState(sessions: [s], selectedSessionID: nil, preferences: .init()).preparedForRestore()
            #expect(restored.sessions[0].subagents.map(\.status) == [.paused])
        }
    }

    @Test func forkKeepsTheSubagentsOfTheCopiedActions() throws {
        let sessions = SessionsController(runtimeResolver: { _ in nil })
        var s = session(runs: ["r1"])
        s.activeRunID = RunID("r1")
        s.trackSubagent(SubagentInfo(id: "a", title: "A", status: .completed), at: start)
        s.activeRunID = RunID("depois")
        s.trackSubagent(SubagentInfo(id: "b", title: "B", status: .completed), at: start)
        s.activeRunID = nil
        sessions.restore(sessions: [s], selected: s.id, favorites: [])
        sessions.updateDraft(s.id, "/fork")
        sessions.submit(s.id)
        let copy = try #require(sessions.selectedSession)
        #expect(copy.id != s.id)
        #expect(copy.subagents.map(\.id) == ["a"])
        #expect(turns(copy).first?.subagents.map(\.id) == ["a"])
    }
}
