import Foundation
import Domain
import Application

/// Conector do Codex (OpenAI) via CLI oficial `codex app-server` (JSON-RPC sobre stdio).
/// Usa somente a conta ChatGPT gerenciada pelo próprio Codex: modos com chave e
/// importação de tokens não são oferecidos.
public final class CodexConnector: WorkstationConnector, AgentRuntimePort, AgentAccountsPort, ConnectorConfigurable, @unchecked Sendable {
    public typealias TransportFactory = @Sendable (_ executable: String, _ arguments: [String]) throws -> any LineTransport

    public let descriptor = ConnectorDescriptors.codex
    public var providerID: ConnectorID { descriptor.id }
    public var supportsResume: Bool { true }
    public static let minimumVersion = SemanticVersion("0.150.0")!
    public var runtimeCapabilities: AgentRuntimeCapabilities {
        AgentRuntimeCapabilities(activity: true, tokenUsage: true, plan: true, steer: true, queue: true, rewind: true, compact: true,
                                 goal: true, imageAttachments: true, usageLimits: true, accountTokens: true, permissionModes: [.auto, .fullAccess], fork: true,
                                 goalPause: true, skillMention: .dollar, turnIsCheckpoint: true, textGeneration: true, planMode: true, multipleAccounts: true)
    }

    private let locator: ExecutableLocator
    private let runner: any CommandRunning
    /// Abre o `app-server` com as variáveis da conta, vazias no perfil padrão.
    typealias Launch = @Sendable (_ executable: String, _ arguments: [String], _ profile: [String: String]) throws -> any LineTransport
    private let launch: Launch
    private let profile: [String: String]
    private let baseRunner: any CommandRunning
    private let openURL: @Sendable (URL) -> Void
    private let server: CodexServer
    private let lock = NSLock()
    private var manualPath: String?
    private var resolved: (path: String, version: SemanticVersion)?

    public convenience init(locator: ExecutableLocator = ExecutableLocator(),
                runner: any CommandRunning = ProcessRunner(),
                transportFactory: TransportFactory? = nil,
                openURL: @escaping @Sendable (URL) -> Void) {
        self.init(locator: locator, runner: runner, folder: nil, launch: { executable, arguments, profile in
            if let transportFactory { return try transportFactory(executable, arguments) }
            guard !profile.isEmpty else { return try ProcessLineTransport(executable: executable, arguments: arguments) }
            return try ProcessLineTransport(executable: executable, arguments: arguments,
                                            environment: AgentProfile.apply(profile, to: EnvironmentSanitizer.sanitize(ProcessInfo.processInfo.environment)))
        }, openURL: openURL)
    }

    init(locator: ExecutableLocator, runner: any CommandRunning, folder: String? = nil, launch: @escaping Launch,
         openURL: @escaping @Sendable (URL) -> Void) {
        profile = AgentProfile.environment(ConnectorDescriptors.codex.id, folder: folder)
        self.locator = locator
        baseRunner = runner
        self.runner = folder == nil ? runner : ProfileRunner(base: runner, profile: profile)
        self.launch = launch
        self.openURL = openURL
        self.server = CodexServer()
    }

    // MARK: Contas

    public func makeAccount(folder: String) -> any AgentAccountConnector {
        CodexConnector(locator: locator, runner: baseRunner, folder: folder, launch: launch, openURL: openURL)
    }

    public var defaultAccountFolder: String? { AgentProfile.defaultFolder("CODEX_HOME", ".codex") }

    /// O Codex guarda o login no Keychain, numa entrada por pasta. Sem isso, ele usaria um arquivo.
    public func prepareAccountFolder(_ folder: String) throws {
        let file = URL(fileURLWithPath: folder).appendingPathComponent("config.toml")
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        try "cli_auth_credentials_store = \"keyring\"\n".write(to: file, atomically: true, encoding: .utf8)
    }

    // MARK: Configuração

    public var configurationFields: [ConnectorConfigurationField] {
        [ConnectorConfigurationField(key: "executablePath", label: AppText("adapters.pathToTheCodexExecutable", "Caminho do executável codex"),
                                     help: AppText("adapters.optionalUseItWhenCodexIsnt", "Opcional. Use quando o Codex não for encontrado automaticamente (o app aberto pelo Finder não herda o PATH do terminal)."),
                                     placeholder: .verbatim("/opt/homebrew/bin/codex"), kind: .executablePath)]
    }

    public func apply(configuration: [String: String]) async {
        let path = configuration["executablePath"]
        let changed = lock.withLock { () -> Bool in
            defer { manualPath = path; resolved = nil }
            return manualPath != path
        }
        if changed { await server.stop() }
    }

    // MARK: Ciclo de vida

    public func checkPrerequisites() async -> ConnectionState {
        let manual = lock.withLock { manualPath }
        guard let found = await locator.locate("codex", manualPath: manual) else { return .toolMissing(tool: "codex") }
        guard let result = try? await runner.run(found.path, ["--version"], workingDirectory: nil, timeout: 10),
              result.exitCode == 0, let version = SemanticVersion(result.stdout) else {
            return .error(NormalizedError(code: "version-unreadable", message: AppText("adapters.couldntReadTheCodexVersionAt", "Não foi possível ler a versão do Codex em \(found.path).", found.path),
                                          recovery: AppText("adapters.checkTheInstallationOrEnterAnother", "Confira a instalação ou indique outro caminho.")))
        }
        guard version >= Self.minimumVersion else {
            return .incompatibleVersion(found: version.description, required: AppText("adapters.minimumVersionOrLater", "\(Self.minimumVersion) ou mais recente", "\(Self.minimumVersion)"))
        }
        lock.withLock { resolved = (found.path, version) }
        return .checking
    }

    public func currentState() async -> ConnectionState {
        do {
            let client = try await ensureServer()
            return try await readAccount(client)
        } catch let state as StateError {
            return state.state
        } catch {
            return .error(normalize(error))
        }
    }

    public func testConnection() async -> ConnectionState {
        await server.stop()
        let pre = await checkPrerequisites()
        if pre != .checking { return pre }
        return await currentState()
    }

    public func connect() async -> ConnectionState {
        do {
            let client = try await ensureServer()
            let state = try await readAccount(client)
            if state != .loginRequired && state != .sessionExpired { return state }
            let messages = await client.messages()
            // Somente o login ChatGPT gerenciado pelo Codex. Nunca chave de API ou tokens externos.
            let response = try await client.request("account/login/start", ["type": "chatgpt"])
            guard let urlString = response["authUrl"]?.string, let url = URL(string: urlString),
                  url.scheme == "https" else {
                return .error(NormalizedError(code: "login-unavailable", message: AppText("adapters.codexDidntOfferTheChatGptSign", "O Codex não ofereceu o login ChatGPT."),
                                              recovery: AppText("adapters.runCodexLoginInTerminalAnd", "Execute `codex login` no Terminal e teste a conexão.")))
            }
            let loginID = response["loginId"]?.string
            openURL(url)
            let outcome = await waitForLogin(messages, loginID: loginID, timeout: 600)
            switch outcome {
            case .success: return try await readAccount(client)
            case .failure(let message):
                return .error(NormalizedError(code: "login-failed", message: AppText("adapters.theCodexSignInWasntCompleted", "O login no Codex não foi concluído."),
                                              recovery: message.map { AppText("error.detail", "Detalhe: \($0)", $0) }))
            case .timeout:
                return .error(NormalizedError(code: "login-timeout", message: AppText("adapters.theCodexSignInTimedOut", "O login no Codex expirou."), recovery: AppText("adapters.useConnectToTryAgain", "Use Conectar para tentar novamente.")))
            }
        } catch let state as StateError {
            return state.state
        } catch {
            return .error(normalize(error))
        }
    }

    public func reconnect() async -> ConnectionState {
        await server.stop()
        return await connect()
    }

    /// Encerra o app-server local e as execuções pendentes. Não faz logout no Codex.
    public func disconnect() async -> ConnectionState {
        await server.stop()
        return .disconnected
    }

    public func capabilities() async -> [Capability: CapabilityStatus] { [.agentRuntime: .available] }

    // MARK: Runtime

    public func availableModels() async throws -> [ModelDescriptor] {
        let client = try await ensureServer()
        var models: [ModelDescriptor] = []
        var cursor: String?
        repeat {
            var params: [String: JSONValue] = ["limit": 100]
            if let cursor { params["cursor"] = .string(cursor) }
            let page = try await client.request("model/list", .object(params))
            for m in page["data"]?.array ?? [] where m["hidden"]?.bool != true {
                guard let id = m["id"]?.string ?? m["model"]?.string else { continue }
                let efforts = (m["supportedReasoningEfforts"]?.array ?? []).compactMap { $0["reasoningEffort"]?.string }
                let speeds = (m["serviceTiers"]?.array ?? []).compactMap { $0["id"]?.string }
                models.append(ModelDescriptor(
                    id: id, providerID: providerID, displayName: m["displayName"]?.string ?? id, vendor: "OpenAI",
                    detail: m["description"]?.string.flatMap { $0.isEmpty ? nil : $0 },
                    efforts: efforts, defaultEffort: efforts.isEmpty ? nil : m["defaultReasoningEffort"]?.string,
                    speeds: speeds, isAvailable: true, isDefault: m["isDefault"]?.bool ?? false))
            }
            cursor = page["nextCursor"]?.string
        } while cursor != nil
        return models
    }

