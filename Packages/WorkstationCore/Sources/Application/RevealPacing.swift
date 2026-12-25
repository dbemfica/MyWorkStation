/// Ritmo da entrega da resposta em blocos. Os testes trocam o relógio e a espera.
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

    public static let origin = ContinuousClock.now
}
