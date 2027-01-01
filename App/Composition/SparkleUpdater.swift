import Foundation
import Sparkle
import Domain
import Application
import Adapters

/// Atualização pelo Sparkle, sem as janelas dele: cada etapa vira um `AppUpdateState`.
/// O Sparkle só é iniciado na primeira busca pedida pela pessoa.
@MainActor
final class SparkleUpdater: NSObject, AppUpdatePort {
    typealias Reply = (SPUUserUpdateChoice) -> Void

    var onChange: ((AppUpdateState) -> Void)?
    private let bundle: Bundle
    private var updater: SPUUpdater?
    private var version = ""
    private var expected: UInt64 = 0
    private var received: UInt64 = 0
    /// Última etapa enviada; decide o que fazer quando o Sparkle encerra a sessão.
    private var last = AppUpdateState.idle
    private var installReply: Reply?
    private var retryQuit: (() -> Void)?

    init(bundle: Bundle = .main) { self.bundle = bundle }

    // MARK: Pedidos da pessoa

    func check() {
        last = .checking
        guard let key = bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String, !key.isEmpty else {
            return send(.failed(NormalizedError(code: "update-key", message: AppText("app.thisBuildDoesntReceiveUpdates", "Esta compilação não recebe atualizações."),
                                                recovery: AppText("app.downloadTheVersionPublishedOnGitHub", "Baixe a versão publicada no GitHub."))))
        }
        do {
            let updater = try updater ?? start()
            guard !updater.sessionInProgress else {
                return send(.failed(NormalizedError(code: "update-busy", message: AppText("app.thePreviousAttemptIsStillFinishing", "A tentativa anterior ainda está terminando."),
                                                    recovery: AppText("app.tryAgainInAMoment", "Tente de novo em instantes."))))
            }
            updater.checkForUpdates()
        } catch {
            send(.failed(Self.normalized(error)))
        }
    }

    func install() {
        if let reply = installReply {
            installReply = nil
            reply(.install)
        } else {
            retryQuit?()
        }
    }

    private func start() throws -> SPUUpdater {
        let new = SPUUpdater(hostBundle: bundle, applicationBundle: bundle, userDriver: self, delegate: nil)
        try new.start()
        updater = new
        return new
    }

    // MARK: Etapas

    private func send(_ state: AppUpdateState) {
        last = state
        onChange?(state)
    }

    func found(version: String, isInformationOnly: Bool, isInstalling: Bool, reply: @escaping Reply) {
        self.version = version
        retryQuit = nil
        if isInformationOnly {
            reply(.dismiss)
            send(.failed(NormalizedError(code: "update-manual", message: AppText("app.versionVersionNeedsToBeInstalled", "A versão \(version) precisa ser instalada manualmente.", version),
                                         recovery: AppText("app.downloadItFromGitHub", "Baixe-a no GitHub."))))
        } else if isInstalling {
            // Já preparada numa busca anterior: aceitar agora reiniciaria o app sem o clique final.
            installReply = reply
            send(.ready(version: version))
        } else {
            send(.downloading(version: version, percent: nil))
            reply(.install)
        }
    }

