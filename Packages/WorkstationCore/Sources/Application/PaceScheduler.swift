/// Relógio monotônico das esperas da interface. Os testes usam um relógio virtual.
@MainActor
public protocol PaceScheduler: AnyObject {
    /// Instante atual, contado de uma origem qualquer.
    var now: Duration { get }
    /// Executa a ação uma vez no instante dado. A espera vale enquanto o retorno for guardado.
    func schedule(at deadline: Duration, _ action: @escaping @MainActor () -> Void) -> PaceWait
}

/// Espera em curso. Cancelada ou solta, a ação não roda, mesmo que a tarefa por trás acorde depois.
@MainActor
public final class PaceWait {
    private var action: (@MainActor () -> Void)?
    /// Encerra a tarefa por trás da espera.
    var onCancel: (() -> Void)?

    public init(_ action: @escaping @MainActor () -> Void) { self.action = action }

    public var isPending: Bool { action != nil }

    public func fire() {
        let action = action
        self.action = nil
        onCancel = nil
        action?()
    }

    public func cancel() {
        action = nil
        onCancel?()
        onCancel = nil
    }

    isolated deinit { onCancel?() }
}

/// Relógio do sistema, que não anda para trás.
@MainActor
public final class SystemPaceScheduler: PaceScheduler {
    public static let shared = SystemPaceScheduler()
    private let origin = ContinuousClock.now

    public var now: Duration { origin.duration(to: .now) }

    public func schedule(at deadline: Duration, _ action: @escaping @MainActor () -> Void) -> PaceWait {
        let wait = PaceWait(action)
        let instant = origin.advanced(by: deadline)
        let task = Task { [weak wait] in
            do { try await Task.sleep(until: instant, clock: .continuous) } catch { return }
            wait?.fire()
        }
        wait.onCancel = { task.cancel() }
        return wait
    }
}
