import Foundation
import Domain
import Application

/// Conector simulado e determinístico, sempre identificado como simulado.
public final class FakeConnector: WorkstationConnector, @unchecked Sendable {
    public let descriptor: ConnectorDescriptor
    private let lock = NSLock()
    private var _state: ConnectionState
    private var _prerequisite: ConnectionState?
    private var _capabilities: [Capability: CapabilityStatus]
    public var nextTestResult: ConnectionState? {
        get { lock.withLock { _nextTest } }
        set { lock.withLock { _nextTest = newValue } }
    }
    private var _nextTest: ConnectionState?
    public private(set) var calls: [String] = []

    public init(id: String, displayName: String, kind: ConnectorKind = .service, navigation: RailPlacement = .none,
                capabilities: [Capability: CapabilityStatus] = [:], initialState: ConnectionState = .disconnected,
                prerequisite: ConnectionState? = nil) {
        self.descriptor = ConnectorDescriptor(id: ConnectorID(id), displayName: displayName, kind: kind,
                                              summary: .verbatim("Conector simulado para desenvolvimento e testes."),
                                              navigation: navigation, declaredCapabilities: Array(capabilities.keys),
                                              isSimulated: true)
        self._state = initialState
        self._capabilities = capabilities
        self._prerequisite = prerequisite
    }

    public func setState(_ state: ConnectionState) { lock.withLock { _state = state } }

    private func record(_ call: String) { lock.withLock { calls.append(call) } }

    public func checkPrerequisites() async -> ConnectionState {
        record("prerequisites")
        return lock.withLock { _prerequisite ?? _state }
    }
    public func currentState() async -> ConnectionState { lock.withLock { _state } }
    public func connect() async -> ConnectionState {
        record("connect")
        return lock.withLock {
            _state = .ready(ConnectionDetails(account: "simulado@exemplo.local"))
            return _state
        }
    }
    public func testConnection() async -> ConnectionState {
        record("test")
        return lock.withLock {
            if let next = _nextTest { _state = next; _nextTest = nil }
            return _state
        }
    }
    public func disconnect() async -> ConnectionState {
        record("disconnect")
        return lock.withLock {
            _state = .disconnected
            return _state
        }
    }
    public func capabilities() async -> [Capability: CapabilityStatus] { lock.withLock { _capabilities } }
}

/// Runtime de agente controlado pelo teste: registra pedidos e emite eventos sob demanda.
public final class FakeAgentRuntime: AgentRuntimePort, @unchecked Sendable {
    public let providerID: ConnectorID
    private let lock = NSLock()
    private var _requests: [AgentTurnRequest] = []
    private var continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation?
    private var _cancelled: [RunID] = []
    private var _decisions: [String: ApprovalDecision] = [:]
    private var _responses: [String: QuestionResponse] = [:]
    private var _steers: [(runID: RunID, text: String)] = []
    private var _restarts: [(sessionID: SessionID, providerSessionRef: String?)] = []
    public var models: [ModelDescriptor] = []
    public var capabilities = AgentRuntimeCapabilities.none
    /// Erro devolvido pelo próximo steer, se definido.
    public var steerError: NormalizedError?

    public init(providerID: ConnectorID) { self.providerID = providerID }

    public var requests: [AgentTurnRequest] { lock.withLock { _requests } }
    public var cancelled: [RunID] { lock.withLock { _cancelled } }
    public var questionResponses: [String: QuestionResponse] { lock.withLock { _responses } }
    public var approvalDecisions: [String: ApprovalDecision] { lock.withLock { _decisions } }
    public var steers: [(runID: RunID, text: String)] { lock.withLock { _steers } }
    public var runtimeCapabilities: AgentRuntimeCapabilities { capabilities }
    /// Sugestão devolvida depois de cada turno, se definida.
    public var suggestion: String?

    public func promptSuggestion(sessionID: SessionID) async -> String? { suggestion }
    /// Texto devolvido por `generateText`, se definido.
    public var generatedText: String?
    private var _generationRequests: [TextGenerationRequest] = []
    public var generationRequests: [TextGenerationRequest] { lock.withLock { _generationRequests } }

    public func generateText(_ request: TextGenerationRequest) async throws -> String {
        lock.withLock { _generationRequests.append(request) }
        guard let generatedText else { throw NormalizedError(code: "generation", message: "sem texto") }
        return generatedText
    }
    public var restarts: [(sessionID: SessionID, providerSessionRef: String?)] { lock.withLock { _restarts } }

    public func restartSession(sessionID: SessionID, providerSessionRef: String?) async {
        lock.withLock { _restarts.append((sessionID, providerSessionRef)) }
    }

    private var _closed: [SessionID] = []
    /// Sessões que o app mandou encerrar.
    public var closed: [SessionID] { lock.withLock { _closed } }
    public func closeSession(sessionID: SessionID) async { lock.withLock { _closed.append(sessionID) } }

