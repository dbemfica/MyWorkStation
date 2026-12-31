import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Consultas periódicas")
struct PeriodicRoundTests {
    @MainActor
    private final class Service {
        var rounds = 0, active = 0, peak = 0
        var hasResult = true
        /// Segura a rodada até o teste liberar.
        var holds = false
        private var held: [CheckedContinuation<Void, Never>] = []

        func run() async {
            rounds += 1
            active += 1
            peak = max(peak, active)
            if holds { await withCheckedContinuation { held.append($0) } }
            active -= 1
        }

        func release() { held.forEach { $0.resume() }; held = [] }
    }

    private let pace = VirtualPace()
    private let service = Service()

    private func round(_ resume: PeriodicRound.Resume, cancelsWork: Bool = false) -> PeriodicRound {
        PeriodicRound(scheduler: pace, resume: resume, cancelsWork: cancelsWork, pace: { RefreshPace($0).git },
                      hasResult: { [service] in service.hasResult }) { [service] in await service.run() }
    }

    private func settle(_ round: PeriodicRound) async {
        for _ in 0..<50 { await Task.yield() }
    }

    @Test("a espera conta do fim da rodada, com um lado e o outro de cada prazo", arguments: [WindowActivity.focused, .visible])
    func waitsAfterTheEnd(activity: WindowActivity) async throws {
        let interval = try #require(RefreshPace(activity).git)
        let round = round(.whenDue)
        round.use(by: "janela", activity)
        pace.advance(to: interval - .milliseconds(1))
        await settle(round)
        #expect(service.rounds == 0)
        service.holds = true
        pace.advance(to: interval)
        await settle(round)
        #expect(service.rounds == 1)
        // A rodada demora: nenhuma outra começa.
        pace.advance(by: .seconds(100))
        await settle(round)
        #expect(service.rounds == 1 && pace.pending == 0)
        service.release()
        await settle(round)
        let end = pace.now
        pace.advance(to: end + interval - .milliseconds(1))
        await settle(round)
        #expect(service.rounds == 1)
        pace.advance(to: end + interval)
        await settle(round)
        #expect(service.rounds == 2 && service.peak == 1)
        service.release()
        await settle(round)
    }

    @Test("dez minutos sem janela à vista não acordam nada", arguments: [WindowActivity.covered, .hidden])
    func suspended(activity: WindowActivity) async {
        let round = round(.whenDue)
        round.use(by: "janela", .focused)
        round.use(by: "janela", activity)
        pace.advance(by: .seconds(600))
        await settle(round)
        #expect(service.rounds == 0 && pace.wakeups == 0 && pace.pending == 0)
    }

    @Test("na volta, roda já se venceu; senão espera só o que falta")
    func resumeWhenDue() async {
        let round = round(.whenDue)
        round.use(by: "janela", .focused)
        round.use(by: "janela", .hidden)
        pace.advance(to: .seconds(2))
        round.use(by: "janela", .focused)
        await settle(round)
        #expect(service.rounds == 0)
        pace.advance(to: .seconds(3))
        await settle(round)
        #expect(service.rounds == 1)
        round.use(by: "janela", .hidden)
        pace.advance(to: .seconds(60))
        round.use(by: "janela", .visible)
        await settle(round)
        #expect(service.rounds == 2)
    }

    @Test("sem resultado ainda, ou quando sempre confere, a volta roda na hora")
    func resumeAtOnce() async {
        service.hasResult = false
        let first = round(.whenDue)
        first.use(by: "janela", .focused)
        await settle(first)
        #expect(service.rounds == 1)
        service.hasResult = true
        let always = round(.always)
        always.use(by: "janela", .hidden)
        await settle(always)
        #expect(service.rounds == 1)
        always.use(by: "janela", .visible)
        await settle(always)
        #expect(service.rounds == 2)
        always.use(by: "janela", .hidden)
        always.use(by: "janela", .focused)
        await settle(always)
        #expect(service.rounds == 3)
    }

    @Test("duas janelas dividem um agendamento no ritmo da mais ativa")
    func sharedByWindows() async {
        let round = round(.whenDue)
        round.use(by: 1, .visible)
        round.use(by: 2, .focused)
        #expect(pace.pending == 1)
        pace.advance(to: .seconds(3))
        await settle(round)
        #expect(service.rounds == 1)
        round.release(2)
        pace.advance(to: .seconds(17))
        await settle(round)
        #expect(service.rounds == 1)
        pace.advance(to: .seconds(18))
        await settle(round)
        #expect(service.rounds == 2)
        round.release(1)
        #expect(pace.pending == 0 && !round.isUsed)
    }

    @Test("a rodada cancelada nunca corre junto com a da volta")
    func cancelledRound() async {
        let round = round(.always, cancelsWork: true)
        service.holds = true
        round.use(by: 1, .focused)
        await settle(round)
        round.use(by: 1, .hidden)
        round.use(by: 1, .focused)
        await settle(round)
        #expect(service.rounds == 1)
        service.release()
        await settle(round)
        #expect(service.rounds == 2 && service.peak == 1)
        service.release()
        await settle(round)
    }
}