    public func startTurn(_ request: AgentTurnRequest) -> AsyncThrowingStream<AgentEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream<AgentEvent, Error>.makeStream()
        let execution = UUID()
        let task = Task {
            await server.begin(execution, sessionID: request.sessionID)
            do {
                try await self.start(request, execution: execution, continuation: continuation)
            } catch {
                if await !server.isClosed(execution) { continuation.yield(.failed(normalize(error))) }
                continuation.finish()
                await server.abandon(execution)
            }
            await server.endStart(execution)
        }
        continuation.onTermination = { reason in
            if case .cancelled = reason { task.cancel() }
        }
        return stream
    }

    /// Abre o turno. Os pedidos ao servidor não reagem ao cancelamento, então cada etapa confere se a sessão foi encerrada.
    private func start(_ request: AgentTurnRequest, execution: UUID,
                       continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation) async throws {
        guard await !stopped(execution) else { return continuation.finish() }
        let client = try await ensureServer()
        guard await !stopped(execution) else { return continuation.finish() }
        let version = lock.withLock { resolved?.version.description }
        let threadID: String
        do {
            threadID = try await server.prepareThread(client, request: request, cliVersion: version)
        } catch {
            if request.reportsDelivery, request.providerSessionRef ?? request.forkFromRef != nil, (error as? JSONRPCError)?.deniesSession == true {
                continuation.yield(.delivery(.resumeRefused))
            }
            throw error
        }
        guard await server.waitOwnTurn(threadID: threadID, continuation: continuation, execution: execution) else { return }
        guard await server.route(threadID: threadID, to: continuation, execution: execution) else { return continuation.finish() }
        await server.setRefusesEdits(request.refusesEdits, threadID: threadID)
        guard await !stopped(execution) else { return }
        switch request.command {
        case .compact?:
            // A compactação roda como um turno do servidor: `turn/started` e `turn/completed` chegam como notificações.
            _ = try await client.request("thread/compact/start", ["threadId": .string(threadID)])
            _ = await stopped(execution)
            return
        case .goal(let goal)?:
            try await runGoal(goal, client: client, threadID: threadID, execution: execution, continuation: continuation)
            return
        case nil:
            break
        }
        var request = request
        if request.reportsDelivery {
            continuation.yield(.delivery(.sending))
            if let history = request.history, try await server.inject(history, threadID: threadID) {
                continuation.yield(.delivery(.historyInjected))
                request.text = history.message
            }
            guard await !stopped(execution) else { return }
        }
        var params: [String: JSONValue] = [
            "threadId": .string(threadID),
            "input": .array(Self.input(for: request)),
            "model": .string(request.selection.modelID),
        ]
        if let effort = request.selection.effort { params["effort"] = .string(effort) }
        if let speed = request.selection.speed { params["serviceTier"] = .string(speed) }
        if let cwd = request.workingDirectory { params["cwd"] = .string(cwd) }
        // O modo vale para este turno e os seguintes da thread.
        let permission = CodexMapping.permission(request.permissionMode, planning: request.isPlanning)
        params["approvalPolicy"] = .string(permission.approval)
        params["approvalsReviewer"] = .string(permission.reviewer)
        params["sandboxPolicy"] = permission.sandboxPolicy
        if let mode = await server.collaborationMode(threadID: threadID, planning: request.isPlanning) {
            params["collaborationMode"] = CodexMapping.collaborationMode(mode, selection: request.selection)
        }
        guard await !stopped(execution) else { return }
        if request.reportsDelivery { await server.expectReceipt(threadID: threadID) }
        let response: JSONValue
        do {
            response = try await client.request("turn/start", .object(params))
        } catch {
            if let rpc = error as? JSONRPCError, rpc.isAnswer {
                // A thread saiu da memória do servidor: o próximo turno a retoma do disco.
                if rpc.deniesSession { await server.unload(threadID: threadID) }
                if await server.stopExpectingReceipt(threadID: threadID) { continuation.yield(.delivery(.rejected)) }
            }
            throw error
        }
        await server.noteMode(threadID: threadID, planning: request.isPlanning)
        await server.setPlanning(request.isPlanning, threadID: threadID)
        let turnID = response["turn"]?["id"]?.string
        if await stopped(execution) {
            if let turnID { await server.interruptLate(threadID: threadID, turnID: turnID) }
        } else if let turnID {
            await server.accept(threadID: threadID, turnID: turnID)
        }
    }

    /// A sessão foi encerrada, ou ninguém mais lê o fluxo: apagar a sessão também cancela a leitura,
    /// e `closeSession` pode ter chegado antes de a execução ser registrada.
    private func stopped(_ execution: UUID) async -> Bool {
        if Task.isCancelled { await server.close(execution: execution) }
        return await server.isClosed(execution)
    }

    /// Texto auxiliar numa thread efêmera (não aparece no histórico do Codex), só leitura e sem aprovações.
    public func generateText(_ request: TextGenerationRequest) async throws -> String {
        let client = try await ensureServer()
        var params: [String: JSONValue] = [
            "model": .string(request.selection.modelID), "approvalPolicy": "never", "sandbox": "read-only",
            "ephemeral": true, "serviceName": "my_workstation",
        ]
        if let cwd = request.workingDirectory { params["cwd"] = .string(cwd) }
        let response = try await client.request("thread/start", .object(params))
        guard let threadID = response["thread"]?["id"]?.string else { throw JSONRPCError(code: -1, message: "Resposta sem thread.") }
        let (events, continuation) = AsyncThrowingStream<AgentEvent, Error>.makeStream()
        await server.route(threadID: threadID, to: continuation)
        var turn: [String: JSONValue] = [
            "threadId": .string(threadID), "model": .string(request.selection.modelID),
            "input": [["type": "text", "text": .string(request.prompt), "text_elements": []]],
        ]
        if let effort = request.selection.effort { turn["effort"] = .string(effort) }
        _ = try await client.request("turn/start", .object(turn))
        var text = "", streamed = ""
        for try await event in events {
            switch event {
            case .textDelta(let delta): streamed += delta
            case .messageCompleted(let message): text = message
            case .approvalRequested(let approval): await server.answer(approvalID: approval.id, decision: .decline)
            case .failed(let error): throw error
            case .completed, .cancelled:
                let result = text.isEmpty ? streamed : text
                guard !result.isEmpty else { throw NormalizedError(code: "codex-empty", message: AppText("adapters.codexReturnedNoText", "O Codex não devolveu texto.")) }
                return result
            default: break
            }
        }
        throw NormalizedError(code: "codex-closed", message: AppText("adapters.codexQuitBeforeResponding", "O Codex encerrou antes de responder."))
    }

    public func cancelTurn(runID: RunID) async {
        // O turno pode estar sendo registrado (resposta de `turn/start` em trânsito): espera até 2 s.
        var thread = await server.thread(forTurn: runID.rawValue)
        for _ in 0..<200 where thread == nil {
            try? await Task.sleep(for: .milliseconds(10))
            thread = await server.thread(forTurn: runID.rawValue)
        }
        guard let threadID = thread, let client = await server.client else { return }
        await server.pauseActiveGoal(threadID: threadID)
        _ = try? await client.request("turn/interrupt", ["threadId": .string(threadID), "turnId": .string(runID.rawValue)])
    }

    public func respond(to approval: ApprovalRequest, decision: ApprovalDecision) async {
        await server.answer(approvalID: approval.id, decision: decision)
    }

    public func respond(to question: QuestionRequest, response: QuestionResponse) async {
        await server.answer(question, response: response)
    }

    /// Injeta a mensagem no turno em andamento com `turn/steer`.
    public func steer(runID: RunID, request: AgentTurnRequest) async throws {
        guard let threadID = await server.thread(forTurn: runID.rawValue), let client = await server.client else {
            throw NormalizedError(code: "codex-steer", message: AppText("adapters.theCodexTurnHasAlreadyFinished", "O turno do Codex já terminou."))
        }
        do {
            _ = try await client.request("turn/steer", ["threadId": .string(threadID), "expectedTurnId": .string(runID.rawValue),
                                                       "input": .array(Self.input(for: request))])
        } catch {
            throw normalize(error)
        }
    }

    /// Na próxima mensagem a thread é retomada de novo (`thread/resume`), com skills e MCP atualizados.
    public func restartSession(sessionID: SessionID, providerSessionRef: String?) async {
        guard let ref = providerSessionRef else { return }
        await server.unload(threadID: ref)
    }

    public func sessionSignals() -> AsyncStream<AgentSessionSignal> { server.signals.stream }

    /// O que o Codex deixa em segundo plano é o objetivo ativo: pausar o impede de abrir outros turnos.
    public func stopBackgroundTasks(sessionID: SessionID) async {
        await server.pauseGoals(sessionID: sessionID)
    }

    /// Interrompe o turno da sessão e recusa o que ele esperava. As outras sessões e o `app-server` continuam.
    public func closeSession(sessionID: SessionID) async {
        await server.close(sessionID: sessionID)
    }

    /// Tempo que o app espera pelo turno que o Codex inicia sozinho depois de ativar um objetivo.
    static let goalTurnWait: Duration = .seconds(5)

    /// `/goal` com `thread/goal/set|clear`. Ativar o objetivo faz o Codex iniciar um turno sozinho;
    /// o app acompanha esse turno. Pausar ou remover termina sem turno.
    private func runGoal(_ goal: GoalCommand, client: JSONRPCClient, threadID: String, execution: UUID,
                         continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation) async throws {
        var params: [String: JSONValue] = ["threadId": .string(threadID), "origin": "user"]
        let waitsForTurn: Bool
        switch goal {
        case .set(let objective):
            params["objective"] = .string(objective)
            params["status"] = "active"
            waitsForTurn = true
        case .resume:
            params["status"] = "active"
            waitsForTurn = true
        case .pause:
            params["status"] = "paused"
            waitsForTurn = false
        case .clear, .show:
            _ = try await client.request("thread/goal/clear", .object(params))
            continuation.yield(.goalUpdated(nil))
            await server.finishWithoutTurn(threadID: threadID)
            return
        }
        let response = try await client.request("thread/goal/set", .object(params))
        if await stopped(execution) {
            if waitsForTurn { await server.pauseGoal(threadID: threadID) }
            return
        }
        continuation.yield(.goalUpdated(CodexMapping.goal(response["goal"] ?? .null)))
        if waitsForTurn {
            let deadline = ContinuousClock.now + Self.goalTurnWait
            while ContinuousClock.now < deadline, await server.hasRoute(threadID: threadID),
                  !(await server.isAccepted(threadID: threadID)) {
                try? await Task.sleep(for: .milliseconds(20))
            }
            if await server.isAccepted(threadID: threadID) { return }
        }
        await server.finishWithoutTurn(threadID: threadID)
    }

    /// Limites da assinatura ChatGPT pelo `account/rateLimits/read` (não chama o modelo).
    public func usageLimits() async -> [UsageLimitWindow]? {
        guard let client = try? await ensureServer(),
              let response = try? await client.request("account/rateLimits/read", [:]) else { return nil }
        return CodexMapping.limits(response["rateLimits"] ?? .null)
    }

    /// Tokens da conta ChatGPT pelo `account/usage/read` (não chama o modelo).
    public func accountTokens() async -> [AccountTokenTotal]? {
        guard let client = try? await ensureServer(),
              let response = try? await client.request("account/usage/read", [:]) else { return nil }
        return CodexMapping.accountTokens(response, now: Date())
    }

    // MARK: Internos

    static func input(for request: AgentTurnRequest) -> [JSONValue] {
        let text = AttachmentPolicy.render(request.attachments, into: ContextRendering.append(request.context, to: request.text))
        var input: [JSONValue] = [["type": "text", "text": .string(text), "text_elements": []]]
        for image in request.attachments where image.kind == .image {
            guard let path = image.path else { continue }
            input.append(["type": "localImage", "path": .string(path)])
        }
        for file in request.context where file.kind == .file {
            guard let path = file.externalID else { continue }
            input.append(["type": "mention", "name": .string(file.title), "path": .string(path)])
        }
        return input
    }

    struct StateError: Error { let state: ConnectionState }

    private func ensureServer() async throws -> JSONRPCClient {
        if let client = await server.client, !(await client.isClosed) { return client }
        var info = lock.withLock { resolved }
        if info == nil {
            let pre = await checkPrerequisites()
            guard pre == .checking else { throw StateError(state: pre) }
            info = lock.withLock { resolved }
        }
        guard let info else { throw StateError(state: .toolMissing(tool: "codex")) }
        let transport = try launch(info.path, ["app-server"], profile)
        return try await server.start(transport: transport)
    }

    private func readAccount(_ client: JSONRPCClient) async throws -> ConnectionState {
        let response = try await client.request("account/read", [:])
        let version = lock.withLock { resolved?.version.description }
        let path = lock.withLock { resolved?.path }
        guard let account = response["account"], !account.isNull else {
            return response["requiresOpenaiAuth"]?.bool == false
                ? .unavailable(reason: AppText("adapters.codexIsConfiguredWithAProvider", "O Codex está configurado com um provedor que não usa conta OpenAI. O My Workstation aceita somente o login ChatGPT."))
                : .loginRequired
        }
        switch account["type"]?.string {
        case "chatgpt":
            let email = account["email"]?.string ?? "Conta ChatGPT"
            let plan = account["planType"]?.string.map { " (ChatGPT \($0))" } ?? " (ChatGPT)"
            return .ready(ConnectionDetails(account: email + plan, identity: account["email"]?.string, host: account["workspaceName"]?.string,
                                            toolPath: path, toolVersion: version))
        case "apiKey":
            return .unavailable(reason: AppText("adapters.codexIsAuthenticatedWithAnApi", "O Codex está autenticado com chave de API. O My Workstation não usa chaves: faça login com ChatGPT (`codex logout` e depois Conectar)."))
        default:
            return .unavailable(reason: AppText("adapters.theCurrentCodexSignInMethod", "O método de login atual do Codex não é compatível. Use o login com ChatGPT."))
        }
    }

    private enum LoginOutcome { case success, failure(AppText?), timeout }

    private func waitForLogin(_ messages: AsyncStream<ServerMessage>, loginID: String?, timeout: Double) async -> LoginOutcome {
        await withTaskGroup(of: LoginOutcome.self) { group in
            group.addTask {
                for await message in messages {
                    guard case .notification("account/login/completed", let params) = message else { continue }
                    if let loginID, let got = params["loginId"]?.string, got != loginID { continue }
                    return params["success"]?.bool == true ? .success : .failure(params["error"]?.string.map { .verbatim(DiagnosticRedactor.redact($0)) })
                }
                return .failure(AppText("adapters.theCodexProcessQuitDuringSign", "O processo do Codex encerrou durante o login."))
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(timeout))
                return .timeout
            }
            let first = await group.next() ?? .timeout
            group.cancelAll()
            return first
        }
    }

    private func normalize(_ error: Error) -> NormalizedError {
        if let state = error as? StateError, let guidance = state.state.guidanceText {
            return NormalizedError(code: "codex-unavailable", message: guidance)
        }
        if let rpc = error as? JSONRPCError {
            if rpc == .closed { return NormalizedError(code: "codex-closed", message: AppText("adapters.theCodexProcessQuit", "O processo do Codex foi encerrado."), recovery: AppText("adapters.testTheConnectionInSettings", "Teste a conexão em Configurações.")) }
            if rpc == .timeout { return NormalizedError(code: "codex-timeout", message: AppText("adapters.codexDidntRespondInTime", "O Codex não respondeu a tempo."), recovery: AppText("adapters.tryAgain", "Tente novamente.")) }
            return NormalizedError(code: "codex-\(rpc.code)", message: rpc.text)
        }
        return NormalizedError(code: "codex-error", message: .verbatim(DiagnosticRedactor.redact(String(describing: error))))
    }
}

