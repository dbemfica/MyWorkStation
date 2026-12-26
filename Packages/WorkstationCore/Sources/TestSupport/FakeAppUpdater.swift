import Application
import Domain

/// Atualizador em memória: registra os pedidos e só muda de estado quando o teste manda.
@MainActor
public final class FakeAppUpdater: AppUpdatePort {
    public var onChange: ((AppUpdateState) -> Void)?
    public private(set) var checks = 0
    public private(set) var installs = 0

    public init() {}

    public func check() { checks += 1 }
    public func install() { installs += 1 }
    public func send(_ state: AppUpdateState) { onChange?(state) }
}
