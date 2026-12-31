import Application

/// Relógio que só anda quando o teste manda. As ações vencidas rodam na hora, na ordem dos prazos.
@MainActor
public final class VirtualPace: PaceScheduler {
    public private(set) var now = Duration.zero
    /// Esperas que chegaram ao prazo e rodaram.
    public private(set) var wakeups = 0
    private var queue: [(deadline: Duration, wait: Weak)] = []

    private struct Weak { weak var value: PaceWait? }

    public init() {}

    public var pending: Int { queue.count { $0.wait.value?.isPending == true } }

    public func schedule(at deadline: Duration, _ action: @escaping @MainActor () -> Void) -> PaceWait {
        let wait = PaceWait(action)
        queue.append((deadline, Weak(value: wait)))
        return wait
    }

    /// Avança até o instante, incluindo os prazos dele.
    public func advance(to instant: Duration) {
        while true {
            queue.removeAll { $0.wait.value?.isPending != true }
            // Entre prazos iguais, `min` devolve o agendado primeiro.
            guard let next = queue.indices.min(by: { queue[$0].deadline < queue[$1].deadline }), queue[next].deadline <= instant else { break }
            let due = queue.remove(at: next)
            now = max(now, due.deadline)
            wakeups += 1
            due.wait.value?.fire()
        }
        now = max(now, instant)
    }

    public func advance(by duration: Duration) { advance(to: now + duration) }
}
