import Foundation
import Observation
import Domain

/// Atualização de transcrição vinda do motor local.
public struct TranscriptUpdate: Sendable, Equatable {
    public var text: String
    public var isFinal: Bool
    public init(text: String, isFinal: Bool) {
        self.text = text
        self.isFinal = isFinal
    }
}

public enum SpeechAvailability: Sendable, Equatable {
    case ready
    case modelNotInstalled
    case unsupported
}

public enum SpeechPermission: Sendable, Equatable {
    case granted
    case microphoneDenied
    case speechDenied
}

public enum SpeechFailure: Error, Sendable, Equatable {
    case deviceLost
    case modelUnavailable
    case engine(AppText)
}

/// Porta de reconhecimento de fala executado no Mac. O áudio nunca sai do adaptador.
public protocol SpeechRecognitionPort: AnyObject, Sendable {
    /// Identifica o motor (ex.: "SpeechTranscriber", "DictationTranscriber", "Simulado").
    var engineName: String { get }
    func availability(localeID: String) async -> SpeechAvailability
    func requestPermissions() async -> SpeechPermission
    func installModel(localeID: String, progress: @escaping @Sendable (Double) -> Void) async throws
    /// Inicia a captura. O fluxo entrega parciais e finais; termina após `stop` ou `cancel`.
    func start(localeID: String) async throws -> AsyncThrowingStream<TranscriptUpdate, Error>
    /// Encerra a captura e finaliza o texto pendente.
    func stop() async
    /// Encerra a captura e descarta o que não foi finalizado.
    func cancel() async
}

public enum DictationPhase: Sendable, Equatable {
    public enum Permission: Sendable, Equatable { case microphone, speech }
    case idle
    case preparing
    case installingModel(progress: Double)
    case listening(partial: String)
    case processing
    case review
    case permissionDenied(Permission)
    case modelMissing(localeID: String)
    case unsupported(localeID: String)
    case cancelled
    case failed(AppText)

    public var isCapturing: Bool {
        switch self {
        case .preparing, .listening, .processing: true
        default: false
        }
    }

    /// Texto curto para o rodapé do compositor e anúncios de acessibilidade.
    public var message: AppText {
        switch self {
        case .idle: .verbatim("")
        case .preparing: AppText("core.preparingDictation", "Preparando o ditado…")
        case .installingModel(let p): AppText("core.downloadingApplesSpeechModelInt", "Baixando o modelo de fala da Apple… \(Int(p * 100))%", Int(p * 100))
        case .listening: AppText("core.listeningStopInsertsTheTextFor", "Ouvindo… Parar insere o texto para revisão; Esc cancela.")
        case .processing: AppText("core.processingSpeech", "Processando a fala…")
        case .review: AppText("core.reviewTheTextBeforeSending", "Revise o texto antes de enviar.")
        case .permissionDenied(.microphone):
            AppText("core.microphoneAccessDeniedAllowItIn", "Acesso ao microfone negado. Libere em Ajustes do Sistema › Privacidade e Segurança › Microfone. Você pode continuar digitando.")
        case .permissionDenied(.speech):
            AppText("core.speechRecognitionDeniedAllowItIn", "Reconhecimento de fala negado. Libere em Ajustes do Sistema › Privacidade e Segurança › Reconhecimento de Fala. Você pode continuar digitando.")
        case .modelMissing(let id): AppText("core.theLocalSpeechModelForName", "O modelo de fala local para \(DictationLanguages.name(id)) não está instalado.", DictationLanguages.name(id))
        case .unsupported(let id): AppText("core.thisMacDoesntOfferLocalRecognition", "Este Mac não oferece reconhecimento local para \(DictationLanguages.name(id)). Você pode continuar a digitar.", DictationLanguages.name(id))
        case .cancelled: AppText("core.dictationCanceledNothingWasInserted", "Ditado cancelado. Nada foi inserido.")
        case .failed(let message): message
        }
    }
}

public enum DictationLanguages {
    public static let options: [(id: String, name: AppText)] = [("pt-BR", AppText("core.portugueseBrazil", "Português (Brasil)")), ("en-US", AppText("core.englishUs", "Inglês (EUA)"))]
    public static func name(_ id: String) -> AppText { options.first { $0.id == id }?.name ?? .verbatim(id) }
}

/// Coordena a máquina de estados do ditado: ocioso → preparando → ouvindo → processando →
/// revisão, com caminhos para permissão negada, modelo ausente, cancelado e erro.
/// O texto final é inserido no rascunho; o envio continua explícito.
@MainActor
@Observable
public final class DictationController {
    public private(set) var phase: DictationPhase = .idle
    public private(set) var activeSession: SessionID?
    public private(set) var notice: AppText?
    public private(set) var startedAt: Date?
    public private(set) var progressHistory: [Double] = []
    public var engineName: String { speech.engineName }

    private let speech: any SpeechRecognitionPort
    private let insert: (SessionID, String) -> Void
    private var finals: [String] = []
    private var listenTask: Task<Void, Never>?
    private var pendingLocale: String?

