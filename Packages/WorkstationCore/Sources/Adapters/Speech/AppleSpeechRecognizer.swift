import Foundation
import Domain
import AVFoundation
import Speech
import Application

/// Reconhecimento de fala executado no Mac com `SpeechAnalyzer`.
/// Prefere `SpeechTranscriber`; usa `DictationTranscriber` quando o idioma ou o hardware
/// não oferecem o primeiro. O áudio fica em memória, só alimenta o analisador local e é
/// descartado ao parar ou cancelar.
public final class AppleSpeechRecognizer: SpeechRecognitionPort, @unchecked Sendable {
    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var analyzer: SpeechAnalyzer?
    private var inputContinuation: AsyncStream<AnalyzerInput>.Continuation?
    private var output: AsyncThrowingStream<TranscriptUpdate, Error>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var configObserver: NSObjectProtocol?
    private var lastEngine = "SpeechTranscriber"

    public init() {}

    public var engineName: String { lock.withLock { lastEngine } }

    enum Module {
        case speech(SpeechTranscriber)
        case dictation(DictationTranscriber)
        var module: any SpeechModule {
            switch self {
            case .speech(let m): m
            case .dictation(let m): m
            }
        }
        var name: String {
            switch self {
            case .speech: "SpeechTranscriber"
            case .dictation: "DictationTranscriber"
            }
        }
    }

    /// Escolhe o módulo local para o idioma: SpeechTranscriber se houver suporte, senão DictationTranscriber.
    func makeModule(localeID: String) async -> Module? {
        let requested = Locale(identifier: localeID)
        if SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested) {
            return .speech(SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: []))
        }
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: requested) {
            return .dictation(DictationTranscriber(locale: locale, preset: .progressiveShortDictation))
        }
        return nil
    }

    public func availability(localeID: String) async -> SpeechAvailability {
        guard let module = await makeModule(localeID: localeID) else { return .unsupported }
        switch await AssetInventory.status(forModules: [module.module]) {
        case .installed: return .ready
        case .supported, .downloading: return .modelNotInstalled
        case .unsupported: return .unsupported
        @unknown default: return .unsupported
        }
    }

    public func requestPermissions() async -> SpeechPermission {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return .granted
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio) ? .granted : .microphoneDenied
        default: return .microphoneDenied
        }
    }

    public func installModel(localeID: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let module = await makeModule(localeID: localeID) else { throw SpeechFailure.modelUnavailable }
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [module.module]) else {
            progress(1)
            return
        }
        let observation = request.progress.observe(\.fractionCompleted, options: [.initial, .new]) { p, _ in
            progress(p.fractionCompleted)
        }
        defer { observation.invalidate() }
        try await request.downloadAndInstall()
        progress(1)
    }

    public func start(localeID: String) async throws -> AsyncThrowingStream<TranscriptUpdate, Error> {
        await cancel()
        guard let module = await makeModule(localeID: localeID) else { throw SpeechFailure.modelUnavailable }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let naturalFormat = input.outputFormat(forBus: 0)
        guard naturalFormat.channelCount > 0 else { throw SpeechFailure.deviceLost }
        guard let analysisFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module.module], considering: naturalFormat) else {
            throw SpeechFailure.engine(AppText("adapters.incompatibleAudioFormat", "formato de áudio incompatível"))
        }
        let analyzer = SpeechAnalyzer(modules: [module.module])
        try await analyzer.prepareToAnalyze(in: analysisFormat)

        let (inputSequence, inputContinuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .unbounded)
        let (outputStream, output) = AsyncThrowingStream<TranscriptUpdate, Error>.makeStream()
        let converter = naturalFormat == analysisFormat ? nil : AVAudioConverter(from: naturalFormat, to: analysisFormat)

        input.installTap(onBus: 0, bufferSize: 4096, format: naturalFormat) { buffer, _ in
            if let converter {
                guard let converted = Self.convert(buffer, with: converter, to: analysisFormat) else { return }
                inputContinuation.yield(AnalyzerInput(buffer: converted))
            } else {
                inputContinuation.yield(AnalyzerInput(buffer: buffer))
            }
        }
        engine.prepare()
        try engine.start()
        try await analyzer.start(inputSequence: inputSequence)

        let results: Task<Void, Never> = Task {
            do {
                switch module {
                case .speech(let transcriber):
                    for try await r in transcriber.results { output.yield(TranscriptUpdate(text: String(r.text.characters), isFinal: r.isFinal)) }
                case .dictation(let transcriber):
                    for try await r in transcriber.results { output.yield(TranscriptUpdate(text: String(r.text.characters), isFinal: r.isFinal)) }
                }
                output.finish()
            } catch {
                output.finish(throwing: SpeechFailure.engine(.diagnostic(error.localizedDescription)))
            }
        }
        let observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            // Troca ou perda do dispositivo de entrada: encerra e descarta a captura.
            output.finish(throwing: SpeechFailure.deviceLost)
            Task { await self?.cancel() }
        }
        lock.withLock {
            self.engine = engine
            self.analyzer = analyzer
            self.inputContinuation = inputContinuation
            self.output = output
            self.resultsTask = results
            self.configObserver = observer
            self.lastEngine = module.name
        }
        return outputStream
    }

    public func stop() async {
        let (engine, analyzer, input, results) = takeCapture()
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        input?.finish()
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        await results?.value
        lock.withLock { output = nil }
    }

    public func cancel() async {
        let (engine, analyzer, input, results) = takeCapture()
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        input?.finish()
        await analyzer?.cancelAndFinishNow()
        results?.cancel()
        let out = lock.withLock { () -> AsyncThrowingStream<TranscriptUpdate, Error>.Continuation? in
            defer { output = nil }
            return output
        }
        out?.finish()
    }

    private func takeCapture() -> (AVAudioEngine?, SpeechAnalyzer?, AsyncStream<AnalyzerInput>.Continuation?, Task<Void, Never>?) {
        lock.withLock {
            defer {
                engine = nil
                analyzer = nil
                inputContinuation = nil
                resultsTask = nil
                if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
                configObserver = nil
            }
            return (engine, analyzer, inputContinuation, resultsTask)
        }
    }

    private static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 1
        guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        nonisolated(unsafe) var supplied = false
        var error: NSError?
        converter.convert(to: converted, error: &error) { _, status in
            if supplied { status.pointee = .noDataNow; return nil }
            supplied = true
            status.pointee = .haveData
            return buffer
        }
        return error == nil ? converted : nil
    }
}
