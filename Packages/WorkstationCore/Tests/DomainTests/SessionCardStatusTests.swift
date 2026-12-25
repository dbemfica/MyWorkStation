import Foundation
import Testing
@testable import Domain

@Suite("Canto superior direito do card da sessão")
struct SessionCardStatusTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// Sessão com um turno de quatro minutos que terminou com `outcome`, ou sem turno quando é `nil`.
    private func session(_ status: SessionStatus, outcome: TurnTiming.Outcome? = nil, seen: Bool = true) -> AgentSession {
        let selection = AgentSelection(providerID: ConnectorID("codex"), modelID: "m")
        var s = AgentSession(title: "Tarefa", project: "App", selection: selection, status: status)
        if let outcome {
            var message = Message(role: .user, text: "Faça")
            var timing = TurnTiming(startedAt: now.addingTimeInterval(-300))
            timing.finish(outcome, at: now.addingTimeInterval(-60))
            message.turnTiming = timing
            s.messages = [message, Message(role: .agent, text: "Feito")]
        }
        s.updatedAt = now.addingTimeInterval(-60)
        s.lastVisitedAt = now.addingTimeInterval(seen ? -30 : -120)
        return s
    }

    @Test("concluída mostra a duração, com destaque até ser vista", arguments: [true, false])
    func completedShowsTheDuration(seen: Bool) {
        #expect(session(.completed, outcome: .completed, seen: seen).cardStatus(now: now) == .duration(240, isNew: !seen))
    }

    @Test("a conexão do agente não esconde a duração", arguments: [SessionBadgeConnection.offline, .connecting])
    func connectionDoesNotHideTheDuration(_ connection: SessionBadgeConnection) {
        #expect(session(.completed, outcome: .completed).cardStatus(now: now, connection: connection) == .duration(240, isNew: false))
        #expect(session(.available).cardStatus(now: now, connection: .offline) == .badge(SessionBadge(kind: .offline)))
    }

    @Test("o que pede atenção vence a duração")
    func attentionWinsOverTheDuration() {
        var s = session(.completed, outcome: .completed)
        s.pendingApprovals = [ApprovalRequest(id: "a", runID: RunID("r"), summary: "rm", detail: nil)]
        #expect(s.cardStatus(now: now) == .badge(SessionBadge(kind: .approval)))
        #expect(session(.awaitingAction, outcome: .completed).cardStatus(now: now) == .badge(SessionBadge(kind: .input)))
        #expect(session(.failed, outcome: .failed).cardStatus(now: now) == .badge(SessionBadge(kind: .failed)))
        var woke = session(.completed, outcome: .completed)
        woke.snoozedUntil = now.addingTimeInterval(-10)
        #expect(woke.cardStatus(now: now) == .badge(SessionBadge(kind: .woke)))
    }

    @Test("em execução mostra o cronômetro, não a duração anterior")
    func runningShowsTheTimer() {
        var s = session(.running, outcome: .completed)
        s.activeRunID = RunID("r")
        s.runStartedAt = now.addingTimeInterval(-5)
        #expect(s.cardStatus(now: now) == .badge(SessionBadge(kind: .working, since: s.runStartedAt)))
    }

    @Test("sem turno concluído não há duração")
    func nothingToShowWithoutACompletedTurn() {
        #expect(session(.available).cardStatus(now: now) == nil)
        #expect(session(.paused, outcome: .interrupted).cardStatus(now: now) == nil)
        #expect(session(.completed).cardStatus(now: now) == nil)
        #expect(session(.completed, seen: false).cardStatus(now: now) == .badge(SessionBadge(kind: .done)))
    }

    @Test("vale o último turno cronometrado")
    func lastTimedTurnCounts() {
        var s = session(.completed, outcome: .completed)
        #expect(s.lastTurnDuration == 240)
        s.messages.append(Message(role: .user, text: "Orientação sem cronômetro"))
        #expect(s.lastTurnDuration == 240)
        var next = Message(role: .user, text: "Outra")
        next.turnTiming = TurnTiming(startedAt: now)
        s.messages.append(next)
        #expect(s.lastTurnDuration == nil)
    }
}
