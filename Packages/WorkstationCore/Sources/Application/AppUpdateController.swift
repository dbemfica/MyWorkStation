import Observation
import Domain

/// Busca, baixa e instala novas versões do app.
@MainActor
public protocol AppUpdatePort: AnyObject {
    var onChange: ((AppUpdateState) -> Void)? { get set }
    /// Busca uma versão nova e, se houver, baixa e prepara. Termina em `ready`, `upToDate` ou `failed`.
    func check()
    /// Fecha o app, troca pela versão pronta e abre de novo. Pode ser repetido se a saída for cancelada.
    func install()
}

/// Atualização do app nas Configurações. Nada acontece sem um clique.
@MainActor
@Observable
public final class AppUpdateController {
    public private(set) var state = AppUpdateState.idle
    /// Mudanças publicadas, para os testes de desempenho.
    @ObservationIgnored public private(set) var publications = 0
    @ObservationIgnored private let port: any AppUpdatePort

    public init(port: any AppUpdatePort) {
        self.port = port
        port.onChange = { [weak self] in self?.publish($0) }
    }

    public func check() {
        guard state.action == .check else { return }
        publish(.checking)
        port.check()
    }

    public func install() {
        guard case .ready(let version) = state else { return }
        publish(.installing(version: version))
        port.install()
    }

    /// A pessoa desistiu de sair: a versão continua pronta.
    public func quitCancelled() {
        guard case .installing(let version) = state else { return }
        publish(.ready(version: version))
    }

    private func publish(_ new: AppUpdateState) {
        guard new != state else { return }
        state = new
        publications += 1
    }
}
