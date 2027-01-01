import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Ritmo das publicações")
struct PacedBatchTests {
    /// Fluxo sintético com um trecho de 1 byte a cada 10 ms.
    @MainActor
    private final class Flow {
        var pending = "", received = "", shown = ""
        var publications = 0
        private(set) var batch: PacedBatch!

        init(_ pace: VirtualPace, _ interval: Duration?, leading: Bool) {
            batch = PacedBatch(scheduler: pace, interval: interval, leading: leading) { [unowned self] in
                publications += 1
                collect()
            }
        }

        func collect() { shown += pending; pending = "" }

        func receive(_ text: String) {
            received += text
            pending += text
            batch.note()
        }
    }

    enum Kind: CaseIterable { case agent, terminal, command }

    private func interval(_ kind: Kind, _ activity: WindowActivity) -> Duration? {
        let pace = RefreshPace(activity)
        return switch kind { case .agent: pace.stream; case .terminal: pace.terminal; case .command: pace.command }
    }

    @Test("orçamento de 33 segundos por estado", arguments: [
        (Kind.agent, 1, [1000, 132, 33, 0]), (.agent, 5, [5000, 660, 165, 0]), (.terminal, 1, [660, 132, 33, 0]), (.command, 1, [659, 131, 32, 0]),
    ])
    func budget(kind: Kind, count: Int, expected: [Int]) {
        for (activity, total) in zip([WindowActivity.focused, .visible, .covered, .hidden], expected) {
            let pace = VirtualPace()
            let flows = (0..<count).map { _ in Flow(pace, interval(kind, activity), leading: kind != .command) }
            for i in 0..<3300 {
                pace.advance(to: .milliseconds(i * 10))
                for flow in flows { flow.receive("\(i % 10)") }
                #expect(pace.pending <= count)
            }
            pace.advance(to: .milliseconds(32_999))
            #expect(flows.map(\.publications).reduce(0, +) == total, "\(kind) \(activity)")
            for flow in flows {
                flow.collect()
                #expect(flow.shown == flow.received && flow.shown.utf8.count == 3300)
            }
        }
    }

    @Test("o primeiro trecho sai na hora, e sem novidade nada fica esperando")
    func leadingAndIdle() {
        let pace = VirtualPace()
        let flow = Flow(pace, .milliseconds(33), leading: true)
        flow.receive("a")
        #expect(flow.shown == "a" && pace.pending == 0)
        flow.receive("b")
        pace.advance(to: .microseconds(32_999))
        #expect(flow.shown == "a")
        pace.advance(to: .milliseconds(33))
        #expect(flow.shown == "ab" && pace.pending == 0)
        pace.advance(to: .seconds(10))
        #expect(flow.publications == 2 && pace.wakeups == 1)
        flow.receive("c")
        #expect(flow.shown == "abc")
    }

    @Test("as 12 trocas de estado contam da última publicação")
    func transitions() {
        for old in WindowActivity.allCases {
            for new in WindowActivity.allCases where new != old {
                let pace = VirtualPace()
                let flow = Flow(pace, RefreshPace(.focused).stream, leading: true)
                flow.receive("a")
                flow.batch.setInterval(RefreshPace(old).stream)
                pace.advance(to: .milliseconds(10))
                flow.receive("b")
                flow.batch.setInterval(RefreshPace(new).stream)
                #expect(pace.pending <= 1)
                guard let interval = RefreshPace(new).stream else {
                    pace.advance(to: .seconds(60))
                    #expect(flow.shown == "a" && pace.wakeups == 0, "\(old) → \(new)")
                    continue
                }
                pace.advance(to: interval - .milliseconds(1))
                #expect(flow.shown == "a", "\(old) → \(new)")
                pace.advance(to: interval)
                #expect(flow.shown == "ab" && flow.publications == 2, "\(old) → \(new)")
            }
        }
    }

    @Test("prazo já vencido na troca publica uma vez; o mesmo estado não reinicia a espera")
    func overdueAndRepeated() {
        let pace = VirtualPace()
        let flow = Flow(pace, .seconds(1), leading: true)
        flow.receive("a")
        flow.receive("b")
        pace.advance(to: .milliseconds(600))
        flow.batch.setInterval(.seconds(1))
        flow.batch.setInterval(.milliseconds(33))
        #expect(flow.shown == "ab" && flow.publications == 2)
        pace.advance(to: .seconds(5))
        #expect(flow.publications == 2)
        flow.batch.setInterval(nil)
        flow.receive("c")
        flow.batch.setInterval(nil)
        #expect(pace.pending == 0)
        flow.batch.flush()
        flow.batch.flush()
        #expect(flow.shown == "abc" && flow.publications == 3)
    }

    @Test("espera cancelada não publica, mesmo se a tarefa por trás acordar")
    func cancelledWait() {
        var fired = 0
        let wait = PaceWait { fired += 1 }
        wait.cancel()
        wait.fire()
        #expect(fired == 0)
        let pace = VirtualPace()
        let flow = Flow(pace, .milliseconds(50), leading: false)
        flow.receive("a")
        flow.batch.cancel()
        pace.advance(to: .seconds(1))
        #expect(flow.publications == 0)
    }

    @Test("o relógio do sistema executa no prazo e respeita o cancelamento")
    func systemScheduler() async {
        let scheduler = SystemPaceScheduler.shared
        var fired: [String] = []
        let cancelled = scheduler.schedule(at: scheduler.now) { fired.append("cancelada") }
        cancelled.cancel()
        await withCheckedContinuation { continuation in
            let wait = scheduler.schedule(at: scheduler.now + .milliseconds(1)) { fired.append("ok"); continuation.resume() }
            withExtendedLifetime(wait) { held = wait }
        }
        #expect(fired == ["ok"])
        held = nil
    }
}

@MainActor private var held: PaceWait?