extension ConnectionState {
    var guidanceText: AppText? {
        switch self {
        case .toolMissing(let tool): AppText("adapters.toolNotFound", "\(tool) não encontrado.", tool)
        case .incompatibleVersion(let found, let required): AppText("adapters.versionFoundIsIncompatibleRequiredIs", "Versão \(found) incompatível; requer \(required).", found, required)
        case .loginRequired: AppText("adapters.signInRequired", "Login necessário.")
        case .unavailable(let reason): reason
        case .error(let e): e.shownMessage
        default: nil
        }
    }
}

/// Estado mutável do processo `codex app-server`: cliente, threads carregadas, roteamento
/// de eventos por thread e aprovações pendentes. Isolado em um ator.
actor CodexServer {
    private(set) var client: JSONRPCClient?
    private var listener: Task<Void, Never>?
    private var loadedThreads: Set<String> = []
    /// Threads que com certeza estão fora do planejamento; o modo persiste entre turnos e processos.
    private var normalThreads: Set<String> = []
    /// Threads cujo turno atual recusa pedidos de edição (refinamento de requisitos).
    private var editRefusingThreads: Set<String> = []
    private var routes: [String: AsyncThrowingStream<AgentEvent, Error>.Continuation] = [:]
    private var turnThreads: [String: String] = [:]
    private var acceptedThreads: Set<String> = []
    private var approvals: [String: (id: JSONValue, threadID: String)] = [:]
    /// Pedido do servidor à espera de cada pergunta.
    private var questions: [String: (id: JSONValue, threadID: String)] = [:]
    /// Uma chamada de `startTurn`. O encerramento vale para ela, não para a sessão, que pode iniciar outro turno.
    private struct Execution {
        let id: UUID
        var threadID: String?
        var turnID: String?
        /// O pedido que abre o turno ainda não terminou.
        var isStarting = true
    }
    private var executions: [SessionID: Execution] = [:]
    /// Execuções encerradas enquanto abriam o turno.
    private var closedExecutions: Set<UUID> = []
    /// Threads de sessões encerradas: um turno que ainda comece nelas é interrompido.
    private var closedThreads: Set<String> = []
    /// Turnos já interrompidos por encerramento, até o servidor informar o fim.
    private var closedTurns: Set<String> = []
    /// Threads com objetivo ativo, em que o Codex inicia turnos sozinho.
    private var activeGoals: Set<String> = []
    nonisolated let signals = AsyncStream<AgentSessionSignal>.makeStream()
    /// Sessão que usa cada thread, também entre os turnos. Threads auxiliares e de subagentes não têm dona.
    private var owners: [String: SessionID] = [:]
    /// Objetivo ativo informado à sessão como tarefa em segundo plano, por thread.
    private var goalTasks: [String: BackgroundTask] = [:]
    /// Turnos abertos pelo Codex em andamento, por thread.
    private var ownTurns: [String: String] = [:]
    /// Mensagens do usuário que esperam o fim de um turno do Codex, por thread.
    private var waiters: [String: CheckedContinuation<Bool, Never>] = [:]
    /// Threads em planejamento, em que o objetivo não avança.
    private var planningThreads: Set<String> = []
    /// Uso acumulado por thread, para calcular o uso de cada turno.
    private var threadTotals: [String: TokenUsage] = [:]
    private var turnBaselines: [String: TokenUsage] = [:]
    /// Informações do runtime a enviar quando o turno da thread começar.
    private var pendingInfo: [String: RuntimeSessionInfo] = [:]
    /// Threads com uma mensagem a caminho, que o servidor ainda não confirmou.
    private var awaitingReceipt: Set<String> = []
    /// Este processo não tem `thread/inject_items`.
    private var lacksInjection = false

    func start(transport: any LineTransport) async throws -> JSONRPCClient {
        if let client, !(await client.isClosed) { return client }
        let client = JSONRPCClient(transport: transport)
        await client.start()
        let messages = await client.messages()
        self.client = client
        loadedThreads = []
        normalThreads = []
        awaitingReceipt = []
        lacksInjection = false
        listener = Task { [weak self] in
            for await message in messages { await self?.handle(message) }
            await self?.failAll(NormalizedError(code: "codex-closed", message: AppText("adapters.theCodexProcessQuit", "O processo do Codex foi encerrado."),
                                                recovery: AppText("adapters.testTheConnectionInSettings", "Teste a conexão em Configurações.")))
        }
        // `collaborationMode` (planejamento) só existe na API experimental.
        let info = Bundle.main.infoDictionary
        _ = try await client.request("initialize", [
            "clientInfo": ["name": "my_workstation", "title": "My Workstation",
                           "version": .string(info?["CFBundleShortVersionString"] as? String ?? "0.1.0")],
            "capabilities": ["experimentalApi": true, "requestAttestation": false],
        ])
        try await client.notify("initialized")
        return client
    }

    func stop() async {
        listener?.cancel()
        listener = nil
        await client?.close()
        client = nil
        failAll(NormalizedError(code: "codex-stopped", message: AppText("adapters.theConnectionToCodexWasClosed", "A conexão com o Codex foi encerrada.")))
    }

    func prepareThread(_ client: JSONRPCClient, request: AgentTurnRequest, cliVersion: String? = nil) async throws -> String {
        // Com o histórico calculado para uma thread, começar outra em silêncio perderia o que ela já sabia.
        if request.reportsDelivery, let ref = request.providerSessionRef ?? request.forkFromRef, UUID(uuidString: ref) == nil {
            throw JSONRPCError(code: -32600, message: "invalid session id")
        }
        // Só retoma threads com identificador UUID válido; referências de outro runtime (ex.: "sim-…") iniciam uma thread nova.
        if let ref = request.providerSessionRef, UUID(uuidString: ref) != nil {
            if !loadedThreads.contains(ref) {
                var params: [String: JSONValue] = ["threadId": .string(ref)]
                if let cwd = request.workingDirectory { params["cwd"] = .string(cwd) }
                let response = try await client.request("thread/resume", .object(params))
                loadedThreads.insert(ref)
                noteMode(threadID: ref, planning: response["collaborationMode"]?["mode"]?.string != "default")
                if let info = CodexMapping.sessionInfo(response, cliVersion: cliVersion) { pendingInfo[ref] = info }
            }
            return ref
        }
        let permission = CodexMapping.permission(request.permissionMode, planning: request.isPlanning)
        if let source = request.forkFromRef, UUID(uuidString: source) != nil {
            // `/fork`: thread nova com o histórico da origem até o último turno concluído.
            var params: [String: JSONValue] = [
                "threadId": .string(source),
                "model": .string(request.selection.modelID),
                "approvalPolicy": .string(permission.approval),
                "approvalsReviewer": .string(permission.reviewer),
                "sandbox": .string(permission.sandbox),
            ]
            if let through = request.forkThroughRunID { params["lastTurnId"] = .string(through.rawValue) }
            if let cwd = request.workingDirectory { params["cwd"] = .string(cwd) }
            let response = try await client.request("thread/fork", .object(params))
            guard let id = response["thread"]?["id"]?.string else { throw JSONRPCError(code: -1, message: "Resposta sem thread.") }
            loadedThreads.insert(id)
            if let info = CodexMapping.sessionInfo(response, cliVersion: cliVersion) { pendingInfo[id] = info }
            return id
        }
        var params: [String: JSONValue] = [
            "model": .string(request.selection.modelID),
            // Aprovações e sandbox do runtime conforme o modo da sessão (Supervisionado pede aprovação ao usuário).
            "approvalPolicy": .string(permission.approval),
            "approvalsReviewer": .string(permission.reviewer),
            "sandbox": .string(permission.sandbox),
            "serviceName": "my_workstation",
        ]
        if let cwd = request.workingDirectory { params["cwd"] = .string(cwd) }
        let response = try await client.request("thread/start", .object(params))
        guard let id = response["thread"]?["id"]?.string else { throw JSONRPCError(code: -1, message: "Resposta sem thread.") }
        loadedThreads.insert(id)
        normalThreads.insert(id)
        if let info = CodexMapping.sessionInfo(response, cliVersion: cliVersion) { pendingInfo[id] = info }
        return id
    }

    // MARK: Entrega

    /// Grava o histórico na thread antes do pedido. Devolve `false` se o servidor recusou, e então ele segue no texto.
    /// Sem resposta, não se sabe se entrou: o erro encerra o turno, sem repetir.
    func inject(_ history: AgentHistory, threadID: String) async throws -> Bool {
        guard !history.entries.isEmpty, !lacksInjection, let client else { return false }
        do {
            _ = try await client.request("thread/inject_items", ["threadId": .string(threadID), "items": .array(CodexMapping.items(history))])
            return true
        } catch let error as JSONRPCError where error.isAnswer {
            if error.deniesMethod { lacksInjection = true }
            return false
        }
    }

    func expectReceipt(threadID: String) { awaitingReceipt.insert(threadID) }

    /// Devolve `false` se a mensagem já tinha sido confirmada.
    func stopExpectingReceipt(threadID: String) -> Bool { awaitingReceipt.remove(threadID) != nil }

    /// O turno existe no servidor: a mensagem está na thread.
    private func noteReceipt(threadID: String) {
        if awaitingReceipt.remove(threadID) != nil { routes[threadID]?.yield(.delivery(.received)) }
    }

    /// Modo a informar no turno; `nil` quando a thread já está no modo normal pedido.
    func collaborationMode(threadID: String, planning: Bool) -> String? {
        if planning { return "plan" }
        return normalThreads.contains(threadID) ? nil : "default"
    }

    func noteMode(threadID: String, planning: Bool) {
        if planning { normalThreads.remove(threadID) } else { normalThreads.insert(threadID) }
    }

    func setPlanning(_ planning: Bool, threadID: String) {
        if planning { planningThreads.insert(threadID) } else { planningThreads.remove(threadID) }
    }

    func setRefusesEdits(_ refuses: Bool, threadID: String) {
        if refuses { editRefusingThreads.insert(threadID) } else { editRefusingThreads.remove(threadID) }
    }

    /// Devolve `false`, sem abrir a rota, se a execução foi encerrada enquanto a thread era preparada.
    @discardableResult
    func route(threadID: String, to continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation, execution: UUID? = nil) -> Bool {
        if let execution {
            guard !closedExecutions.contains(execution) else {
                forget(threadID: threadID)
                return false
            }
            if let session = session(of: execution) {
                executions[session]?.threadID = threadID
                own(threadID, by: session)
            }
        }
        closedThreads.remove(threadID)
        routes[threadID]?.finish()
        routes[threadID] = continuation
        awaitingReceipt.remove(threadID)
        acceptedThreads.remove(threadID)
        turnBaselines[threadID] = threadTotals[threadID] ?? TokenUsage()
        return true
    }

    // MARK: Turnos do próprio Codex

    private func own(_ threadID: String, by session: SessionID) {
        for (other, owner) in owners where owner == session && other != threadID {
            publishGoal(nil, threadID: other)
            owners[other] = nil
        }
        owners[threadID] = session
    }

    /// O Codex continuou o objetivo sem um pedido do app.
    private func openOwnTurn(threadID: String, turnID: String, session: SessionID) {
        let (events, continuation) = AsyncThrowingStream<AgentEvent, Error>.makeStream()
        route(threadID: threadID, to: continuation)
        ownTurns[threadID] = turnID
        // Uma mensagem do usuário pode estar abrindo o próximo turno: a execução dela fica.
        if executions[session] == nil { executions[session] = Execution(id: UUID(), threadID: threadID, isStarting: false) }
        accept(threadID: threadID, turnID: turnID)
        signals.continuation.yield(.turnStarted(session, events: events))
    }

    /// Com um turno do Codex em andamento, a execução do usuário recebe o restante dele antes de enviar a mensagem.
    /// Devolve `false` se ela terminou durante a espera.
    func waitOwnTurn(threadID: String, continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation, execution id: UUID) async -> Bool {
        guard let turnID = ownTurns[threadID], waiters[threadID] == nil, !closedExecutions.contains(id), let session = session(of: id) else { return true }
        routes[threadID]?.finish()
        routes[threadID] = continuation
        executions[session]?.threadID = threadID
        executions[session]?.turnID = turnID
        continuation.yield(.accepted(runID: RunID(turnID), providerSessionRef: threadID))
        return await withCheckedContinuation { waiters[threadID] = $0 }
    }

    /// Fim de um turno do Codex que a execução do usuário acompanhava. Devolve `false` se ninguém esperava.
    private func finishWait(threadID: String, interrupted: Bool) -> Bool {
        guard let waiter = waiters.removeValue(forKey: threadID) else { return false }
        let route = routes.removeValue(forKey: threadID)
        acceptedThreads.remove(threadID)
        ownTurns[threadID] = nil
        let session = executions.first { $0.value.threadID == threadID }?.key
        if let session { executions[session]?.turnID = nil }
        if interrupted {
            route?.yield(.cancelled)
            route?.finish()
            if let session { executions[session] = nil }
        }
        waiter.resume(returning: !interrupted)
        return true
    }

    /// Entre dois turnos, o objetivo ativo é o que mantém a sessão trabalhando.
    private func publishGoal(_ goal: SessionGoal?, threadID: String) {
        guard let session = owners[threadID] else { return }
        if let goal, goal.status == .active, !planningThreads.contains(threadID) {
            guard goalTasks[threadID]?.title != goal.objective else { return }
            goalTasks[threadID] = BackgroundTask(id: "goal-\(threadID)", title: goal.objective, startedAt: Date())
        } else if goalTasks.removeValue(forKey: threadID) == nil { return }
        signals.continuation.yield(.backgroundTasksChanged(session, goalTasks[threadID].map { [$0] } ?? []))
    }

    func pauseActiveGoal(threadID: String) async {
        if activeGoals.contains(threadID) { await pauseGoal(threadID: threadID) }
    }

    func pauseGoals(sessionID: SessionID) async {
        for (threadID, owner) in owners where owner == sessionID { await pauseActiveGoal(threadID: threadID) }
    }

    // MARK: Encerramento da sessão

    func begin(_ id: UUID, sessionID: SessionID) { executions[sessionID] = Execution(id: id) }

    func isClosed(_ id: UUID) -> Bool { closedExecutions.contains(id) }

    /// O pedido que abre o turno terminou, com ou sem sucesso.
    func endStart(_ id: UUID) {
        closedExecutions.remove(id)
        if let session = session(of: id) { executions[session]?.isStarting = false }
    }

    /// O turno não abriu.
    func abandon(_ id: UUID) {
        guard let session = session(of: id), let execution = executions.removeValue(forKey: session) else { return }
        if let threadID = execution.threadID { routes[threadID] = nil }
    }

    func close(execution id: UUID) async {
        if let session = session(of: id) { await close(sessionID: session) }
    }

    /// Todo o estado muda antes do primeiro envio: repetir a chamada não repete os pedidos.
    func close(sessionID: SessionID) async {
        let owned = owners.filter { $0.value == sessionID }.map(\.key)
        guard let execution = executions.removeValue(forKey: sessionID) else {
            // Entre dois turnos, só o objetivo ativo continuaria trabalhando.
            for threadID in owned {
                closedThreads.insert(threadID)
                forget(threadID: threadID)
                await pauseActiveGoal(threadID: threadID)
            }
            return
        }
        if execution.isStarting { closedExecutions.insert(execution.id) }
        guard let threadID = execution.threadID else { return }
        closedThreads.insert(threadID)
        if let turnID = execution.turnID { closedTurns.insert(turnID) }
        let route = routes.removeValue(forKey: threadID)
        route?.yield(.cancelled)
        route?.finish()
        waiters.removeValue(forKey: threadID)?.resume(returning: false)
        forget(threadID: threadID)
        let declined = approvals.filter { $0.value.threadID == threadID }
        let dismissed = questions.filter { $0.value.threadID == threadID }
        for key in declined.keys { approvals[key] = nil }
        for key in dismissed.keys { questions[key] = nil }

        guard let client else { return }
        for (_, pending) in declined { try? await client.respond(to: pending.id, result: ["decision": "decline"]) }
        for (_, pending) in dismissed { try? await client.respond(to: pending.id, result: ["answers": [:]]) }
        await stop(threadID: threadID, turnID: execution.turnID)
    }

    /// Turno que começou depois do encerramento da sessão.
    func interruptLate(threadID: String, turnID: String) async {
        guard closedTurns.insert(turnID).inserted else { return }
        await stop(threadID: threadID, turnID: turnID)
    }

    /// Pausar, e não remover, deixa a pessoa retomar o objetivo pelo próprio Codex.
    func pauseGoal(threadID: String) async {
        activeGoals.remove(threadID)
        publishGoal(nil, threadID: threadID)
        _ = try? await client?.request("thread/goal/set", ["threadId": .string(threadID), "origin": "user", "status": "paused"], timeout: 5)
    }

    /// Com o objetivo ativo, o Codex abriria outro turno logo depois da interrupção: a pausa vem antes.
    private func stop(threadID: String, turnID: String?) async {
        await pauseActiveGoal(threadID: threadID)
        guard let turnID else { return }
        _ = try? await client?.request("turn/interrupt", ["threadId": .string(threadID), "turnId": .string(turnID)])
    }

    private func session(of id: UUID) -> SessionID? { executions.first { $0.value.id == id }?.key }

    /// A thread será retomada (`thread/resume`) se outro turno a usar.
    private func forget(threadID: String) {
        loadedThreads.remove(threadID)
        acceptedThreads.remove(threadID)
        editRefusingThreads.remove(threadID)
        ownTurns[threadID] = nil
        publishGoal(nil, threadID: threadID)
        owners[threadID] = nil
        pendingInfo[threadID] = nil
        turnThreads = turnThreads.filter { $0.value != threadID }
    }

    /// Fim normal do turno: a rota e a execução deixam de existir.
    private func endTurn(threadID: String) {
        routes.removeValue(forKey: threadID)?.finish()
        acceptedThreads.remove(threadID)
        ownTurns[threadID] = nil
        if let session = executions.first(where: { $0.value.threadID == threadID })?.key { executions[session] = nil }
    }

    func accept(threadID: String, turnID: String) {
        turnThreads[turnID] = threadID
        if let session = executions.first(where: { $0.value.threadID == threadID })?.key { executions[session]?.turnID = turnID }
        defer { noteReceipt(threadID: threadID) }
        guard !acceptedThreads.contains(threadID) else { return }
        acceptedThreads.insert(threadID)
        routes[threadID]?.yield(.accepted(runID: RunID(turnID), providerSessionRef: threadID))
        if let info = pendingInfo.removeValue(forKey: threadID) { routes[threadID]?.yield(.sessionInfo(info)) }
    }

    func thread(forTurn turnID: String) -> String? { turnThreads[turnID] }

    func isAccepted(threadID: String) -> Bool { acceptedThreads.contains(threadID) }

    func hasRoute(threadID: String) -> Bool { routes[threadID] != nil }

    func unload(threadID: String) { loadedThreads.remove(threadID) }

    /// Encerra a rota de um comando que não abriu turno, guardando a thread na sessão.
    func finishWithoutTurn(threadID: String) {
        guard let route = routes[threadID] else { return }
        if !acceptedThreads.contains(threadID) {
            route.yield(.accepted(runID: RunID("cmd-\(UUID().uuidString)"), providerSessionRef: threadID))
            if let info = pendingInfo.removeValue(forKey: threadID) { route.yield(.sessionInfo(info)) }
        }
        route.yield(.completed)
        endTurn(threadID: threadID)
    }

    func answer(approvalID: String, decision: ApprovalDecision) async {
        guard let pending = approvals.removeValue(forKey: approvalID), let client else { return }
        let value: String = switch decision {
        case .approve: "accept"
        case .approveForSession: "acceptForSession"
        case .decline: "decline"
        }
        try? await client.respond(to: pending.id, result: ["decision": .string(value)])
    }

    func answer(_ question: QuestionRequest, response: QuestionResponse) async {
        guard let pending = questions.removeValue(forKey: question.id), let client else { return }
        try? await client.respond(to: pending.id, result: ["answers": CodexMapping.answers(question, response: response)])
    }

    private func failAll(_ error: NormalizedError) {
        for (_, c) in routes { c.yield(.failed(error)); c.finish() }
        routes = [:]
        // Uma execução sem thread ainda pode estar abrindo o próximo processo.
        executions = executions.filter { $0.value.threadID == nil }
        approvals = [:]
        questions = [:]
        closedThreads = []
        closedTurns = []
        activeGoals = []
        for threadID in goalTasks.keys { publishGoal(nil, threadID: threadID) }
        owners = [:]
        ownTurns = [:]
        for waiter in waiters.values { waiter.resume(returning: false) }
        waiters = [:]
    }

    private func handle(_ message: ServerMessage) async {
        switch message {
        case .notification(let method, let params):
            if method == "account/rateLimits/updated" {
                // Notificação da conta, sem thread: vale para todos os turnos em andamento.
                let windows = CodexMapping.limits(params["rateLimits"] ?? .null)
                if !windows.isEmpty { for (_, route) in routes { route.yield(.usageLimitsUpdated(windows)) } }
                return
            }
            guard let threadID = params["threadId"]?.string else { return }
            if method == "thread/goal/updated" || method == "thread/goal/cleared" {
                let goal = method == "thread/goal/updated" ? CodexMapping.goal(params["goal"] ?? .null) : nil
                if goal?.status == .active { activeGoals.insert(threadID) } else { activeGoals.remove(threadID) }
                publishGoal(goal, threadID: threadID)
                if routes[threadID] == nil, let session = owners[threadID] { signals.continuation.yield(.goalChanged(session, goal)) }
            }
            let noticeTurn = params["turnId"]?.string ?? params["turn"]?["id"]?.string
            if let noticeTurn, closedTurns.contains(noticeTurn) {
                if method == "turn/completed" { closedTurns.remove(noticeTurn) }
                return
            }
            if method == "turn/started", closedThreads.contains(threadID), let noticeTurn {
                // O servidor só responde à interrupção no fim do turno: esperar aqui pararia as outras sessões.
                Task { await interruptLate(threadID: threadID, turnID: noticeTurn) }
                return
            }
            if method == "turn/started", routes[threadID] == nil, let session = owners[threadID], let noticeTurn {
                openOwnTurn(threadID: threadID, turnID: noticeTurn, session: session)
                return
            }
            guard let route = routes[threadID] else { return }
            let turnRun = params["turnId"]?.string.map(RunID.init)
            switch method {
            case "turn/started":
                if let turnID = params["turn"]?["id"]?.string { accept(threadID: threadID, turnID: turnID) }
            case "item/agentMessage/delta":
                if let delta = params["delta"]?.string { route.yield(.textDelta(delta)) }
            case "item/started", "item/completed":
                handleItem(params["item"] ?? .null, completed: method == "item/completed", runID: turnRun, route: route)
            case "item/commandExecution/outputDelta":
                if let id = params["itemId"]?.string, let delta = params["delta"]?.string {
                    route.yield(.activityUpdated(ActivityUpdate(id: id, outputDelta: delta)))
                }
            case "turn/plan/updated":
                route.yield(.planUpdated(CodexMapping.plan(params, runID: turnRun)))
            case "thread/tokenUsage/updated":
                let usage = params["tokenUsage"] ?? .null
                let total = CodexMapping.usage(usage["total"] ?? .null)
                threadTotals[threadID] = total
                var turn = total.subtracting(turnBaselines[threadID] ?? TokenUsage())
                turn.contextTokens = (usage["last"]?["totalTokens"]?.number).map { Int($0) }
                turn.contextWindow = (usage["modelContextWindow"]?.number).map { Int($0) }
                route.yield(.usageUpdated(turn))
            case "model/rerouted":
                let from = params["fromModel"]?.string.map { AppText.verbatim($0) } ?? AppText("codex.requestedModel", "modelo pedido")
                let to = params["toModel"]?.string.map { AppText.verbatim($0) } ?? AppText("codex.otherModel", "outro modelo")
                route.yield(.providerNotice(ProviderNotice(level: .warning, text: AppText("codex.rerouted", "O Codex trocou \(from) por \(to) neste turno.", from, to))))
                route.yield(.sessionInfo(RuntimeSessionInfo(model: params["toModel"]?.string)))
            case "thread/compacted":
                route.yield(.providerNotice(ProviderNotice(level: .info, text: AppText("adapters.contextCompacted", "Contexto compactado."))))
            case "thread/goal/updated":
                route.yield(.goalUpdated(CodexMapping.goal(params["goal"] ?? .null)))
            case "thread/goal/cleared":
                route.yield(.goalUpdated(nil))
            case "warning":
                if let message = params["message"]?.string { route.yield(.providerNotice(ProviderNotice(level: .warning, text: .verbatim(message)))) }
            case "turn/completed":
                let turn = params["turn"] ?? .null
                if finishWait(threadID: threadID, interrupted: turn["status"]?.string == "interrupted") { return }
                noteReceipt(threadID: threadID)
                switch turn["status"]?.string {
                case "interrupted": route.yield(.cancelled)
                case "failed":
                    route.yield(.failed(NormalizedError(code: "codex-turn-failed",
                                                        message: turn["error"]?["message"]?.string.map { .verbatim($0) } ?? AppText("adapters.theRunFailed", "A execução falhou."),
                                                        recovery: turn["error"]?["additionalDetails"]?.string.map { .verbatim($0) })))
                default: route.yield(.completed)
                }
                endTurn(threadID: threadID)
            case "error":
                if params["willRetry"]?.bool == false, let message = params["error"]?["message"]?.string {
                    if finishWait(threadID: threadID, interrupted: false) { return }
                    route.yield(.failed(NormalizedError(code: "codex-error", message: .verbatim(message))))
                    endTurn(threadID: threadID)
                }
            default: break
            }
        case .request(let id, let method, let params):
            guard let threadID = params["threadId"]?.string, let route = routes[threadID],
                  !closedTurns.contains(params["turnId"]?.string ?? "") else {
                // Pedido sem sessão conhecida ou de turno encerrado: recusa por segurança.
                try? await client?.respond(to: id, result: method == "item/tool/requestUserInput" ? ["answers": [:]] : ["decision": "decline"])
                return
            }
            switch method {
            case "item/fileChange/requestApproval" where editRefusingThreads.contains(threadID):
                try? await client?.respond(to: id, result: ["decision": "decline"])
            case "item/commandExecution/requestApproval", "item/fileChange/requestApproval":
                let key = UUID().uuidString
                approvals[key] = (id, threadID)
                let summary: AppText
                if method == "item/commandExecution/requestApproval" {
                    let command = params["command"]?.string ?? "comando"
                    summary = params["cwd"]?.string
                        .map { AppText("approval.runCommandIn", "Executar `\(command)` em \($0)", command, $0) } ?? .runCommand(command)
                } else {
                    summary = params["grantRoot"]?.string
                        .map { AppText("approval.applyChangesIn", "Aplicar alterações de arquivos em \($0)", $0) }
                        ?? AppText("approval.applyChanges", "Aplicar alterações de arquivos")
                }
                route.yield(.approvalRequested(ApprovalRequest(id: key, runID: RunID(params["turnId"]?.string ?? ""),
                                                               summary: summary, detail: params["reason"]?.string)))
            case "item/tool/requestUserInput":
                guard let question = CodexMapping.question(params, id: UUID().uuidString) else {
                    // A resposta fica na conversa gravada, então um segredo não pode passar pelo cartão.
                    route.yield(.providerNotice(ProviderNotice(level: .warning, text: AppText("adapters.codexAskedForDataTheApp", "O Codex pediu um dado que o app não pode receber com segurança; a pergunta foi recusada."))))
                    try? await client?.respond(to: id, result: ["answers": [:]])
                    return
                }
                questions[question.id] = (id, threadID)
                route.yield(.questionRequested(question))
            default:
                // Pedidos que este cliente não implementa são recusados de forma explícita.
                try? await client?.respond(to: id, result: ["decision": "decline"])
            }
        }
    }

    private func handleItem(_ item: JSONValue, completed: Bool, runID: RunID?, route: AsyncThrowingStream<AgentEvent, Error>.Continuation) {
        if let activity = CodexMapping.activity(item, runID: runID) {
            if completed {
                // A sessão descarta conclusão sem início; o servidor pode informar a imagem só ao concluir.
                if activity.kind == .imageGeneration { route.yield(.activityStarted(activity)) }
                route.yield(.activityCompleted(CodexMapping.completion(item, activity: activity)))
            } else {
                route.yield(.activityStarted(activity))
            }
            return
        }
        switch item["type"]?.string {
        case "agentMessage":
            guard completed else { return }
            if let question = CodexMapping.asyncQuestion(item, runID: runID) {
                route.yield(.questionRequested(question))
            } else if let text = item["text"]?.string {
                route.yield(.messageCompleted(text))
            }
        case "plan":
            if completed, let text = item["text"]?.string { route.yield(.planProposed(text)) }
        case "collabAgentToolCall":
            guard let id = item["id"]?.string else { return }
            let title = item["prompt"]?.string.map { AppText.verbatim(String($0.prefix(80))) } ?? SubagentInfo.unnamed
            let status: SessionStatus = switch item["status"]?.string {
            case "completed": .completed
            case "failed": .failed
            default: completed ? .completed : .running
            }
            route.yield(.subagent(SubagentInfo(id: id, title: title, status: status)))
        default: break
        }
    }
}

