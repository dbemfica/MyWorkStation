import Foundation
import Domain
import Application

/// Agente simulado com várias contas: cada pasta vira um conector próprio, com runtime, estado e cota separados.
public final class FakeAccountAgent: WorkstationConnector, AgentRuntimePort, AgentAccountsPort, ConnectorConfigurable, @unchecked Sendable {
    public let descriptor: ConnectorDescriptor
    public let folder: String?
    public let runtime: FakeAgentRuntime
    public let defaultAccountFolder: String? = "/simulado/perfil-padrao"
    public let accountNotice: AppText?
    private let lock = NSLock()
    private var _state: ConnectionState
    private var _identity: String?
    private var _children: [String: FakeAccountAgent] = [:]
    private var _calls: [String] = []
    private var _prepared: [String] = []
    private var _windows: [UsageLimitWindow]?
    private var _tokens: [AccountTokenTotal]?
    private var _configuration: [String: String] = [:]
    private var _usageGate: (@Sendable () async -> Void)?
    private var _loginGate: (@Sendable () async -> Void)?

    public init(id: String = "agente", displayName: String = "Agente", folder: String? = nil, identity: String? = nil,
                state: ConnectionState? = nil, accountNotice: AppText? = nil) {
        descriptor = ConnectorDescriptor(id: ConnectorID(id), displayName: displayName, kind: .agent, summary: .verbatim("Agente sintético."),
                                         navigation: .none, declaredCapabilities: [.agentRuntime])
        self.folder = folder
        self.accountNotice = accountNotice
        runtime = FakeAgentRuntime(providerID: ConnectorID(id))
        var capabilities = AgentRuntimeCapabilities.none
        capabilities.multipleAccounts = true
        capabilities.usageLimits = true
        capabilities.tokenUsage = true
        capabilities.textGeneration = true
        capabilities.steer = true
        capabilities.queue = true
        capabilities.fork = true
        runtime.capabilities = capabilities
        _identity = identity
        _state = state ?? .loginRequired
    }

    /// A conta criada para a pasta, se já existe.
    public func child(_ folder: String) -> FakeAccountAgent? { lock.withLock { _children[folder] } }
    public var children: [FakeAccountAgent] { lock.withLock { Array(_children.values) } }
    public var calls: [String] { lock.withLock { _calls } }
    public var preparedFolders: [String] { lock.withLock { _prepared } }
    public var configuration: [String: String] { lock.withLock { _configuration } }

    /// Conta conectada com esta identidade, como se o login tivesse terminado.
    public func signIn(_ identity: String?, account: String? = nil) {
        lock.withLock {
            _identity = identity
            _state = .ready(ConnectionDetails(account: account ?? identity, identity: identity))
        }
    }
    public func setState(_ state: ConnectionState) { lock.withLock { _state = state } }
    public func setUsage(windows: [UsageLimitWindow]?, tokens: [AccountTokenTotal]? = nil) {
        lock.withLock { _windows = windows; _tokens = tokens }
    }
    /// Segura as leituras de cota até o teste liberar.
    public func holdUsage(_ gate: (@Sendable () async -> Void)?) { lock.withLock { _usageGate = gate } }
    /// Segura as leituras do login antes de um turno até o teste liberar.
    public func holdLogin(_ gate: (@Sendable () async -> Void)?) { lock.withLock { _loginGate = gate } }

    // MARK: Contas

    public func makeAccount(folder: String) -> any AgentAccountConnector {
        lock.withLock {
            if let known = _children[folder] { return known }
            let child = FakeAccountAgent(id: descriptor.id.rawValue, displayName: descriptor.displayName, folder: folder)
            child.runtime.models = runtime.models
            child.runtime.capabilities = runtime.capabilities
            _children[folder] = child
            return child
        }
    }

    public func prepareAccountFolder(_ folder: String) throws { lock.withLock { _prepared.append(folder) } }

    // MARK: Conector

    private func record(_ call: String) { lock.withLock { _calls.append(call) } }
    public func checkPrerequisites() async -> ConnectionState { lock.withLock { _state } }
    public func currentState() async -> ConnectionState {
        record("state")
        return lock.withLock { _state }
    }
    public func loginState() async -> ConnectionState {
        record("login")
        await lock.withLock { _loginGate }?()
        return lock.withLock { _state }
    }
    public func connect() async -> ConnectionState {
        record("connect")
        return lock.withLock {
            if !_state.isEstablished { _state = .ready(ConnectionDetails(account: _identity, identity: _identity)) }
            return _state
        }
    }
    public func testConnection() async -> ConnectionState { await currentState() }
    public func disconnect() async -> ConnectionState {
        record("disconnect")
        return lock.withLock {
            _state = .disconnected
            return _state
        }
    }
    public func capabilities() async -> [Capability: CapabilityStatus] { [.agentRuntime: .available] }
    public var configurationFields: [ConnectorConfigurationField] { [] }
    public func apply(configuration: [String: String]) async { lock.withLock { _configuration = configuration } }

    // MARK: Runtime

    public var providerID: ConnectorID { descriptor.id }
    public var runtimeCapabilities: AgentRuntimeCapabilities { runtime.capabilities }
    public func usageLimits() async -> [UsageLimitWindow]? {
        let (windows, gate) = lock.withLock { (_windows, _usageGate) }
        await gate?()
        return windows
    }
    public func accountTokens() async -> [AccountTokenTotal]? { lock.withLock { _tokens } }
    public func availableModels() async throws -> [ModelDescriptor] { try await runtime.availableModels() }
    public func startTurn(_ request: AgentTurnRequest) -> AsyncThrowingStream<AgentEvent, Error> { runtime.startTurn(request) }
    public func sessionSignals() -> AsyncStream<AgentSessionSignal> { runtime.sessionSignals() }
    public func cancelTurn(runID: RunID) async { await runtime.cancelTurn(runID: runID) }
    public func respond(to approval: ApprovalRequest, decision: ApprovalDecision) async { await runtime.respond(to: approval, decision: decision) }
    public func respond(to question: QuestionRequest, response: QuestionResponse) async { await runtime.respond(to: question, response: response) }
    public func steer(runID: RunID, request: AgentTurnRequest) async throws { try await runtime.steer(runID: runID, request: request) }
    public func generateText(_ request: TextGenerationRequest) async throws -> String { try await runtime.generateText(request) }
    public func restartSession(sessionID: SessionID, providerSessionRef: String?) async {
        await runtime.restartSession(sessionID: sessionID, providerSessionRef: providerSessionRef)
    }
    public func closeSession(sessionID: SessionID) async { await runtime.closeSession(sessionID: sessionID) }
    public func stopBackgroundTasks(sessionID: SessionID) async { await runtime.stopBackgroundTasks(sessionID: sessionID) }
}
