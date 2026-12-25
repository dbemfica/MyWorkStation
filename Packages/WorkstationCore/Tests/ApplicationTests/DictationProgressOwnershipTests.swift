import Testing
@testable import Application

@MainActor
struct DictationProgressOwnershipTests {
    @Test func retainedProgressHandlerDoesNotKeepControllerAlive() async {
        let speech = SpeechRecognizerWithRetainedProgress()
        var controller: DictationController? = DictationController(speech: speech) { _, _ in }
        weak var releasedController = controller

        await controller?.prepareModel(localeID: "pt-BR")
        #expect(await speech.progress != nil)

        controller = nil
        #expect(releasedController == nil)
    }
}

private actor SpeechRecognizerWithRetainedProgress: SpeechRecognitionPort {
    nonisolated let engineName = "Simulado"
    private(set) var progress: (@Sendable (Double) -> Void)?

    func availability(localeID: String) async -> SpeechAvailability { .modelNotInstalled }
    func requestPermissions() async -> SpeechPermission { .granted }

    func installModel(localeID: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        self.progress = progress
    }

    func start(localeID: String) async throws -> AsyncThrowingStream<TranscriptUpdate, Error> {
        throw SpeechFailure.modelUnavailable
    }

    func stop() async {}
    func cancel() async {}
}