    public init(speech: any SpeechRecognitionPort, insert: @escaping (SessionID, String) -> Void) {
        self.speech = speech
        self.insert = insert
    }

    public func isListening(_ session: SessionID) -> Bool { activeSession == session && phase.isCapturing }

    public func phase(for session: SessionID) -> DictationPhase { activeSession == session ? phase : .idle }

    public func toggle(session: SessionID, localeID: String) async {
        if isListening(session) { await stop() } else { await start(session: session, localeID: localeID) }
    }

    public func start(session: SessionID, localeID: String) async {
        if phase.isCapturing { await cancel() }
        activeSession = session
        notice = nil
        finals = []
        phase = .preparing
        switch await speech.availability(localeID: localeID) {
        case .unsupported:
            phase = .unsupported(localeID: localeID)
            return
        case .modelNotInstalled:
            pendingLocale = localeID
            phase = .modelMissing(localeID: localeID)
            return
        case .ready: break
        }
        switch await speech.requestPermissions() {
        case .microphoneDenied: phase = .permissionDenied(.microphone); return
        case .speechDenied: phase = .permissionDenied(.speech); return
        case .granted: break
        }
        do {
            let stream = try await speech.start(localeID: localeID)
            phase = .listening(partial: "")
            startedAt = Date()
            listenTask = Task { [weak self] in
                do {
                    for try await update in stream { self?.receive(update) }
                } catch {
                    self?.failed(error)
                }
            }
        } catch {
            failed(error)
        }
    }

    public func stop() async {
        guard phase.isCapturing else { return }
        phase = .processing
        await speech.stop()
        await listenTask?.value
        listenTask = nil
        startedAt = nil
        guard case .processing = phase else { return }
        let text = finals.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        finals = []
        if text.isEmpty {
            phase = .idle
            notice = AppText("core.noSpeechRecognized", "Nenhuma fala reconhecida.")
        } else if let session = activeSession {
            insert(session, text)
            phase = .review
        }
    }

    public func cancel() async {
        guard phase.isCapturing || phase == .preparing else { return }
        listenTask?.cancel()
        listenTask = nil
        await speech.cancel()
        finals = []
        startedAt = nil
        phase = .cancelled
    }

    public func installModel() async {
        guard case .modelMissing(let localeID) = phase else { return }
        progressHistory = []
        phase = .installingModel(progress: 0)
        do {
            try await speech.installModel(localeID: localeID) { [weak self] value in
                Task { @MainActor [weak self] in self?.recordProgress(value) }
            }
            await Task.yield()
            phase = .idle
            notice = AppText("core.modelInstalledClickDictateToStart", "Modelo instalado. Toque em Ditar para começar.")
        } catch {
            phase = .failed(AppText("core.couldntInstallTheSpeechModelCheck", "Não foi possível instalar o modelo de fala. Verifique a rede e tente novamente."))
        }
    }

    /// Consulta o suporte e o modelo instalado para um idioma, sem iniciar captura.
    public func availability(localeID: String) async -> SpeechAvailability {
        await speech.availability(localeID: localeID)
    }

    /// Prepara o modelo de um idioma a partir de Configurações.
    public func prepareModel(localeID: String) async {
        guard !phase.isCapturing else { return }
        activeSession = nil
        phase = .modelMissing(localeID: localeID)
        await installModel()
    }

    /// Limpa avisos terminais (revisão, cancelado, erro) quando o usuário edita ou troca de sessão.
    public func dismiss() {
        guard !phase.isCapturing, phase != .preparing else { return }
        if case .installingModel = phase { return }
        phase = .idle
        notice = nil
    }

    private func recordProgress(_ value: Double) {
        progressHistory.append(value)
        if case .installingModel = phase { phase = .installingModel(progress: value) }
    }

    private func receive(_ update: TranscriptUpdate) {
        if update.isFinal {
            finals.append(update.text)
            if case .listening = phase { phase = .listening(partial: "") }
        } else if case .listening = phase {
            phase = .listening(partial: update.text)
        }
    }

    private func failed(_ error: Error) {
        guard phase.isCapturing else { return }
        finals = []
        startedAt = nil
        let message: AppText = switch error as? SpeechFailure {
        case .deviceLost: AppText("core.theMicrophoneWasDisconnectedConnectA", "O microfone foi desconectado. Conecte um microfone e tente novamente.")
        case .modelUnavailable: AppText("core.theLocalSpeechModelBecameUnavailable", "O modelo de fala local ficou indisponível. Reinstale em Configurações › Ditado.")
        case .engine(let detail): AppText("core.transcriptionFailedDetail", "Falha na transcrição: \(detail)", detail)
        case nil: AppText("core.transcriptionFailedTryAgain", "Falha na transcrição. Tente novamente.")
        }
        phase = .failed(message)
    }

    // Auxiliares de teste.
    public func waitForPartial(_ text: String) async {
        for _ in 0..<200 where phase != .listening(partial: text) { try? await Task.sleep(for: .milliseconds(5)) }
    }
    public func waitForPhaseChange(from old: DictationPhase) async {
        for _ in 0..<200 where phase == old { try? await Task.sleep(for: .milliseconds(5)) }
    }
}
