import Foundation
import Testing
@testable import Domain

/// A sessão que terminou o turno e espera uma tarefa em segundo plano continua "Trabalhando".
@Suite("Espera por tarefa em segundo plano")
struct BackgroundWorkTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(_ status: SessionStatus = .completed, waiting: Bool = true) -> AgentSession {
        var s = AgentSession(title: "Baixar", project: "Portal", selection: AgentSelection(providerID: ConnectorID("codex"), modelID: "m"), status: status)
        if waiting { s.backgroundWork = BackgroundWork(tasks: [BackgroundTask(id: "t1", title: "Baixar", startedAt: start)], since: start) }
        return s
    }

    @Test func waitingSessionStaysInWorking() {
        let waiting = session(), done = session(waiting: false)
        let order = SessionOrganizer.sidebar([waiting, done], now: start)
        #expect(order.working.map(\.id) == [waiting.id])
        #expect(order.idle.map(\.id) == [done.id])
        #expect(SessionOrganizer.sections([waiting], filter: SessionFilter(), now: start).map(\.kind) == [.working])
    }

    @Test func badgeCountsFromTheStartOfTheWork() {
        let badge = SessionBadge(kind: .working, since: start)
        #expect(session().badge(now: start) == badge)
        var timed = session()
        var message = Message(role: .user, text: "baixe")
        message.turnTiming = TurnTiming(startedAt: start)
        message.turnTiming?.finish(.completed, at: start.addingTimeInterval(3))
        timed.messages = [message]
        #expect(timed.cardStatus(now: start) == .badge(badge))
    }

    @Test(arguments: [SessionStatus.failed, .paused, .awaitingAction])
    func otherStatesKeepTheirPlace(_ status: SessionStatus) {
        let s = session(status)
        #expect(!s.isAwaitingBackground)
        #expect(SessionOrganizer.sidebar([s], now: start).working.isEmpty)
    }

    @Test func theWorkIsNotSaved() throws {
        let copy = try JSONDecoder().decode(AgentSession.self, from: JSONEncoder().encode(session()))
        #expect(copy.backgroundWork == nil)
    }

    @Test("só há o que interromper com turno em andamento ou tarefa em segundo plano", arguments: [
        (SessionStatus.running, false, true), (.awaitingAction, false, true), (.completed, true, true),
        (.completed, false, false), (.failed, true, false), (.paused, true, false),
    ])
    func interruption(_ status: SessionStatus, waiting: Bool, expected: Bool) {
        #expect(session(status, waiting: waiting).canInterrupt == expected)
    }
}
