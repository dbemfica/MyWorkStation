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

    public var title: AppText {
        switch self {
        case .idle: AppText("domain.checkForUpdates", "Buscar atualizações")
        case .checking: AppText("domain.checkingForUpdates", "Buscando atualizações…")
        case .downloading(let version, _): AppText("domain.downloadingVersionVersion", "Baixando a versão \(version)", version)
        case .preparing(let version): AppText("domain.preparingVersionVersion", "Preparando a versão \(version)…", version)
        case .ready(let version): AppText("domain.versionVersionIsReady", "Versão \(version) pronta", version)
        case .installing(let version): AppText("domain.installingVersionVersion", "Instalando a versão \(version)…", version)
        case .upToDate: AppText("domain.youAlreadyHaveTheLatestVersion", "Você já tem a versão mais recente")
        case .failed: AppText("domain.couldntUpdate", "Não foi possível atualizar")
        }
    }

    public var detail: AppText? {
        switch self {
        case .idle: AppText("domain.theNewVersionDownloadsAndGets", "A nova versão é baixada e preparada automaticamente.")
        case .downloading(_, let percent): percent.map { .verbatim("\($0)%") }
        case .ready: AppText("domain.theAppWillCloseAndOpen", "O app será fechado e aberto de novo.")
        case .failed(let error): error.shownText
        case .checking, .preparing, .installing, .upToDate: nil
        }
    }

    public var actionTitle: AppText? {
        switch self {
        case .idle: AppText("domain.checkForUpdates", "Buscar atualizações")
        case .upToDate: AppText("domain.checkAgain", "Buscar novamente")
        case .failed: AppText("domain.tryAgain", "Tentar novamente")
        case .ready: AppText("domain.restartAndUpdate", "Reiniciar e atualizar")
        case .checking, .downloading, .preparing, .installing: nil
        }
    }

    public static func percent(received: UInt64, expected: UInt64) -> Int? {
        guard expected > 0 else { return nil }
        return Int(Double(min(received, expected)) / Double(expected) * 100)
    }
}