/// Tradução dos tipos do `codex app-server` (conferidos em `generate-ts` 0.179) para o domínio.
enum CodexMapping {
    /// Histórico de outro agente como mensagens da thread. Os registros de ações entram como texto do usuário, nunca
    /// como chamadas de ferramenta: elas não aconteceram nesta thread.
    static func items(_ history: AgentHistory) -> [JSONValue] {
        func item(_ role: JSONValue, _ type: JSONValue, _ text: String) -> JSONValue {
            ["type": "message", "role": role, "content": [["type": type, "text": .string(text)]]]
        }
        return [item("user", "input_text", history.note)] + history.entries.map { entry in
            switch entry.role {
            case .user: item("user", "input_text", entry.text)
            case .agent: item("assistant", "output_text", entry.text)
            case .record: item("user", "input_text", "Registro de ações do outro agente: " + entry.text)
            }
        }
    }

    /// Pergunta de `request_user_input_async`: vem numa mensagem do agente, o turno segue e a resposta é uma
    /// mensagem do usuário. O texto da mensagem só repete as perguntas.
    static func asyncQuestion(_ item: JSONValue, runID: RunID?) -> QuestionRequest? {
        guard item["delivery"]?.string == "async", let id = item["id"]?.string, let list = item["questions"]?.array else { return nil }
        let questions = list.enumerated().compactMap { index, question -> UserQuestion? in
            guard let title = question["title"]?.string else { return nil }
            let options = question["options"]?.array?.compactMap(\.string) ?? []
            return UserQuestion(id: String(index), text: title, options: options.map { .init(id: $0, label: $0) }, textFormat: .text)
        }
        guard !questions.isEmpty else { return nil }
        return QuestionRequest(id: "\(runID?.rawValue ?? "")-\(id)", runID: runID ?? RunID(""), questions: questions,
                               acceptsReply: true, isBlocking: false)
    }

