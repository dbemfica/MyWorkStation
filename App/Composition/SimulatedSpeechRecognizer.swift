import Foundation
import Application

/// Reconhecedor simulado usado somente com `-uiTesting`. Não usa microfone e se identifica
/// como "Simulado" na interface; o texto vem marcado para nunca parecer transcrição real.
final class SimulatedSpeechRecognizer: SpeechRecognitionPort, @unchecked Sendable {
    let engineName = "Simulado"
    private let lock = NSLock()
    private var continuation: AsyncThrowingStream<TranscriptUpdate, Error>.Continuation?

    func availability(localeID: String) async -> SpeechAvailability { .ready }
    func requestPermissions() async -> SpeechPermission { .granted }
    func installModel(localeID: String, progress: @escaping @Sendable (Double) -> Void) async throws { progress(1) }

    func start(localeID: String) async throws -> AsyncThrowingStream<TranscriptUpdate, Error> {
        let (stream, continuation) = AsyncThrowingStream<TranscriptUpdate, Error>.makeStream()
        lock.withLock { self.continuation = continuation }
        continuation.yield(TranscriptUpdate(text: "[ditado simulado \(localeID)]", isFinal: true))
        return stream
    }

    func stop() async { lock.withLock { continuation?.finish(); continuation = nil } }
    func cancel() async { lock.withLock { continuation?.finish(); continuation = nil } }
}
