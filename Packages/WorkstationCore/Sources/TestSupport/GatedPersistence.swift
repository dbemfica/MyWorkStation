import Foundation
import Domain
import Application

/// Armazenamento simulado que pode segurar cada gravação até o teste liberar, e falhar quando pedido.
public final class GatedPersistence: PersistencePort, @unchecked Sendable {
    private let lock = NSLock()
    private let gate = DispatchSemaphore(value: 0)
    private var _saved: [PersistedState] = []
    private var _started = 0
    private var _active = 0
    private var _maxActive = 0
    private var _failures = 0
    private var _savedOnMain = false
    private let gated: Bool

    public init(gated: Bool = false) { self.gated = gated }

    /// Estados gravados com sucesso, em ordem.
    public var saved: [PersistedState] { lock.withLock { _saved } }
    public var started: Int { lock.withLock { _started } }
    public var maxActive: Int { lock.withLock { _maxActive } }
    public var savedOnMain: Bool { lock.withLock { _savedOnMain } }

    /// Faz falhar as próximas `count` gravações.
    public func failNext(_ count: Int) { lock.withLock { _failures = count } }
    /// Libera uma gravação segura.
    public func release() { gate.signal() }

    public func load() -> PersistenceLoadResult { .empty }

    public func save(_ state: PersistedState) throws {
        let onMain = Thread.isMainThread
        lock.withLock {
            _started += 1
            _active += 1
            _maxActive = max(_maxActive, _active)
            if onMain { _savedOnMain = true }
        }
        if gated { gate.wait() }
        let fails = lock.withLock {
            _active -= 1
            guard _failures > 0 else { _saved.append(state); return false }
            _failures -= 1
            return true
        }
        if fails { throw NormalizedError(code: "disk", message: "disco simulado cheio") }
    }
}