    /// Pergunta de `request_user_input`, que segura o turno; `nil` se vazia ou se pedir um segredo.
    static func question(_ params: JSONValue, id: String) -> QuestionRequest? {
        let list = params["questions"]?.array ?? []
        guard !list.isEmpty, !list.contains(where: { $0["isSecret"]?.bool == true }) else { return nil }
        let questions = list.compactMap { question -> UserQuestion? in
            guard let id = question["id"]?.string, let text = question["question"]?.string else { return nil }
            let options = (question["options"]?.array ?? []).compactMap { option -> UserQuestion.Option? in
                option["label"]?.string.map { .init(id: $0, label: $0, detail: option["description"]?.string) }
            }
            return UserQuestion(id: id, header: question["header"]?.string, text: text, options: options,
                                textFormat: options.isEmpty || question["isOther"]?.bool == true ? .text : nil)
        }
        guard questions.count == list.count else { return nil }
        return QuestionRequest(id: id, runID: RunID(params["turnId"]?.string ?? ""), questions: questions,
                               acceptsReply: questions.count == 1 && questions[0].textFormat != nil)
    }

    static func answers(_ request: QuestionRequest, response: QuestionResponse) -> JSONValue {
        var result: [String: JSONValue] = [:]
        for question in request.questions {
            let values: [String]
            switch response {
            case .answers(let answers):
                guard let answer = answers[question.id] else { continue }
                values = answer.selected + [answer.writtenText].compactMap { $0 }
            case .reply(let text): values = [text]
            case .dismissed: continue
            }
            result[question.id] = ["answers": .array(values.map(JSONValue.string))]
        }
        return .object(result)
    }

