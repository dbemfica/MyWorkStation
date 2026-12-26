/// Etapa da atualização do app. A busca e a instalação só começam por ação da pessoa.
public enum AppUpdateState: Hashable, Sendable {
    case idle
    case checking
    /// `percent` é `nil` quando o servidor não informa o tamanho.
    case downloading(version: String, percent: Int?)
    case preparing(version: String)
    case ready(version: String)
    case installing(version: String)
    case upToDate
    case failed(NormalizedError)

    public enum Action: Hashable, Sendable { case check, install }

    public var action: Action? {
        switch self {
        case .idle, .upToDate, .failed: .check
        case .ready: .install
        case .checking, .downloading, .preparing, .installing: nil
        }
    }

    public var isBusy: Bool { action == nil }

    public var title: String {
        switch self {
        case .idle: "Buscar atualizações"
        case .checking: "Buscando atualizações…"
        case .downloading(let version, _): "Baixando a versão \(version)"
        case .preparing(let version): "Preparando a versão \(version)…"
        case .ready(let version): "Versão \(version) pronta"
        case .installing(let version): "Instalando a versão \(version)…"
        case .upToDate: "Você já tem a versão mais recente"
        case .failed: "Não foi possível atualizar"
        }
    }

    public var detail: String? {
        switch self {
        case .idle: "A nova versão é baixada e preparada automaticamente."
        case .downloading(_, let percent): percent.map { "\($0)%" }
        case .ready: "O app será fechado e aberto de novo."
        case .failed(let error): [error.message, error.recovery].compactMap { $0 }.joined(separator: " ")
        case .checking, .preparing, .installing, .upToDate: nil
        }
    }

    public var actionTitle: String? {
        switch self {
        case .idle: "Buscar atualizações"
        case .upToDate: "Buscar novamente"
        case .failed: "Tentar novamente"
        case .ready: "Reiniciar e atualizar"
        case .checking, .downloading, .preparing, .installing: nil
        }
    }

    public static func percent(received: UInt64, expected: UInt64) -> Int? {
        guard expected > 0 else { return nil }
        return Int(Double(min(received, expected)) / Double(expected) * 100)
    }
}