    static func normalized(_ error: any Error) -> NormalizedError {
        let error = error as NSError
        let code = "update-\(error.code)"
        guard error.domain == SUSparkleErrorDomain else {
            return NormalizedError(code: code, message: DiagnosticRedactor.redact(error.localizedDescription))
        }
        // A recusa da assinatura chega dentro de um erro genérico de instalação.
        let causes = Array(sequence(first: error) { $0.userInfo[NSUnderlyingErrorKey] as? NSError }.prefix(8))
        let rejected = causes.contains { cause in
            cause.domain == SUSparkleErrorDomain
                && [SUError.signatureError, .validationError].contains { Int($0.rawValue) == cause.code }
        }
        if !rejected, let status = serverStatus(in: causes) {
            return NormalizedError(code: code, message: AppText("app.theUpdateIsntAvailableRightNow", "A atualização não está disponível no momento."),
                                   recovery: AppText("app.theServerRespondedWithErrorStatus", "O servidor respondeu com o erro \(status). Tente de novo mais tarde.", "\(status)"))
        }
        switch rejected ? .validationError : SUError(rawValue: OSStatus(error.code)) {
        case .runningFromDiskImageError, .runningTranslocated, .installationWriteNoPermissionError:
            return NormalizedError(code: code, message: AppText("app.theAppCantBeUpdatedIn", "O app não pode ser atualizado nesta pasta."),
                                   recovery: AppText("app.moveMyWorkstationToApplicationsAnd", "Mova o My Workstation para Aplicativos e abra de novo."))
        case .appcastParseError, .appcastError, .resumeAppcastError, .downloadError:
            return NormalizedError(code: code, message: AppText("app.couldntDownloadTheUpdate", "Não foi possível baixar a atualização."),
                                   recovery: AppText("app.checkYourConnectionAndTryAgain", "Confira sua conexão e tente de novo."))
        case .signatureError, .validationError, .insufficientSigningError, .noPublicDSAFoundError:
            return NormalizedError(code: code, message: AppText("app.theUpdateDidntPassTheSecurity", "A atualização não passou na verificação de segurança e foi descartada."))
        case .installationCanceledError, .authenticationFailure, .installationAuthorizeLaterError:
            return NormalizedError(code: code, message: AppText("app.theInstallationWasCanceled", "A instalação foi cancelada."))
        default:
            return NormalizedError(code: code, message: AppText("app.theInstallationDidntFinish", "A instalação não foi concluída."),
                                   recovery: AppText("app.detailsRedact", "Detalhe: \(DiagnosticRedactor.redact(error.localizedDescription))", DiagnosticRedactor.redact(error.localizedDescription)))
        }
    }

    /// Código HTTP recusado pelo Sparkle. Ele só vem no fim do texto do erro, como em "not found (404)".
    private static func serverStatus(in causes: [NSError]) -> String? {
        causes.lazy
            .filter { $0.domain == SUSparkleErrorDomain && $0.code == Int(SUError.downloadError.rawValue) }
            .compactMap { $0.localizedDescription.firstMatch(of: /\(([45]\d{2})\)$/).map { String($0.1) } }
            .first
    }
}

extension SparkleUpdater: SPUUserDriver {
    /// Nunca liga buscas automáticas nem envia dados do Mac.
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: false, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) { send(.checking) }

    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping Reply) {
        found(version: item.displayVersionString, isInformationOnly: item.isInformationOnlyUpdate,
              isInstalling: state.stage == .installing, reply: reply)
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}

    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        let reason = ((error as NSError).userInfo[SPUNoUpdateFoundReasonKey] as? NSNumber)
            .flatMap { SPUNoUpdateFoundReason(rawValue: OSStatus($0.intValue)) }
        if reason == .systemIsTooOld {
            send(.failed(NormalizedError(code: "update-system", message: AppText("app.theNewVersionRequiresANewer", "A nova versão exige um macOS mais recente."))))
        } else {
            send(.upToDate)
        }
        acknowledgement()
    }

    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        send(.failed(Self.normalized(error)))
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        (expected, received) = (0, 0)
        send(.downloading(version: version, percent: nil))
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) { expected = expectedContentLength }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        received += length
        send(.downloading(version: version, percent: AppUpdateState.percent(received: received, expected: expected)))
    }

    func showDownloadDidStartExtractingUpdate() { send(.preparing(version: version)) }
    func showExtractionReceivedProgress(_ progress: Double) {}

    func showReady(toInstallAndRelaunch reply: @escaping Reply) {
        installReply = reply
        send(.ready(version: version))
    }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        retryQuit = applicationTerminated ? nil : retryTerminatingApplication
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }

    /// Fim da sessão do Sparkle. O resultado já mostrado continua na tela; uma etapa interrompida volta ao início.
    func dismissUpdateInstallation() {
        installReply = nil
        retryQuit = nil
        if last.action != .check { send(.idle) }
    }
}