    /// Modo de permissão do app para `approvalPolicy`, `approvalsReviewer` e sandbox do Codex.
    /// Planejar é só leitura, qualquer que seja o modo.
    static func permission(_ mode: PermissionMode, planning: Bool = false) -> (approval: String, reviewer: String, sandbox: String, sandboxPolicy: JSONValue) {
        let workspace: JSONValue = ["type": "workspaceWrite", "writableRoots": [], "networkAccess": false,
                                    "excludeTmpdirEnvVar": false, "excludeSlashTmp": false]
        if planning { return ("on-request", "user", "read-only", ["type": "readOnly"]) }
        switch mode {
        case .fullAccess: return ("never", "user", "danger-full-access", ["type": "dangerFullAccess"])
        case .auto: return ("on-request", "auto_review", "workspace-write", workspace)
        case .supervised, .acceptEdits: return ("on-request", "user", "workspace-write", workspace)
        }
    }

    /// Tem precedência sobre o modelo e o esforço do turno, por isso os repete. Sem instruções, vale o texto do Codex para o modo.
    static func collaborationMode(_ mode: String, selection: AgentSelection) -> JSONValue {
        ["mode": .string(mode), "settings": ["model": .string(selection.modelID),
                                              "reasoning_effort": selection.effort.map { .string($0) } ?? .null,
                                              "developer_instructions": .null]]
    }

