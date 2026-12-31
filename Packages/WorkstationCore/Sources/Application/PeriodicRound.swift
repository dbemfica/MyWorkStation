import Domain

/// Consulta que se repete enquanto alguma janela que a usa está à vista. A espera conta do fim da rodada anterior,
/// e nunca há duas rodadas ao mesmo tempo. Sem janela à vista, nenhuma tarefa acorda.
@MainActor
public final class PeriodicRound {
    public enum Resume: Sendable {
        /// Confere uma vez a cada volta. Serve a quem já sabe o que venceu.
        case always
        /// Só roda na volta se ainda não há resultado ou se o intervalo já venceu.
        case whenDue
    }

    private let scheduler: any PaceScheduler
    private let resume: Resume
    /// Perder a visibilidade cancela a rodada em curso.
    private let cancelsWork: Bool
    private let pace: @MainActor (WindowActivity) -> Duration?
    private let hasResult: @MainActor () -> Bool
    private let work: @MainActor () async -> Void

    private var consumers: [AnyHashable: WindowActivity] = [:]
    private var interval: Duration?
    private var base: Duration?
    private var wait: PaceWait?
    private var round: Task<Void, Never>?
    private var wasCancelled = false
    /// Pediram uma rodada enquanto outra estava em curso.
    private var runsAgain = false

    public init(scheduler: any PaceScheduler, resume: Resume, cancelsWork: Bool = false,
                pace: @escaping @MainActor (WindowActivity) -> Duration?, hasResult: @escaping @MainActor () -> Bool = { true },
                work: @escaping @MainActor () async -> Void) {
        self.scheduler = scheduler
        self.resume = resume
        self.cancelsWork = cancelsWork
        self.pace = pace
        self.hasResult = hasResult
        self.work = work
    }

    isolated deinit { round?.cancel() }

    public var isWaiting: Bool { wait != nil }
    public var isRunning: Bool { round != nil }
    public var isUsed: Bool { !consumers.isEmpty }

    /// Registra a janela que usa a consulta ou atualiza o estado dela.
    public func use(by consumer: AnyHashable, _ activity: WindowActivity) {
        consumers[consumer] = activity
        update()
    }

    /// A tela fechou ou saiu.
    public func release(_ consumer: AnyHashable) {
        guard consumers.removeValue(forKey: consumer) != nil else { return }
        update()
    }

    /// Algo mudou: roda já, ou logo depois da rodada em curso. Sem janela à vista, fica para a volta.
    public func runNow() {
        guard interval != nil else { return }
        guard round == nil else { runsAgain = true; return }
        wait?.cancel()
        wait = nil
        start()
    }

    private func update() {
        let new = consumers.values.max().flatMap(pace)
        guard new != interval else { return }
        let isResuming = interval == nil
        interval = new
        wait?.cancel()
        wait = nil
        guard new != nil else {
            if cancelsWork, let round {
                wasCancelled = true
                round.cancel()
            }
            return
        }
        // A rodada em curso agenda a próxima ao terminar.
        guard round == nil else { return }
        if isResuming {
            if resume == .always || !hasResult() { return start() }
            if base == nil { base = scheduler.now }
        }
        arrange()
    }

    private func arrange() {
        guard let interval else { return }
        let deadline = (base ?? scheduler.now) + interval
        guard scheduler.now < deadline else { return start() }
        wait = scheduler.schedule(at: deadline) { [weak self] in
            self?.wait = nil
            self?.start()
        }
    }

    private func start() {
        guard round == nil else { return }
        runsAgain = false
        round = Task { [weak self, work] in
            await work()
            self?.finish()
        }
    }

    private func finish() {
        round = nil
        let cancelled = wasCancelled
        wasCancelled = false
        guard !cancelled else {
            // A janela já voltou, e o resultado cancelado foi descartado.
            if interval != nil { start() }
            return
        }
        base = scheduler.now
        if runsAgain, interval != nil { start() } else { arrange() }
    }
}
