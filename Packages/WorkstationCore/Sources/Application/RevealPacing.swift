import Domain

/// Ritmo da entrega da resposta em blocos. Os testes trocam o relógio e a espera.
/// `interval` e `idle` valem com a janela em foco; nos outros estados, vale `RefreshPace`.
public struct RevealPacing: Sendable {
    public var interval: Duration
    public var idle: Duration
    /// Instante atual, contado de uma origem qualquer.
    public var now: @MainActor @Sendable () -> Duration
    /// Espera até o instante dado, na mesma contagem de `now`.
    public var sleep: @MainActor @Sendable (_ deadline: Duration) async throws -> Void

    public init(interval: Duration = .milliseconds(400), idle: Duration = .milliseconds(800),
                now: @escaping @MainActor @Sendable () -> Duration = { RevealPacing.origin.duration(to: .now) },
                sleep: @escaping @MainActor @Sendable (Duration) async throws -> Void = {
                    try await Task.sleep(until: RevealPacing.origin.advanced(by: $0), clock: .continuous)
                }) {
        self.interval = interval
        self.idle = idle
        self.now = now
        self.sleep = sleep
    }

    /// Os dois prazos no estado da janela; `nil` suspende a entrega.
    func pace(_ activity: WindowActivity) -> (interval: Duration, idle: Duration)? {
        if activity == .focused { return (interval, idle) }
        let pace = RefreshPace(activity)
        guard let interval = pace.reveal, let idle = pace.revealIdle else { return nil }
        return (interval, idle)
    }

    public static let origin = ContinuousClock.now
}