    static func sessionInfo(_ response: JSONValue, cliVersion: String?) -> RuntimeSessionInfo? {
        // Só respostas completas descrevem o runtime (o servidor sempre informa a pasta).
        guard let cwd = response["cwd"]?.string else { return nil }
        let approval = response["approvalPolicy"]?.string ?? (response["approvalPolicy"]?["granular"] != nil ? "granular" : nil)
        let sandbox: String? = switch response["sandbox"]?["type"]?.string {
        case "workspaceWrite": "workspace-write"
        case "readOnly": "read-only"
        case "dangerFullAccess": "danger-full-access"
        case "externalSandbox": "external-sandbox"
        default: nil
        }
        var permission = [approval, sandbox].compactMap { $0 }.joined(separator: " · ")
        if response["approvalsReviewer"]?.string == "auto_review" { permission += permission.isEmpty ? "revisão automática" : " · revisão automática" }
        return RuntimeSessionInfo(model: response["model"]?.string, effort: response["reasoningEffort"]?.string,
                                  speed: response["serviceTier"]?.string, workingDirectory: cwd,
                                  permissionDescription: permission.isEmpty ? nil : permission, cliVersion: cliVersion)
    }

    static func activity(_ item: JSONValue, runID: RunID?) -> ActivityItem? {
        guard let id = item["id"]?.string else { return nil }
        let started = (item["startedAtMs"]?.number).map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date()
        func make(_ kind: ActivityItem.Kind, _ title: AppText, _ input: String?, _ output: String = "") -> ActivityItem {
            var item = ActivityItem(id: id, runID: runID, kind: kind, title: title, input: input)
            (item.output, item.startedAt) = (output, started)
            return item
        }
        switch item["type"]?.string {
        case "commandExecution":
            return make(.command, item["command"]?.string.map { .verbatim($0) } ?? .command, item["cwd"]?.string)
        case "fileChange":
            let paths = (item["changes"]?.array ?? []).compactMap { $0["path"]?.string }
            return make(.fileChange, fileTitle(paths), paths.joined(separator: "\n"), diff(item))
        case "mcpToolCall":
            return make(.mcpToolCall, .joined([.verbatim(item["server"]?.string ?? "mcp"), item["tool"]?.string.map { .verbatim($0) } ?? .tool], separator: " · "), compact(item["arguments"]))
        case "dynamicToolCall":
            return make(.toolCall, item["tool"]?.string.map { .verbatim($0) } ?? .tool, compact(item["arguments"]))
        case "webSearch":
            return make(.webSearch, (item["query"]?.string ?? item["action"]?["url"]?.string).map { .verbatim($0) } ?? .webSearch, nil)
        case "imageGeneration":
            return make(.imageGeneration, AppText("adapters.imageGenerator", "Gerador de imagens"), item["revisedPrompt"]?.string)
        case "reasoning":
            return make(.reasoning, AppText("adapters.reasoning", "Raciocínio"), nil)
        default:
            return nil
        }
    }

