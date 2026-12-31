import Domain

/// Ritmo de publicação de um fluxo que chega em trechos. Não guarda os trechos: diz só quando publicar.
/// Há no máximo uma espera por fluxo, e nenhuma sem trecho novo.
@MainActor
public final class PacedBatch {
    /// `nil` suspende: os trechos continuam chegando e nada é publicado.
    public private(set) var interval: Duration?
    private let scheduler: any PaceScheduler
    /// O primeiro trecho sai na hora, se não houver intervalo aberto.
    private let leading: Bool
    private let publish: @MainActor () -> Void
    private var hasPending = false
    /// De onde conta o próximo prazo: a última publicação ou, sem entrega imediata, o primeiro trecho do lote.
    private var base: Duration?
    private var wait: PaceWait?

    public init(scheduler: any PaceScheduler, interval: Duration?, leading: Bool = true, publish: @escaping @MainActor () -> Void) {
        self.scheduler = scheduler
        self.interval = interval
        self.leading = leading
        self.publish = publish
    }

    public var isWaiting: Bool { wait != nil }

    /// Chegou um trecho.
    public func note() {
        if !hasPending, !leading { base = scheduler.now }
        hasPending = true
        if wait == nil { arrange() }
    }

    /// Troca o ritmo e recalcula o prazo. Repetir o mesmo não muda nada.
    public func setInterval(_ new: Duration?) {
        guard new != interval else { return }
        interval = new
        stopWaiting()
        if hasPending { arrange() }
    }

    /// Publica já o que chegou e abre um intervalo novo.
    public func flush() {
        guard hasPending else { return }
        stopWaiting()
        fire()
    }

    /// Quem usa já publicou por conta própria. O intervalo aberto continua valendo.
    public func settle() {
        hasPending = false
        stopWaiting()
    }

    /// O fluxo acabou.
    public func cancel() {
        settle()
        base = nil
    }

    private func arrange() {
        guard let interval else { return }
        guard let base, scheduler.now < base + interval else { return fire() }
        wait = scheduler.schedule(at: base + interval) { [weak self] in
            self?.wait = nil
            self?.fire()
        }
    }

    private func fire() {
        hasPending = false
        base = scheduler.now
        publish()
    }

    private func stopWaiting() {
        wait?.cancel()
        wait = nil
    }
}