    public func waitForRestarts(_ count: Int) async {
        for _ in 0..<400 where restarts.count < count { try? await Task.sleep(for: .milliseconds(5)) }
    }

    public func steer(runID: RunID, request: AgentTurnRequest) async throws {
        if let steerError { throw steerError }
        lock.withLock { _steers.append((runID, request.text)) }
    }

    public func waitForSteers(_ count: Int) async {
        for _ in 0..<400 where steers.count < count { try? await Task.sleep(for: .milliseconds(5)) }
    }

    public func availableModels() async throws -> [ModelDescriptor] { models }

    public func startTurn(_ request: AgentTurnRequest) -> AsyncThrowingStream<AgentEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream<AgentEvent, Error>.makeStream()
        lock.withLock {
            _requests.append(request)
            self.continuation = continuation
        }
        return stream
    }

    public func emit(_ event: AgentEvent) {
        let c = lock.withLock { continuation }
        c?.yield(event)
        switch event {
        case .completed, .failed, .cancelled: c?.finish()
        default: break
        }
    }

    // MARK: Turnos do próprio agente

    private let signals = AsyncStream<AgentSessionSignal>.makeStream()
    private var _stoppedBackground: [SessionID] = []
    public var stoppedBackground: [SessionID] { lock.withLock { _stoppedBackground } }

    public func sessionSignals() -> AsyncStream<AgentSessionSignal> { signals.stream }
    public func stopBackgroundTasks(sessionID: SessionID) async { lock.withLock { _stoppedBackground.append(sessionID) } }

    /// O agente volta a trabalhar sozinho; os próximos `emit` vão para este turno. Sem `runID`, nada é emitido.
    public func startOwnTurn(_ id: SessionID, runID: RunID?) {
        let (stream, continuation) = AsyncThrowingStream<AgentEvent, Error>.makeStream()
        lock.withLock { self.continuation = continuation }
        if let runID { continuation.yield(.accepted(runID: runID, providerSessionRef: "ref")) }
        signals.continuation.yield(.turnStarted(id, events: stream))
    }

    public func finishOwnTurn() { lock.withLock { continuation }?.finish() }

    public func changeGoal(_ id: SessionID, _ goal: SessionGoal?) { signals.continuation.yield(.goalChanged(id, goal)) }

    public func changeBackgroundTasks(_ id: SessionID, _ tasks: [BackgroundTask]) {
        signals.continuation.yield(.backgroundTasksChanged(id, tasks))
    }

    public func waitForRequests(_ count: Int) async {
        for _ in 0..<400 where requests.count < count {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    public func cancelTurn(runID: RunID) async { lock.withLock { _cancelled.append(runID) } }

    public func respond(to approval: ApprovalRequest, decision: ApprovalDecision) async {
        lock.withLock { _decisions[approval.id] = decision }
    }

    public func respond(to question: QuestionRequest, response: QuestionResponse) async {
        lock.withLock { _responses[question.id] = response }
    }
}

/// Reconhecedor de fala simulado para testes e prévias. Nunca usa microfone.
public final class FakeSpeechRecognizer: SpeechRecognitionPort, @unchecked Sendable {
    public let engineName = "Simulado"
    private let lock = NSLock()
    public var availability: [String: SpeechAvailability] = [:]
    public var permission: SpeechPermission = .granted
    public var installProgress: [Double] = [1.0]
    public var installError = false
    public private(set) var installed: [String] = []
    public private(set) var startedLocales: [String] = []
    public private(set) var stopped = 0
    public private(set) var cancelled = 0
    private var continuation: AsyncThrowingStream<TranscriptUpdate, Error>.Continuation?

    public init() {}

    public func availability(localeID: String) async -> SpeechAvailability { lock.withLock { availability[localeID] ?? .ready } }
    public func requestPermissions() async -> SpeechPermission { permission }

    public func installModel(localeID: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        if installError { throw SpeechFailure.modelUnavailable }
        for value in installProgress {
            progress(value)
            try? await Task.sleep(for: .milliseconds(2))
        }
        lock.withLock {
            installed.append(localeID)
            availability[localeID] = .ready
        }
    }

    public func start(localeID: String) async throws -> AsyncThrowingStream<TranscriptUpdate, Error> {
        let (stream, continuation) = AsyncThrowingStream<TranscriptUpdate, Error>.makeStream()
        lock.withLock {
            startedLocales.append(localeID)
            self.continuation = continuation
        }
        return stream
    }

    public func emit(_ update: TranscriptUpdate) { lock.withLock { continuation }?.yield(update) }
    public func fail(_ failure: SpeechFailure) { lock.withLock { continuation }?.finish(throwing: failure) }

    public func stop() async {
        lock.withLock {
            stopped += 1
            continuation?.finish()
            continuation = nil
        }
    }

    public func cancel() async {
        lock.withLock {
            cancelled += 1
            continuation?.finish()
            continuation = nil
        }
    }
}