    static func completion(_ item: JSONValue, activity: ActivityItem) -> ActivityUpdate {
        let status = item["status"]?.string
        let state: ActivityItem.State = switch status {
        case "failed": .failed
        case "declined": .declined
        default: item["success"]?.bool == false || !(item["error"]?.isNull ?? true) ? .failed : .completed
        }
        switch activity.kind {
        case .command:
            return ActivityUpdate(id: activity.id, output: item["aggregatedOutput"]?.string,
                                  exitCode: (item["exitCode"]?.number).map { Int($0) }, state: state)
        case .fileChange:
            return ActivityUpdate(id: activity.id, output: diff(item), state: state)
        case .mcpToolCall:
            let content = item["result"]?["content"]
            let text = item["error"]?["message"]?.string ?? textContent(content)
            return toolResult(activity, item: item, content: content, text: text, state: state)
        case .toolCall:
            let content = item["contentItems"]
            return toolResult(activity, item: item, content: content, text: textContent(content), state: state)
        case .imageGeneration:
            return imageResult(activity, item: item, state: state)
        case .reasoning:
            let summary = (item["summary"]?.array ?? []).compactMap(\.string).joined(separator: "\n")
            return ActivityUpdate(id: activity.id, output: summary, state: .completed)
        default:
            return ActivityUpdate(id: activity.id, state: state)
        }
    }

    /// `ThreadGoal` → objetivo da sessão.
    static func goal(_ value: JSONValue) -> SessionGoal? {
        guard let objective = value["objective"]?.string else { return nil }
        let status: SessionGoal.Status
        switch value["status"]?.string {
        case "paused": status = .paused
        case "blocked": status = .blocked
        case "usageLimited", "budgetLimited": status = .limited
        case "complete": status = .complete
        default: status = .active
        }
        return SessionGoal(objective: objective, status: status)
    }

    static func plan(_ params: JSONValue, runID: RunID?) -> AgentPlan {
        let steps = (params["plan"]?.array ?? []).compactMap { step -> AgentPlan.Step? in
            guard let text = step["step"]?.string else { return nil }
            let status: AgentPlan.Step.Status = switch step["status"]?.string {
            case "completed": .completed
            case "inProgress": .inProgress
            default: .pending
            }
            return AgentPlan.Step(text: text, status: status)
        }
        return AgentPlan(explanation: params["explanation"]?.string, steps: steps, runID: runID)
    }

    static func usage(_ breakdown: JSONValue) -> TokenUsage {
        func int(_ key: String) -> Int { Int(breakdown[key]?.number ?? 0) }
        // `inputTokens` do Codex já inclui a parte em cache; o domínio separa as duas.
        let cached = int("cachedInputTokens")
        let write = int("cacheWriteInputTokens")
        return TokenUsage(inputTokens: max(0, int("inputTokens") - cached - write), cachedInputTokens: cached, cacheWriteTokens: write,
                          outputTokens: int("outputTokens"), reasoningTokens: int("reasoningOutputTokens"))
    }

    static func accountTokens(_ response: JSONValue, now: Date) -> [AccountTokenTotal] {
        var totals: [AccountTokenTotal] = []
        if let buckets = response["dailyUsageBuckets"]?.array {
            let format = Date.ISO8601FormatStyle().year().month().day()
            // Hoje e os 29 dias anteriores. A data "AAAA-MM-DD" se compara como texto.
            let first = now.addingTimeInterval(-29 * 86_400).formatted(format)
            let recent = buckets.filter { ($0["startDate"]?.string ?? "") >= first }
            totals.append(AccountTokenTotal(label: AppText("adapters.last30Days", "Últimos 30 dias"), tokens: recent.reduce(0) { $0 + Int($1["tokens"]?.number ?? 0) }))
        }
        if let lifetime = response["summary"]?["lifetimeTokens"]?.number {
            totals.append(AccountTokenTotal(label: AppText("adapters.total", "Total"), tokens: Int(lifetime)))
        }
        return totals
    }

    static func limits(_ snapshot: JSONValue) -> [UsageLimitWindow] {
        let prefix = snapshot["limitId"]?.string ?? "codex"
        return [("primary", snapshot["primary"]), ("secondary", snapshot["secondary"])].compactMap { key, window in
            guard let window, let used = window["usedPercent"]?.number else { return nil }
            let minutes = window["windowDurationMins"]?.number.map { Int($0) }
            return UsageLimitWindow(id: "\(prefix).\(key)", label: minutes.map(windowLabel) ?? (key == "primary" ? AppText("adapters.mainWindow", "Janela principal") : AppText("adapters.secondaryWindow", "Janela secundária")),
                                    usedFraction: used / 100, resetsAt: window["resetsAt"]?.number.map { Date(timeIntervalSince1970: $0) })
        }
    }

    static func windowLabel(_ minutes: Int) -> AppText {
        if minutes % 1440 == 0 { return .days(minutes / 1440) }
        if minutes % 60 == 0 { return .hours(minutes / 60) }
        return .verbatim("\(minutes) min")
    }

    /// A imagem vem embutida em base64 ou, sem ela, no arquivo que a CLI gravou. A sessão guarda só a prévia reduzida.
    private static func imageResult(_ activity: ActivityItem, item: JSONValue, state: ActivityItem.State) -> ActivityUpdate {
        if let failure = item["failure"], !failure.isNull {
            let text = failure["type"]?.string == "usageLimitExceeded"
                ? "Limite de uso da geração de imagens atingido." : "Não foi possível gerar a imagem."
            return ActivityUpdate(id: activity.id, output: text, state: .failed)
        }
        let path = item["savedPath"]?.string
        let inline = item["result"]?.string.flatMap { $0.isEmpty ? nil : Data(base64Encoded: $0) }
        let preview = inline.flatMap { ImagePreview.make(from: $0) }
            ?? path.flatMap { ImagePreview.make(from: URL(fileURLWithPath: $0)) }
        return ActivityUpdate(id: activity.id, output: path, state: state, input: item["revisedPrompt"]?.string, previewImage: preview)
    }

    private static func toolResult(_ activity: ActivityItem, item: JSONValue, content: JSONValue?,
                                   text: String?, state: ActivityItem.State) -> ActivityUpdate {
        let limit = ImagePreview.byteLimit
        var preview: Data?
        for block in content?.array ?? [] {
            let encoded: String?
            if block["type"]?.string == "image",
               let mime = block["mimeType"]?.string, ["image/png", "image/jpeg", "image/webp", "image/gif"].contains(mime) {
                encoded = block["data"]?.string
            } else if block["type"]?.string == "inputImage", let url = block["imageUrl"]?.string,
                      let comma = url.firstIndex(of: ","), url.hasPrefix("data:image/"), url[..<comma].hasSuffix(";base64") {
                encoded = String(url[url.index(after: comma)...])
            } else {
                encoded = nil
            }
            guard let encoded, encoded.utf8.count <= ((limit + 2) / 3) * 4,
                  let image = Data(base64Encoded: encoded), !image.isEmpty, image.count <= limit else { continue }
            preview = image
            break
        }
        let prompt = preview.map { _ in item["arguments"]?["prompt"]?.string ?? "" }
        return ActivityUpdate(id: activity.id, output: text, state: state, input: prompt, previewImage: preview)
    }

    private static func diff(_ item: JSONValue) -> String {
        (item["changes"]?.array ?? []).compactMap { change in
            guard let path = change["path"]?.string, let patch = change["diff"]?.string, !patch.isEmpty else { return nil }
            if patch.hasPrefix("diff --git ") { return patch }
            let header = "diff --git a/\(path) b/\(path)"
            switch change["kind"]?["type"]?.string {
            case "add", "delete":
                let added = change["kind"]?["type"]?.string == "add"
                let lines = patch.split(separator: "\n", omittingEmptySubsequences: false).dropLast(patch.hasSuffix("\n") ? 1 : 0)
                let prefix = added ? "+" : "-"
                let body = lines.map { $0.hasPrefix(prefix) ? String($0) : prefix + $0 }.joined(separator: "\n")
                let hunk = added ? "@@ -0,0 +1,\(lines.count) @@" : "@@ -1,\(lines.count) +0,0 @@"
                return "\(header)\n\(added ? "new file mode" : "deleted file mode") 100644\n\(hunk)\n\(body)"
            default:
                return "\(header)\n\(patch)"
            }
        }.joined(separator: "\n")
    }

    /// Nome do primeiro arquivo e quantos mais mudaram.
    static func fileTitle(_ paths: [String]) -> AppText {
        guard let first = paths.first.map({ URL(fileURLWithPath: $0).lastPathComponent }) else { return AppText("activity.files", "arquivos") }
        let more = paths.count - 1
        return more > 0 ? AppText("activity.fileAndMore", "\(first) e mais \(more) \(more == 1 ? "arquivo" : "arquivos")", more, first) : .verbatim(first)
    }

    static func textContent(_ value: JSONValue?) -> String? {
        guard let blocks = value?.array else { return value?.string }
        let text = blocks.compactMap { $0["text"]?.string }.joined(separator: "\n")
        return text.isEmpty ? nil : text
    }

    static func compact(_ value: JSONValue?) -> String? {
        guard let value, !value.isNull, let data = try? value.data() else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
