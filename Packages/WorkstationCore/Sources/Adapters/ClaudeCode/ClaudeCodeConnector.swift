import Foundation
import Domain
import Application

/// Conector do Claude Code (Anthropic) via CLI oficial `claude` instalada pelo usuário,
/// no modo `--print` com entrada e saída `stream-json` e o protocolo de controle por stdio
/// (o mesmo que o Claude Agent SDK usa por baixo). O login é o que a própria CLI já tem;
/// o app nunca pede, lê ou guarda chaves ou tokens. Uso pessoal: distribuir um app que usa o
/// login claude.ai de terceiros exige aprovação prévia da Anthropic.
public final class ClaudeCodeConnector: WorkstationConnector, AgentRuntimePort, AgentAccountsPort, ConnectorConfigurable, @unchecked Sendable {
    public typealias TransportFactory = @Sendable (_ executable: String, _ arguments: [String], _ workingDirectory: String?) throws -> any LineTransport

    public let descriptor = ConnectorDescriptors.claudeCode
    public var providerID: ConnectorID { descriptor.id }
    public var supportsResume: Bool { true }
    public static let minimumVersion = SemanticVersion("2.0.0")!
    public var runtimeCapabilities: AgentRuntimeCapabilities {
        AgentRuntimeCapabilities(activity: true, tokenUsage: true, plan: true, steer: true, queue: true, commands: true,
                                 rewind: true, compact: true, goal: true, imageAttachments: true, promptSuggestion: true,
                                 usageLimits: true, permissionModes: [.acceptEdits, .auto, .fullAccess], fork: true,
                                 skillMention: .slash, textGeneration: true, planMode: true, multipleAccounts: true)
    }

    private let locator: ExecutableLocator
    private let runner: any CommandRunning
    /// Abre um processo da CLI com as variáveis da conta, vazias no perfil padrão.
    typealias Launch = @Sendable (_ executable: String, _ arguments: [String], _ workingDirectory: String?, _ profile: [String: String]) throws -> any LineTransport
    private let launch: Launch
    private let profile: [String: String]
    private let baseRunner: any CommandRunning
    private let idleLimit: Duration
    private let openTerminal: @Sendable ([String]) -> Void
    private let sessions: ClaudeSessions
    private let lock = NSLock()
    private var manualPath: String?
    private var resolved: (path: String, version: SemanticVersion)?
    private var cachedModels: [ModelDescriptor]?

    public convenience init(locator: ExecutableLocator = ExecutableLocator(),
                runner: any CommandRunning = ProcessRunner(environment: ClaudeCodeConnector.environment()),
                transportFactory: TransportFactory? = nil,
                idleLimit: Duration = .seconds(900),
                openTerminal: @escaping @Sendable ([String]) -> Void) {
        self.init(locator: locator, runner: runner, folder: nil, idleLimit: idleLimit, launch: { executable, arguments, directory, profile in
            if let transportFactory { return try transportFactory(executable, arguments, directory) }
            return try ProcessLineTransport(executable: executable, arguments: arguments, workingDirectory: directory,
                                            environment: AgentProfile.apply(profile, to: ClaudeCodeConnector.turnEnvironment()))
        }, openTerminal: openTerminal)
    }

    init(locator: ExecutableLocator, runner: any CommandRunning, folder: String? = nil, idleLimit: Duration = .seconds(900),
         launch: @escaping Launch, openTerminal: @escaping @Sendable ([String]) -> Void) {
        profile = AgentProfile.environment(ConnectorDescriptors.claudeCode.id, folder: folder)
        self.locator = locator
        baseRunner = runner
        self.runner = folder == nil ? runner : ProfileRunner(base: runner, profile: profile)
        self.idleLimit = idleLimit
        self.launch = launch
        self.openTerminal = openTerminal
        sessions = ClaudeSessions(idleLimit: idleLimit)
    }

    /// Ambiente saneado (sem chaves nem tokens da Anthropic) e sem marcas de uma sessão do
    /// Claude Code em andamento, para a CLI usar somente o login que ela mesma guarda.
    public static func environment(_ base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var env = EnvironmentSanitizer.sanitize(base)
        for key in ["CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SSE_PORT", "ANTHROPIC_BASE_URL"] { env[key] = nil }
        return env
    }

    /// Ambiente das sessões. A CLI não oferece a lista de etapas aos modelos atuais por padrão; pedida assim,
    /// ela vem como `TodoWrite`, que traz a lista inteira a cada mudança.
    public static func turnEnvironment(_ base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        environment(base).merging(["CLAUDE_CODE_ENABLE_TODO_TOOLS": "1", "CLAUDE_CODE_ENABLE_TASKS": "0"]) { $1 }
    }

    // MARK: Contas

    public func makeAccount(folder: String) -> any AgentAccountConnector {
        ClaudeCodeConnector(locator: locator, runner: baseRunner, folder: folder, idleLimit: idleLimit, launch: launch, openTerminal: openTerminal)
    }

    public var defaultAccountFolder: String? { AgentProfile.defaultFolder("CLAUDE_CONFIG_DIR", ".claude") }

    private func open(_ path: String, _ arguments: [String], _ directory: String?) throws -> any LineTransport {
        try launch(path, arguments, directory, profile)
    }

    // MARK: Configuração

    public var configurationFields: [ConnectorConfigurationField] {
        [ConnectorConfigurationField(key: "executablePath", label: AppText("adapters.pathToTheClaudeExecutable", "Caminho do executável claude"),
                                     help: AppText("adapters.optionalUseItWhenClaudeCode", "Opcional. Use quando o Claude Code não for encontrado automaticamente (o app aberto pelo Finder não herda o PATH do terminal)."),
                                     placeholder: .verbatim("/opt/homebrew/bin/claude"), kind: .executablePath)]
    }

    public func apply(configuration: [String: String]) async {
        let path = configuration["executablePath"]
        let changed = lock.withLock { () -> Bool in
            defer { manualPath = path; resolved = nil }
            return manualPath != path
        }
        if changed {
            lock.withLock { cachedModels = nil }
            await sessions.stopAll()
        }
    }

    // MARK: Ciclo de vida

    public func checkPrerequisites() async -> ConnectionState {
        let manual = lock.withLock { manualPath }
        guard let found = await locator.locate("claude", manualPath: manual) else { return .toolMissing(tool: "claude") }
        guard let result = try? await runner.run(found.path, ["--version"], workingDirectory: nil, timeout: 15),
              result.exitCode == 0, let version = SemanticVersion(result.stdout) else {
            return .error(NormalizedError(code: "version-unreadable", message: AppText("adapters.couldntReadTheClaudeCodeVersion", "Não foi possível ler a versão do Claude Code em \(found.path).", found.path),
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
            let path = try await executable()
            return try await readAccount(path)
        } catch let state as StateError {
            return state.state
        } catch {
            return .error(normalize(error))
        }
    }

    public func testConnection() async -> ConnectionState {
        lock.withLock { resolved = nil; cachedModels = nil }
        let pre = await checkPrerequisites()
        if pre != .checking { return pre }
        return await currentState()
    }

    /// Sem login, abre `claude auth login` no Terminal: o próprio Claude Code conduz o login
    /// no navegador e guarda as credenciais. O app só lê o resultado com `claude auth status`.
    public func connect() async -> ConnectionState {
        let state = await currentState()
        guard state == .loginRequired || state == .sessionExpired, let path = lock.withLock({ resolved?.path }) else { return state }
        openTerminal(AgentProfile.command([path, "auth", "login"], profile))
        return .loginRequired
    }

    /// Encerra os processos locais do Claude Code. Não faz logout na CLI.
    public func disconnect() async -> ConnectionState {
        await sessions.stopAll()
        return .disconnected
    }

    public func capabilities() async -> [Capability: CapabilityStatus] { [.agentRuntime: .available] }

    // MARK: Runtime

    public func availableModels() async throws -> [ModelDescriptor] {
        if let cached = lock.withLock({ cachedModels }) { return cached }
        let path = try await executable()
        // Processo de curta duração: o `initialize` lista os modelos da conta sem chamar o modelo.
        let transport = try open(path, Self.baseArguments, nil)
        defer { transport.close() }
        let response = try await Self.initialize(transport, timeout: 30)
        let models = Self.models(from: response, providerID: providerID)
        guard !models.isEmpty else {
            throw NormalizedError(code: "claude-no-models", message: AppText("adapters.claudeCodeDidntReportAnyAvailable", "O Claude Code não informou modelos disponíveis."),
                                  recovery: AppText("adapters.checkYourSignInWithClaude", "Confira o login com `claude auth status` e teste a conexão."))
        }
        lock.withLock { cachedModels = models }
        return models
    }

    /// Cota da assinatura pelo pedido de controle `get_usage`, o mesmo do `/usage`; não chama o modelo.
    public func usageLimits() async -> [UsageLimitWindow]? {
        guard let path = try? await executable(),
              let transport = try? open(path, Self.baseArguments + ["--no-session-persistence"], nil) else { return nil }
        defer { transport.close() }
        guard (try? await Self.initialize(transport, timeout: 30)) != nil,
              let response = try? await Self.control(transport, subtype: "get_usage", timeout: 30) else { return nil }
        return ClaudeMapping.accountLimits(response)
    }

    public func startTurn(_ request: AgentTurnRequest) -> AsyncThrowingStream<AgentEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream<AgentEvent, Error>.makeStream()
        let task = Task {
            do {
                let path = try await executable()
                // Sessão apagada durante a espera: não abre um processo que ninguém fecharia.
                try Task.checkCancellation()
                try await sessions.startTurn(request, continuation: continuation) { resume, sessionID, fork in
                    var args = Self.baseArguments + ["--append-system-prompt", Self.todoInstructions]
                        + Self.permissionArguments(request, resuming: resume != nil) + ["--model", request.selection.modelID]
                    if let effort = request.selection.effort { args += ["--effort", effort] }
                    if request.promptSuggestions { args += ["--prompt-suggestions", "true"] }
                    if let resume {
                        args += ["--resume", resume]
                        // Rebobinar ou "fork a partir daqui": carrega a conversa só até esta mensagem.
                        if fork, let at = request.forkThroughRunID { args += ["--resume-session-at", at.rawValue] }
                        // `/fork`: a CLI cria uma sessão nova com o histórico da origem.
                        if fork { args.append("--fork-session") }
                    } else { args += ["--session-id", sessionID] }
                    return try self.open(path, args, request.workingDirectory)
                }
            } catch {
                continuation.yield(.failed(normalize(error)))
                continuation.finish()
            }
        }
        continuation.onTermination = { reason in
            if case .cancelled = reason { task.cancel() }
        }
        return stream
    }

    /// Texto auxiliar num processo curto: sem ferramentas (`--tools ""`) e sem gravar a sessão.
    public func generateText(_ request: TextGenerationRequest) async throws -> String {
        let path = try await executable()
        var args = Self.baseArguments + ["--model", request.selection.modelID, "--tools", "", "--no-session-persistence"]
        if let effort = request.selection.effort { args += ["--effort", effort] }
        let transport = try open(path, args, request.workingDirectory)
        defer { transport.close() }
        let message: JSONValue = ["type": "user", "session_id": "", "parent_tool_use_id": .null,
                                  "message": ["role": "user", "content": [["type": "text", "text": .string(request.prompt)]]]]
        // O `initialize` lê a resposta do mesmo fluxo de linhas: termina antes de o leitor do resultado começar.
        _ = try await Self.initialize(transport, timeout: 30)
        try transport.send(ClaudeLine.encode(message))
        return try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                for await line in transport.incoming {
                    guard let value = try? JSONValue.parse(Data(line.utf8)), value["type"]?.string == "result" else { continue }
                    let result = value["result"]?.string ?? ""
                    if value["is_error"]?.bool == true || result.isEmpty {
                        throw NormalizedError(code: "claude-generation", message: result.isEmpty ? AppText("adapters.claudeCodeReturnedNoText", "O Claude Code não devolveu texto.") : .verbatim(result))
                    }
                    return result
                }
                throw NormalizedError(code: "claude-closed", message: AppText("adapters.claudeCodeQuitBeforeResponding", "O Claude Code encerrou antes de responder."))
            }
            group.addTask {
                try await Task.sleep(for: .seconds(120))
                throw NormalizedError(code: "claude-timeout", message: AppText("adapters.claudeCodeTookTooLongTo", "O Claude Code demorou demais para gerar o texto."))
            }
            let first = try await group.next()!
            group.cancelAll()
            return first
        }
    }

    public func cancelTurn(runID: RunID) async {
        await sessions.interrupt(runID: runID)
    }

    /// Sugestão (`prompt_suggestion`) que a CLI manda logo depois do resultado do turno.
    public func promptSuggestion(sessionID: SessionID) async -> String? {
        await promptSuggestion(sessionID: sessionID, wait: .seconds(3))
    }

    func promptSuggestion(sessionID: SessionID, wait: Duration) async -> String? {
        let deadline = ContinuousClock.now + wait
        repeat {
            if let suggestion = await sessions.takeSuggestion(sessionID) { return suggestion }
            try? await Task.sleep(for: .milliseconds(25))
        } while ContinuousClock.now < deadline
        return nil
    }

    /// Encerra o processo da sessão; o próximo turno abre outro com `--resume` e carrega skills e MCP novos.
    public func restartSession(sessionID: SessionID, providerSessionRef: String?) async {
        await sessions.restart(sessionID)
    }

    public func sessionSignals() -> AsyncStream<AgentSessionSignal> { sessions.signals.stream }

    public func stopBackgroundTasks(sessionID: SessionID) async {
        await sessions.stopTasks(sessionID)
    }

    public func closeSession(sessionID: SessionID) async {
        await sessions.close(sessionID)
    }

    public func respond(to approval: ApprovalRequest, decision: ApprovalDecision) async {
        await sessions.answer(approvalID: approval.id, decision: decision)
    }

    public func respond(to question: QuestionRequest, response: QuestionResponse) async {
        await sessions.answer(question, response: response)
    }

    /// Escreve a mensagem no stdin do processo aberto: a CLI a inclui no turno em andamento.
    public func steer(runID: RunID, request: AgentTurnRequest) async throws {
        try await sessions.steer(runID: runID, message: Self.userMessage(for: request))
    }

    /// Modo de permissão do app para as opções de abertura da CLI (`claude --help`).
    /// A sessão retomada continuaria em planejamento sem um modo explícito.
    static func permissionArguments(_ request: AgentTurnRequest, resuming: Bool) -> [String] {
        if request.isPlanning { return ["--permission-mode", "plan"] }
        return switch request.permissionMode {
        case .supervised: resuming ? ["--permission-mode", "default"] : []
        case .acceptEdits: ["--permission-mode", "acceptEdits"]
        case .auto: ["--permission-mode", "auto"]
        case .fullAccess: ["--dangerously-skip-permissions"]
        }
    }

    // MARK: Internos

    /// Modo não interativo com protocolo de controle por stdio, por onde chegam aprovações e perguntas.
    static let baseArguments = [
        "--print", "--output-format", "stream-json", "--input-format", "stream-json", "--verbose",
        "--include-partial-messages", "--permission-prompt-tool", "stdio",
    ]

    /// A CLI adia `TodoWrite`: o modelo recebe só o nome da ferramenta e, sem este pedido, não a carrega.
    /// Numa conversa retomada, a CLI mantém as instruções gravadas no primeiro turno até a próxima compactação.
    static let todoInstructions = """
        When a request takes three or more steps, or changes files and then checks them, keep a checklist with the \
        TodoWrite tool: the app shows it to the user as the progress of the task. If TodoWrite is listed as a deferred \
        tool, load it first with ToolSearch (query "select:TodoWrite"). Create the list before starting the work, keep \
        exactly one step in_progress, and update it as soon as each step finishes. When the work is done, mark the \
        last step completed before writing the final answer. Write the steps in the language of \
        the user. Skip the list for questions and single-step requests.
        """

    struct StateError: Error { let state: ConnectionState }

    private func executable() async throws -> String {
        if let path = lock.withLock({ resolved?.path }) { return path }
        let pre = await checkPrerequisites()
        guard pre == .checking, let path = lock.withLock({ resolved?.path }) else { throw StateError(state: pre) }
        return path
    }

    private func readAccount(_ path: String) async throws -> ConnectionState {
        let result = try await runner.run(path, ["auth", "status", "--json"], workingDirectory: nil, timeout: 20)
        guard let status = try? JSONValue.parse(Data(result.stdout.utf8)) else {
            return result.exitCode == 0
                ? .error(NormalizedError(code: "claude-status-unreadable", message: AppText("adapters.couldntReadTheClaudeCodeSign", "Não foi possível ler o login do Claude Code.")))
                : .loginRequired
        }
        let version = lock.withLock { resolved?.version.description }
        guard status["loggedIn"]?.bool == true else { return .loginRequired }
        if let provider = status["apiProvider"]?.string, provider != "firstParty" {
            return .unavailable(reason: AppText("adapters.claudeCodeIsConfiguredWithA", "O Claude Code está configurado com um provedor de nuvem (\(provider)). O My Workstation aceita somente o login claude.ai.", provider))
        }
        guard status["authMethod"]?.string == "claude.ai" else {
            return .unavailable(reason: AppText("adapters.claudeCodeIsAuthenticatedWithAn", "O Claude Code está autenticado com chave de API ou token. O My Workstation não usa chaves: rode `claude auth logout` e depois Conectar para entrar com a conta claude.ai."))
        }
        if let expires = status["loginExpiresAt"]?.string, let date = ISO8601DateFormatter.withFractions.date(from: expires), date < Date() {
            return .sessionExpired
        }
        let email = status["email"]?.string ?? "Conta claude.ai"
        let plan = (status["subscriptionType"]?.string).map { " (Claude \($0.capitalized))" } ?? ""
        let organization = status["orgName"]?.string
        // O plano muda sem trocar de conta, então não entra na identidade.
        let identity = (status["email"]?.string).map { [$0, organization].compactMap { $0 }.joined(separator: " · ") }
        return .ready(ConnectionDetails(account: email + plan, identity: identity, host: organization, toolPath: path, toolVersion: version))
    }

    static func initialize(_ transport: any LineTransport, timeout: Double) async throws -> JSONValue {
        try await control(transport, subtype: "initialize", timeout: timeout)
    }

    static func control(_ transport: any LineTransport, subtype: String, timeout: Double) async throws -> JSONValue {
        let requestID = UUID().uuidString
        try transport.send(ClaudeLine.encode(["type": "control_request", "request_id": .string(requestID), "request": ["subtype": .string(subtype)]]))
        return try await withThrowingTaskGroup(of: JSONValue.self) { group in
            group.addTask {
                for await line in transport.incoming {
                    guard let message = try? JSONValue.parse(Data(line.utf8)), message["type"]?.string == "control_response",
                          message["response"]?["request_id"]?.string == requestID else { continue }
                    if message["response"]?["subtype"]?.string == "error" {
                        throw NormalizedError(code: "claude-initialize", message: message["response"]?["error"]?.string.map { .verbatim($0) } ?? AppText("adapters.claudeCodeRefusedToInitialize", "O Claude Code recusou a inicialização."))
                    }
                    return message["response"]?["response"] ?? .null
                }
                throw JSONRPCError.closed
            }
            group.addTask {
                try await Task.sleep(for: .seconds(timeout))
                throw JSONRPCError.timeout
            }
            let first = try await group.next()!
            group.cancelAll()
            return first
        }
    }

    static func models(from initialize: JSONValue, providerID: ConnectorID) -> [ModelDescriptor] {
        let all = initialize["models"]?.array ?? []
        let defaultResolved = all.first { $0["value"]?.string == "default" }?["resolvedModel"]?.string
        var seen = Set<String>()
        return all.compactMap { m in
            guard let id = m["value"]?.string, id != "default", m["overflow"]?.bool != true, seen.insert(id).inserted else { return nil }
            let efforts = m["supportsEffort"]?.bool == true ? (m["supportedEffortLevels"]?.array ?? []).compactMap(\.string) : []
            return ModelDescriptor(
                id: id, providerID: providerID, displayName: m["displayName"]?.string ?? id, vendor: "Anthropic",
                detail: m["description"]?.string.flatMap { $0.isEmpty ? nil : $0 },
                efforts: efforts, defaultEffort: efforts.contains("high") ? "high" : efforts.first,
                speeds: [], isAvailable: true,
                isDefault: defaultResolved != nil && m["resolvedModel"]?.string == defaultResolved)
        }
    }

    static func commandText(_ command: AgentCommand) -> String { command.slashText }

    static func userMessage(for request: AgentTurnRequest) -> JSONValue {
        if let command = request.command {
            return ["type": "user", "session_id": "", "parent_tool_use_id": .null,
                    "message": ["role": "user", "content": [["type": "text", "text": .string(commandText(command))]]]]
        }
        var text = AttachmentPolicy.render(request.attachments, into: ContextRendering.append(request.context, to: request.text))
        let files = request.context.filter { $0.kind == .file }.compactMap(\.externalID)
        if !files.isEmpty {
            text += "\n\nArquivos anexados pelo usuário:\n" + files.map { "- @\($0)" }.joined(separator: "\n")
        }
        // Imagens como blocos `image` em base64, como no Agent SDK.
        var images: [JSONValue] = []
        for image in request.attachments where image.kind == .image {
            guard let path = image.path, let type = image.mediaType,
                  let data = FileManager.default.contents(atPath: path) else {
                text += "\n\n(Aviso do app: não foi possível ler a imagem \(image.name); ela não foi enviada.)"
                continue
            }
            images.append(["type": "image", "source": ["type": "base64", "media_type": .string(type),
                                                       "data": .string(data.base64EncodedString())]])
        }
        return ["type": "user", "session_id": "", "parent_tool_use_id": .null,
                "message": ["role": "user", "content": .array([["type": "text", "text": .string(text)]] + images)]]
    }

    private func normalize(_ error: Error) -> NormalizedError {
        if let normalized = error as? NormalizedError { return normalized }
        if let state = error as? StateError, let guidance = state.state.guidanceText {
            return NormalizedError(code: "claude-unavailable", message: guidance)
        }
        if let rpc = error as? JSONRPCError {
            if rpc == .closed { return NormalizedError(code: "claude-closed", message: AppText("adapters.theClaudeCodeProcessQuit", "O processo do Claude Code foi encerrado."), recovery: AppText("adapters.testTheConnectionInSettings", "Teste a conexão em Configurações.")) }
            if rpc == .timeout { return NormalizedError(code: "claude-timeout", message: AppText("adapters.claudeCodeDidntRespondInTime", "O Claude Code não respondeu a tempo."), recovery: AppText("adapters.tryAgain", "Tente novamente.")) }
        }
        return NormalizedError(code: "claude-error", message: .verbatim(DiagnosticRedactor.redact(String(describing: error))))
    }
}

extension ISO8601DateFormatter {
    /// Aceita a data com ou sem frações de segundo.
    static func date(flexible text: String) -> Date? {
        withFractions.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    nonisolated(unsafe) static let withFractions: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
}

enum ClaudeLine {
    static func encode(_ value: JSONValue) throws -> String { String(decoding: try value.data(), as: UTF8.self) }
}

/// Processos `claude` vivos, um por sessão do app (o modelo, o esforço e a pasta são do
/// processo). Roteia a saída para o turno em andamento e guarda as aprovações e perguntas pendentes.
actor ClaudeSessions {
    typealias Spawn = @Sendable (_ resume: String?, _ sessionID: String, _ fork: Bool) throws -> any LineTransport
    typealias Continuation = AsyncThrowingStream<AgentEvent, Error>.Continuation

    final class Live {
        let transport: any LineTransport
        let config: [String?]
        /// Conversa que o processo mantém. A CLI pode trocar o ID; os anteriores continuam valendo para ele.
        var claudeSessionID: String { didSet { knownSessionIDs.insert(claudeSessionID) } }
        private(set) var knownSessionIDs: Set<String>
        let workingDirectory: String?
        var reader: Task<Void, Never>?
        var turn: Continuation?
        var runID: RunID?
        var accepted = false
        var interrupted = false
        /// O último turno terminou num plano à espera do usuário, e o processo continua em planejamento.
        var proposedPlan = false
        /// O turno atual recusa pedidos de edição (refinamento de requisitos).
        var refusesEdits = false
        var subagents: Set<String> = []
        /// Ferramentas de subagentes: id da ferramenta → id do subagente (`parent_tool_use_id`).
        var subagentTools: [String: String] = [:]
        /// Ferramentas cujo resultado não vira atividade (ex.: `TodoWrite`, que vira plano).
        var silentTools: Set<String> = []
        var model: String?
        /// A CLI tem comando em segundo plano (um servidor, por exemplo), que morreria com ela.
        var hasBackgroundWork = false
        /// Tarefas em segundo plano da sessão, sem as da própria CLI.
        var tasks: [BackgroundTask] = []
        /// O turno em andamento foi aberto pelo agente, não por uma mensagem do usuário.
        var isOwnTurn = false
        /// Mensagem que chegou durante um turno do agente e sai quando ele terminar.
        var held: (request: AgentTurnRequest, spawn: Spawn)?
        /// Espera que fecha o processo da sessão parada.
        var idle: Task<Void, Never>?
        /// Última mensagem do assistente na conversa principal: ponto de retorno do turno.
        var lastAssistantUUID: String?
        /// A mensagem do turno saiu, e o agente ainda não reagiu a ela.
        var awaitsReceipt = false
        init(transport: any LineTransport, config: [String?], claudeSessionID: String, workingDirectory: String?) {
            self.workingDirectory = workingDirectory
            self.transport = transport
            self.config = config
            self.claudeSessionID = claudeSessionID
            knownSessionIDs = [claudeSessionID]
        }

        /// O pedido continua a conversa deste processo. Sem referência ou com outra, ele precisa de um processo próprio.
        func continues(_ request: AgentTurnRequest) -> Bool {
            request.providerSessionRef.map(knownSessionIDs.contains) ?? false
        }
    }

    private struct PendingApproval { let session: SessionID; let requestID: String; let input: JSONValue; let suggestions: JSONValue }

    nonisolated let signals = AsyncStream<AgentSessionSignal>.makeStream()
    private let idleLimit: Duration
    private var live: [SessionID: Live] = [:]
    private var suggestions: [SessionID: String] = [:]

    init(idleLimit: Duration) { self.idleLimit = idleLimit }

    func takeSuggestion(_ id: SessionID) -> String? { suggestions.removeValue(forKey: id) }
    private var approvals: [String: PendingApproval] = [:]
    private struct PendingQuestion { let session: SessionID; let requestID: String; let input: JSONValue }
    private var questions: [String: PendingQuestion] = [:]

    /// `acceptedRun` é a execução de uma mensagem que esperou o turno do agente: o app já a conhece.
    func startTurn(_ request: AgentTurnRequest, continuation: Continuation, acceptedRun: RunID? = nil, spawn: @escaping Spawn) throws {
        if let existing = live[request.sessionID], existing.turn != nil, existing.isOwnTurn, existing.held == nil,
           existing.continues(request) {
            // O restante do turno do agente segue nesta execução, e a mensagem sai no fim dele.
            existing.turn?.finish()
            existing.turn = continuation
            existing.runID = RunID(UUID().uuidString)
            existing.accepted = false
            existing.held = (request, spawn)
            suggestions[request.sessionID] = nil
            accept(existing)
            return
        }
        let config = [request.selection.modelID, request.selection.effort, request.workingDirectory, request.isPlanning ? "plan" : request.permissionMode.rawValue,
                      request.promptSuggestions ? "suggestions" : nil,
                      // As autorizações "para a sessão" vivem no processo: as de antes não valem no refinamento.
                      request.refusesEdits ? "refusesEdits" : nil]
        suggestions[request.sessionID] = nil
        var session = live[request.sessionID]
        if let existing = session, existing.config != config || existing.turn != nil || !existing.continues(request)
            || (existing.proposedPlan && !request.isPlanning) {
            stop(request.sessionID, error: nil)
            session = nil
        }
        if session == nil {
            let newID = UUID().uuidString.lowercased()
            var resume = request.providerSessionRef
            var fork = false
            if resume == nil, let source = request.forkFromRef {
                resume = source
                fork = true
            }
            let transport = try spawn(resume, newID, fork)
            // Na bifurcação, o id real vem nas mensagens da CLI (`session_id`).
            let created = Live(transport: transport, config: config, claudeSessionID: fork ? newID : (resume ?? newID),
                               workingDirectory: request.workingDirectory)
            live[request.sessionID] = created
            let id = request.sessionID
            let lines = transport.incoming
            created.reader = Task { [weak self] in
                for await line in lines { await self?.receive(line, session: id) }
                await self?.processEnded(id, transport: transport)
            }
            try transport.send(ClaudeLine.encode(["type": "control_request", "request_id": .string(UUID().uuidString),
                                                  "request": ["subtype": "initialize"]]))
            session = created
        }
        guard let session else { return }
        session.idle?.cancel()
        session.idle = nil
        session.turn = continuation
        session.isOwnTurn = false
        session.runID = acceptedRun ?? RunID(UUID().uuidString)
        session.accepted = acceptedRun != nil
        session.interrupted = false
        session.proposedPlan = false
        session.refusesEdits = request.refusesEdits
        session.lastAssistantUUID = nil
        session.awaitsReceipt = request.reportsDelivery
        if request.reportsDelivery { continuation.yield(.delivery(.sending)) }
        do {
            try session.transport.send(ClaudeLine.encode(ClaudeCodeConnector.userMessage(for: request)))
        } catch {
            // A linha não foi escrita: a mensagem não chegou ao agente.
            if request.reportsDelivery { continuation.yield(.delivery(.rejected)) }
            throw error
        }
    }

    /// O agente reagiu à mensagem do turno: ela está na conversa dele.
    private func noteReceipt(_ session: Live) {
        guard session.awaitsReceipt else { return }
        session.awaitsReceipt = false
        session.turn?.yield(.delivery(.received))
    }

    /// `--resume` de uma conversa que não existe mais: a CLI responde isso e sai, sem ler a mensagem.
    private func refuseResume(_ message: JSONValue, session: Live, id: SessionID) -> Bool {
        guard session.awaitsReceipt, message["type"]?.string == "result", let turn = session.turn else { return false }
        let errors = (message["errors"]?.array ?? []).compactMap(\.string)
        guard message["startup_failure_reason"]?.string == "resume_target_not_found"
            || errors.contains(where: { $0.hasPrefix("No conversation found with session ID") }) else { return false }
        session.turn = nil
        turn.yield(.delivery(.resumeRefused))
        stop(id, error: nil)
        turn.yield(.failed(NormalizedError(code: "claude-resume", message: AppText("adapters.claudeCodeNoLongerHasThis", "O Claude Code não tem mais esta conversa."))))
        turn.finish()
        return true
    }

    /// O agente voltou a trabalhar sem um pedido: abre um turno para o que ele fizer.
    private func openOwnTurn(_ id: SessionID, _ session: Live) {
        let (events, continuation) = AsyncThrowingStream<AgentEvent, Error>.makeStream()
        session.idle?.cancel()
        session.idle = nil
        session.turn = continuation
        session.isOwnTurn = true
        session.runID = RunID(UUID().uuidString)
        session.accepted = false
        session.interrupted = false
        session.lastAssistantUUID = nil
        accept(session)
        signals.continuation.yield(.turnStarted(id, events: events))
    }

    /// Envia a mensagem que esperou o turno do agente.
    private func release(_ held: (request: AgentTurnRequest, spawn: Spawn), continuation: Continuation, runID: RunID?) {
        do {
            try startTurn(held.request, continuation: continuation, acceptedRun: runID, spawn: held.spawn)
        } catch {
            live[held.request.sessionID]?.turn = nil
            continuation.yield(.failed((error as? NormalizedError)
                ?? NormalizedError(code: "claude", message: .verbatim(DiagnosticRedactor.redact(String(describing: error))))))
            continuation.finish()
        }
    }

    // MARK: Tarefas em segundo plano

    /// A CLI manda a lista viva inteira a cada mudança (2.1.203 ou mais nova).
    private func tasksChanged(_ message: JSONValue, session: Live, id: SessionID) {
        let all = message["tasks"]?.array ?? []
        session.hasBackgroundWork = !all.isEmpty
        let started = Dictionary(session.tasks.map { ($0.id, $0.startedAt) }, uniquingKeysWith: { first, _ in first })
        // `ambient` marca o que não faz parte do trabalho da sessão: segura o processo, mas não aparece.
        publish(all.compactMap { task in
            guard task["ambient"]?.bool != true, let taskID = task["task_id"]?.string else { return nil }
            return BackgroundTask(id: taskID, title: task["description"]?.string.map { .verbatim($0) } ?? AppText("activity.backgroundTask", "Tarefa em segundo plano"),
                                  startedAt: started[taskID] ?? Date())
        }, session: session, id: id)
        if all.isEmpty {
            if session.turn == nil { closeWhenIdle(id, session) }
        } else {
            session.idle?.cancel()
            session.idle = nil
        }
    }

    private func publish(_ tasks: [BackgroundTask], session: Live, id: SessionID) {
        guard session.tasks != tasks else { return }
        session.tasks = tasks
        signals.continuation.yield(.backgroundTasksChanged(id, tasks))
    }

    func stopTasks(_ id: SessionID) {
        guard let session = live[id] else { return }
        for task in session.tasks {
            try? session.transport.send(ClaudeLine.encode(["type": "control_request", "request_id": .string(UUID().uuidString),
                                                           "request": ["subtype": "stop_task", "task_id": .string(task.id)]]))
        }
    }

    func steer(runID: RunID, message: JSONValue) throws {
        guard let session = live.values.first(where: { $0.runID == runID && $0.turn != nil }) else {
            throw NormalizedError(code: "claude-steer", message: AppText("adapters.theClaudeCodeTurnHasAlready", "O turno do Claude Code já terminou."))
        }
        try session.transport.send(ClaudeLine.encode(message))
    }

    /// Fecha o processo de uma sessão parada; turnos em andamento não são interrompidos.
    func restart(_ id: SessionID) {
        guard let session = live[id], session.turn == nil else { return }
        stop(id, error: nil)
    }

    /// Sessão apagada: fecha o processo mesmo com turno em andamento.
    func close(_ id: SessionID) {
        stop(id, error: nil)
        suggestions[id] = nil
    }

    /// Cada processo ocupa memória enquanto vive. Depois de um tempo sem turno ele fecha, e o próximo turno
    /// retoma a conversa com `--resume`.
    private func closeWhenIdle(_ id: SessionID, _ session: Live) {
        session.idle?.cancel()
        guard !session.hasBackgroundWork else { return }
        let limit = idleLimit
        let transport = session.transport
        session.idle = Task { [weak self] in
            try? await Task.sleep(for: limit)
            await self?.closeIdle(id, transport: transport)
        }
    }

    private func closeIdle(_ id: SessionID, transport: any LineTransport) {
        guard !Task.isCancelled, let session = live[id], session.transport === transport, session.turn == nil else { return }
        stop(id, error: nil)
    }

    func interrupt(runID: RunID) {
        guard let session = live.values.first(where: { $0.runID == runID && $0.turn != nil }) else { return }
        session.interrupted = true
        try? session.transport.send(ClaudeLine.encode(["type": "control_request", "request_id": .string(UUID().uuidString),
                                                       "request": ["subtype": "interrupt"]]))
    }

    func answer(approvalID: String, decision: ApprovalDecision) {
        guard let pending = approvals.removeValue(forKey: approvalID), let session = live[pending.session] else { return }
        let result: JSONValue
        switch decision {
        case .approve:
            result = ["behavior": "allow", "updatedInput": pending.input]
        case .approveForSession:
            // As sugestões da CLI viram regras só desta sessão: nada é gravado nas configurações do usuário.
            let updates = (pending.suggestions.array ?? []).map { suggestion -> JSONValue in
                guard case .object(var fields) = suggestion else { return suggestion }
                fields["destination"] = "session"
                return .object(fields)
            }
            result = ["behavior": "allow", "updatedInput": pending.input, "updatedPermissions": .array(updates)]
        case .decline:
            result = ["behavior": "deny", "message": "O usuário recusou esta ação no My Workstation."]
        }
        reply(result, to: pending.requestID, session: session)
    }

    func answer(_ question: QuestionRequest, response: QuestionResponse) {
        guard let pending = questions.removeValue(forKey: question.id), let session = live[pending.session] else { return }
        reply(ClaudeMapping.answer(question, response, input: pending.input), to: pending.requestID, session: session)
    }

    private func reply(_ result: JSONValue, to requestID: String, session: Live) {
        try? session.transport.send(ClaudeLine.encode(["type": "control_response", "response": [
            "subtype": "success", "request_id": .string(requestID), "response": result,
        ]]))
    }

    func stopAll() {
        for id in Array(live.keys) {
            stop(id, error: NormalizedError(code: "claude-stopped", message: AppText("adapters.theConnectionToClaudeCodeWas", "A conexão com o Claude Code foi encerrada.")))
        }
    }

    private func stop(_ id: SessionID, error: NormalizedError?) {
        guard let session = live.removeValue(forKey: id) else { return }
        session.reader?.cancel()
        session.idle?.cancel()
        session.transport.close()
        publish([], session: session, id: id)
        if let turn = session.turn {
            turn.yield(error.map { .failed($0) } ?? .cancelled)
            turn.finish()
        }
        approvals = approvals.filter { $0.value.session != id }
        questions = questions.filter { $0.value.session != id }
    }

    private func processEnded(_ id: SessionID, transport: any LineTransport) {
        guard let session = live[id], session.transport === transport else { return }
        let detail = (transport as? ProcessLineTransport)?.diagnostics.suffix(3).joined(separator: "\n")
        stop(id, error: NormalizedError(code: "claude-closed", message: AppText("adapters.theClaudeCodeProcessQuit", "O processo do Claude Code foi encerrado."),
                                        recovery: detail.flatMap { $0.isEmpty ? nil : AppText("error.detail", "Detalhe: \($0)", $0) } ?? AppText("adapters.testTheConnectionInSettings", "Teste a conexão em Configurações.")))
    }

    private func accept(_ session: Live) {
        guard !session.accepted, let turn = session.turn, let runID = session.runID else { return }
        session.accepted = true
        turn.yield(.accepted(runID: runID, providerSessionRef: session.claudeSessionID))
    }

    private func receive(_ line: String, session id: SessionID) {
        guard let session = live[id], let message = try? JSONValue.parse(Data(line.utf8)) else { return }
        let type = message["type"]?.string
        if type == "control_request" {
            handleControl(message, session: session, id: id)
            return
        }
        if type == "control_response" || type == "keep_alive" { return }
        if refuseResume(message, session: session, id: id) { return }
        if let sid = message["session_id"]?.string, !sid.isEmpty { session.claudeSessionID = sid }
        if type == "prompt_suggestion" {
            // Chega depois do resultado, com o turno já fechado.
            if let suggestion = message["suggestion"]?.string, !suggestion.isEmpty { suggestions[id] = suggestion }
            return
        }
        if type == "system", message["subtype"]?.string == "background_tasks_changed" {
            tasksChanged(message, session: session, id: id)
            return
        }
        let isMain = message["parent_tool_use_id"]?.isNull ?? true
        if session.turn == nil, isMain, type == "assistant" || type == "stream_event" { openOwnTurn(id, session) }
        guard let turn = session.turn else { return }
        accept(session)
        if type == "assistant" || type == "stream_event" { noteReceipt(session) }
        switch type {
        case "system":
            if message["subtype"]?.string == "init" {
                session.model = message["model"]?.string ?? session.model
                if let info = ClaudeMapping.sessionInfo(message) { turn.yield(.sessionInfo(info)) }
                if let info = ClaudeMapping.commandInfo(message) { turn.yield(.sessionInfo(info)) }
            } else if message["subtype"]?.string == "compact_boundary" {
                turn.yield(.providerNotice(ProviderNotice(level: .info, text: AppText("adapters.contextCompacted", "Contexto compactado."))))
            }
        case "rate_limit_event":
            let windows = ClaudeMapping.limits(message["rate_limit_info"] ?? .null)
            if !windows.isEmpty { turn.yield(.usageLimitsUpdated(windows)) }
        case "stream_event":
            let event = message["event"] ?? .null
            if isMain, event["type"]?.string == "content_block_delta", event["delta"]?["type"]?.string == "text_delta",
               let text = event["delta"]?["text"]?.string {
                turn.yield(.textDelta(text))
            }
        case "assistant":
            let content = message["message"]?["content"]?.array ?? []
            if isMain, let uuid = message["uuid"]?.string { session.lastAssistantUUID = uuid }
            if content.contains(where: { $0["input"]?["run_in_background"]?.bool == true }) { session.hasBackgroundWork = true }
            if isMain {
                let text = content.filter { $0["type"]?.string == "text" }.compactMap { $0["text"]?.string }.joined()
                if !text.isEmpty { turn.yield(.messageCompleted(text)) }
            }
            if isMain {
                let messageID = message["message"]?["id"]?.string ?? message["uuid"]?.string ?? UUID().uuidString
                for (index, block) in content.enumerated() {
                    switch block["type"]?.string {
                    case "thinking":
                        guard let text = block["thinking"]?.string, !text.isEmpty else { continue }
                        let id = "\(messageID)-thinking-\(index)"
                        turn.yield(.activityStarted(ActivityItem(id: id, runID: session.runID, kind: .reasoning, title: AppText("adapters.reasoning", "Raciocínio"))))
                        turn.yield(.activityCompleted(ActivityUpdate(id: id, output: text, state: .completed)))
                    case "tool_use":
                        guard let toolID = block["id"]?.string, let name = block["name"]?.string else { continue }
                        if name == "TodoWrite" {
                            session.silentTools.insert(toolID)
                            turn.yield(.planUpdated(ClaudeMapping.plan(block["input"] ?? .null, runID: session.runID)))
                        } else if [ClaudeMapping.questionTool, ClaudeMapping.planTool].contains(name) {
                            session.silentTools.insert(toolID)
                        } else if !["Task", "Agent"].contains(name) {
                            turn.yield(.activityStarted(ClaudeMapping.activity(id: toolID, name: name, input: block["input"] ?? .null, runID: session.runID)))
                        }
                    default: break
                    }
                }
            }
            if !isMain, let parent = message["parent_tool_use_id"]?.string {
                for block in content where block["type"]?.string == "tool_use" {
                    guard let toolID = block["id"]?.string, let name = block["name"]?.string,
                          !["Task", "Agent", "TodoWrite", ClaudeMapping.questionTool].contains(name) else { continue }
                    session.subagentTools[toolID] = parent
                    turn.yield(.subagentEvent(subagentID: parent, event: .activityStarted(
                        ClaudeMapping.activity(id: toolID, name: name, input: block["input"] ?? .null, runID: session.runID))))
                }
            }
            for block in content where isMain && block["type"]?.string == "tool_use" && ["Task", "Agent"].contains(block["name"]?.string ?? "") {
                guard let toolID = block["id"]?.string else { continue }
                session.subagents.insert(toolID)
                let title = block["input"]?["description"]?.string ?? block["input"]?["prompt"]?.string
                turn.yield(.subagent(SubagentInfo(id: toolID, title: title.map { .verbatim(String($0.prefix(80))) } ?? SubagentInfo.unnamed, status: .running)))
            }
        case "user":
            let results = (message["message"]?["content"]?.array ?? []).filter { $0["type"]?.string == "tool_result" }
            // O diff vem uma vez por mensagem: só vale quando há um único resultado.
            let patch = results.count == 1 ? ClaudeMapping.patch(message["tool_use_result"], workingDirectory: session.workingDirectory) : nil
            for block in results {
                guard let toolID = block["tool_use_id"]?.string else { continue }
                let failed = block["is_error"]?.bool == true
                if let parent = session.subagentTools.removeValue(forKey: toolID) {
                    let output = failed ? ClaudeMapping.text(block["content"]) : patch ?? ClaudeMapping.text(block["content"])
                    turn.yield(.subagentEvent(subagentID: parent, event: .activityCompleted(ActivityUpdate(
                        id: toolID, output: output, exitCode: ClaudeMapping.exitCode(output), state: failed ? .failed : .completed))))
                } else if session.subagents.remove(toolID) != nil {
                    turn.yield(.subagent(SubagentInfo(id: toolID, title: SubagentInfo.unnamed, status: failed ? .failed : .completed)))
                } else if session.silentTools.remove(toolID) == nil, isMain {
                    let output = failed ? ClaudeMapping.text(block["content"]) : patch ?? ClaudeMapping.text(block["content"])
                    turn.yield(.activityCompleted(ActivityUpdate(id: toolID, output: output, exitCode: ClaudeMapping.exitCode(output),
                                                                 state: failed ? .failed : .completed)))
                }
            }
        case "result":
            if let usage = ClaudeMapping.usage(message, model: session.model) { turn.yield(.usageUpdated(usage)) }
            let held = session.interrupted ? nil : session.held
            let runID = session.runID
            if session.interrupted {
                turn.yield(.cancelled)
            } else if held != nil {
                // Fim do turno do agente dentro da execução do usuário, que continua com a mensagem dele.
                if let uuid = session.lastAssistantUUID { turn.yield(.checkpoint(uuid)) }
            } else if !session.proposedPlan, message["is_error"]?.bool == true || (message["subtype"]?.string ?? "success") != "success" {
                let detail = message["result"]?.string ?? (message["errors"]?.array ?? []).compactMap(\.string).joined(separator: "\n")
                turn.yield(.failed(NormalizedError(code: "claude-turn-failed",
                                                   message: detail.isEmpty ? AppText("adapters.theClaudeCodeRunFailed", "A execução do Claude Code falhou.") : .verbatim(DiagnosticRedactor.redact(detail)))))
            } else {
                noteReceipt(session)
                if let uuid = session.lastAssistantUUID { turn.yield(.checkpoint(uuid)) }
                turn.yield(.completed)
            }
            session.awaitsReceipt = false
            if held == nil { turn.finish() }
            session.held = nil
            session.isOwnTurn = false
            session.turn = nil
            session.runID = nil
            session.subagents = []
            session.subagentTools = [:]
            session.silentTools = []
            approvals = approvals.filter { $0.value.session != id }
            questions = questions.filter { $0.value.session != id }
            if let held { release(held, continuation: turn, runID: runID) } else { closeWhenIdle(id, session) }
        default:
            break
        }
    }

    private func handleControl(_ message: JSONValue, session: Live, id: SessionID) {
        guard let requestID = message["request_id"]?.string else { return }
        let request = message["request"] ?? .null
        if session.turn == nil, request["subtype"]?.string == "can_use_tool" { openOwnTurn(id, session) }
        guard request["subtype"]?.string == "can_use_tool", let turn = session.turn, let runID = session.runID else {
            // Pedidos que este cliente não implementa são recusados de forma explícita.
            try? session.transport.send(ClaudeLine.encode(["type": "control_response", "response": [
                "subtype": "error", "request_id": .string(requestID), "error": "Pedido não suportado pelo My Workstation.",
            ]]))
            return
        }
        accept(session)
        noteReceipt(session)
        let key = UUID().uuidString
        let input = request["input"] ?? .object([:])
        if request["tool_name"]?.string == ClaudeMapping.questionTool {
            guard let question = ClaudeMapping.question(input, id: key, runID: runID) else {
                reply(["behavior": "deny", "message": "O My Workstation não entendeu a pergunta. Pergunte em texto."], to: requestID, session: session)
                return
            }
            questions[key] = PendingQuestion(session: id, requestID: requestID, input: input)
            turn.yield(.questionRequested(question))
            return
        }
        // O plano encerra o turno: a decisão do usuário vem depois, e a CLI trata a interrupção como erro.
        if request["tool_name"]?.string == ClaudeMapping.planTool, request["tool_use_id"]?.string.map({ session.subagentTools[$0] == nil }) ?? true {
            guard let plan = input["plan"]?.string, !plan.isEmpty else {
                reply(["behavior": "deny", "message": "O plano chegou vazio. Envie o texto completo do plano."], to: requestID, session: session)
                return
            }
            session.proposedPlan = true
            turn.yield(.planProposed(plan))
            reply(["behavior": "deny", "message": "O plano foi guardado para revisão do usuário.", "interrupt": true], to: requestID, session: session)
            return
        }
        if session.refusesEdits, Self.editTools.contains(request["tool_name"]?.string ?? "") {
            reply(["behavior": "deny", "message": "Os requisitos ainda estão em refinamento: nenhum arquivo pode ser alterado antes da aprovação."],
                  to: requestID, session: session)
            return
        }
        approvals[key] = PendingApproval(session: id, requestID: requestID, input: input, suggestions: request["permission_suggestions"] ?? .array([]))
        let approval = ApprovalRequest(id: key, runID: runID, summary: Self.summary(tool: request["tool_name"]?.string ?? "ferramenta", input: input),
                                       detail: request["description"]?.string ?? request["decision_reason"]?.string)
        // Pedido de uma ferramenta de subagente: aparece na sessão pai com o nome do subagente.
        if let toolID = request["tool_use_id"]?.string, let parent = session.subagentTools[toolID] {
            turn.yield(.subagentEvent(subagentID: parent, event: .approvalRequested(approval)))
        } else {
            turn.yield(.approvalRequested(approval))
        }
    }

    static let editTools: Set<String> = ["Edit", "Write", "MultiEdit", "NotebookEdit"]

    static func summary(tool: String, input: JSONValue) -> AppText {
        switch tool {
        case "Bash":
            input["command"]?.string.map { .runCommand($0) } ?? AppText("approval.runACommand", "Executar `comando`")
        case _ where editTools.contains(tool):
            (input["file_path"]?.string ?? input["notebook_path"]?.string).map { AppText("approval.changeFile", "Alterar \($0)", $0) }
                ?? AppText("approval.changeAFile", "Alterar arquivo")
        case "WebFetch":
            input["url"]?.string.map { AppText("approval.openPage", "Abrir \($0)", $0) } ?? AppText("approval.openAPage", "Abrir página da web")
        default: AppText("adapters.useTheToolTool", "Usar a ferramenta \(tool)", tool)
        }
    }
}

/// Tradução das mensagens `stream-json` do Claude Code (conferidas numa gravação da CLI 2.1.352
/// e na documentação do Agent SDK) para o domínio.
enum ClaudeMapping {
    static let questionTool = "AskUserQuestion"
    /// Entrega o plano e pede para sair do planejamento.
    static let planTool = "ExitPlanMode"

    static func question(_ input: JSONValue, id: String, runID: RunID) -> QuestionRequest? {
        let questions = (input["questions"]?.array ?? []).enumerated().compactMap { index, item -> UserQuestion? in
            guard let text = item["question"]?.string else { return nil }
            let options = (item["options"]?.array ?? []).compactMap { option in
                option["label"]?.string.map { UserQuestion.Option(id: $0, label: $0, detail: option["description"]?.string) }
            }
            return UserQuestion(id: String(index), header: item["header"]?.string, text: text, options: options,
                                allowsMultiple: item["multiSelect"]?.bool == true, textFormat: .text)
        }
        return questions.isEmpty ? nil : QuestionRequest(id: id, runID: runID, questions: questions, acceptsReply: true)
    }

    /// Resposta do `AskUserQuestion`: as respostas voltam na entrada da ferramenta, pelo texto da pergunta.
    static func answer(_ request: QuestionRequest, _ response: QuestionResponse, input: JSONValue) -> JSONValue {
        guard case .object(var updated) = input else { return ["behavior": "deny", "message": "Pergunta inválida."] }
        switch response {
        case .answers(let answers):
            updated["answers"] = .object(Dictionary(request.questions.map { ($0.text, .string($0.describe(answers[$0.id]))) }) { $1 })
        case .reply(let text):
            if request.questions.count == 1 {
                updated["answers"] = .object([request.questions[0].text: .string(text)])
            } else {
                updated["answers"] = [:]
                updated["response"] = .string(text)
            }
        case .dismissed:
            return ["behavior": "deny", "message": "O usuário dispensou a pergunta no My Workstation."]
        }
        return ["behavior": "allow", "updatedInput": .object(updated)]
    }

    static func sessionInfo(_ initMessage: JSONValue) -> RuntimeSessionInfo? {
        guard initMessage["model"] != nil || initMessage["cwd"] != nil else { return nil }
        return RuntimeSessionInfo(model: initMessage["model"]?.string, workingDirectory: initMessage["cwd"]?.string,
                                  permissionDescription: initMessage["permissionMode"]?.string,
                                  cliVersion: initMessage["claude_code_version"]?.string)
    }

    /// Comandos de barra e skills anunciados no `init` (sem os internos, que começam com `__`).
    static func commandInfo(_ initMessage: JSONValue) -> RuntimeSessionInfo? {
        func names(_ key: String) -> [String]? {
            initMessage[key]?.array?.compactMap(\.string).filter { !$0.hasPrefix("__") }
        }
        let commands = names("slash_commands"), skills = names("skills")
        guard commands != nil || skills != nil else { return nil }
        return RuntimeSessionInfo(commands: commands, skills: skills)
    }

    static func activity(id: String, name: String, input: JSONValue, runID: RunID?) -> ActivityItem {
        func file(_ key: String) -> (AppText, String?) {
            let path = input[key]?.string
            return (.verbatim(path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? name), path)
        }
        let kind: ActivityItem.Kind
        let title: AppText
        let detail: String?
        switch name {
        case "Bash":
            (kind, title, detail) = (.command, input["command"]?.string.map { .verbatim($0) } ?? .command, input["description"]?.string)
        case "Edit", "Write", "MultiEdit":
            let (t, p) = file("file_path")
            (kind, title, detail) = (.fileChange, t, p)
        case "NotebookEdit":
            let (t, p) = file("notebook_path")
            (kind, title, detail) = (.fileChange, t, p)
        case "Read":
            let (t, p) = file("file_path")
            (kind, title, detail) = (.toolCall, AppText("activity.read", "Ler \(t)", t), p)
        case "Grep", "Glob":
            (kind, title, detail) = (.search, .verbatim(input["pattern"]?.string ?? name), input["path"]?.string)
        case "WebSearch":
            (kind, title, detail) = (.webSearch, input["query"]?.string.map { .verbatim($0) } ?? .webSearch, nil)
        case "WebFetch":
            (kind, title, detail) = (.webSearch, input["url"]?.string.map { .verbatim($0) } ?? AppText("activity.webPage", "Página da web"), input["prompt"]?.string)
        default:
            if name.hasPrefix("mcp__") {
                let parts = name.dropFirst(5).components(separatedBy: "__")
                (kind, title, detail) = (.mcpToolCall, .verbatim(parts.count >= 2 ? "\(parts[0]) · \(parts.dropFirst().joined(separator: "__"))" : name),
                                         CodexMapping.compact(input))
            } else {
                (kind, title, detail) = (.toolCall, .verbatim(name), CodexMapping.compact(input))
            }
        }
        return ActivityItem(id: id, runID: runID, kind: kind, title: title, input: detail)
    }

    static func plan(_ input: JSONValue, runID: RunID?) -> AgentPlan {
        let steps = (input["todos"]?.array ?? []).compactMap { todo -> AgentPlan.Step? in
            let status: AgentPlan.Step.Status = switch todo["status"]?.string {
            case "completed": .completed
            case "in_progress": .inProgress
            default: .pending
            }
            // Em andamento, a CLI informa a forma no gerúndio ("Corrigindo o teste").
            let text = status == .inProgress ? (todo["activeForm"]?.string ?? todo["content"]?.string) : todo["content"]?.string
            return text.map { AgentPlan.Step(text: $0, status: status) }
        }
        return AgentPlan(steps: steps, runID: runID)
    }

    /// Diff de Edit, Write e MultiEdit: a CLI informa os trechos (`structuredPatch`) ou, num arquivo novo, o conteúdo.
    static func patch(_ result: JSONValue?, workingDirectory: String?) -> String? {
        guard let file = result?["filePath"]?.string, let hunks = result?["structuredPatch"]?.array else { return nil }
        let path = UnifiedDiff.relativePath(file, to: workingDirectory)
        if result?["type"]?.string == "create" { return UnifiedDiff.patch(path: path, old: nil, new: result?["content"]?.string ?? "") }
        guard !hunks.isEmpty else { return nil }
        func int(_ hunk: JSONValue, _ key: String) -> Int { Int(hunk[key]?.number ?? 0) }
        return ([UnifiedDiff.header(path)] + hunks.flatMap { hunk in
            ["@@ -\(int(hunk, "oldStart")),\(int(hunk, "oldLines")) +\(int(hunk, "newStart")),\(int(hunk, "newLines")) @@"]
                + (hunk["lines"]?.array ?? []).compactMap(\.string)
        }).joined(separator: "\n")
    }

    static func text(_ content: JSONValue?) -> String? { CodexMapping.textContent(content) }

    /// A CLI informa falhas do Bash como "Exit code N" na primeira linha do resultado.
    static func exitCode(_ output: String?) -> Int? {
        guard let first = output?.split(separator: "\n", maxSplits: 1).first, first.hasPrefix("Exit code ") else { return nil }
        return Int(first.dropFirst("Exit code ".count).trimmingCharacters(in: .whitespaces))
    }

    static func usage(_ result: JSONValue, model: String?) -> TokenUsage? {
        guard let byModel = (result["model_usage_since_last_result"] ?? result["modelUsage"])?.objectValues else {
            guard let u = result["usage"], !u.isNull else { return nil }
            func int(_ k: String) -> Int { Int(u[k]?.number ?? 0) }
            return TokenUsage(inputTokens: int("input_tokens"), cachedInputTokens: int("cache_read_input_tokens"),
                              cacheWriteTokens: int("cache_creation_input_tokens"), outputTokens: int("output_tokens"),
                              contextTokens: contextTokens(result), costUSD: result["total_cost_usd"]?.number)
        }
        var total = TokenUsage()
        var cost: Double?
        for (_, m) in byModel {
            func int(_ k: String) -> Int { Int(m[k]?.number ?? 0) }
            total = total + TokenUsage(inputTokens: int("inputTokens"), cachedInputTokens: int("cacheReadInputTokens"),
                                       cacheWriteTokens: int("cacheCreationInputTokens"), outputTokens: int("outputTokens"),
                                       reasoningTokens: int("thinkingTokens"))
            if let c = m["costUSD"]?.number { cost = (cost ?? 0) + c }
        }
        total.costUSD = cost
        total.contextTokens = contextTokens(result)
        let main = model.flatMap { byModel[$0] } ?? result["modelUsage"]?.objectValues?.values.first
        total.contextWindow = (main?["contextWindow"]?.number).map { Int($0) }
        return total
    }

    /// Ocupação do contexto: entrada completa e saída da última chamada ao modelo.
    private static func contextTokens(_ result: JSONValue) -> Int? {
        guard let last = result["usage"]?["iterations"]?.array?.last else { return nil }
        let keys = ["input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens", "output_tokens"]
        return keys.reduce(0) { $0 + Int(last[$1]?.number ?? 0) }
    }

    private static let limitOrder = ["five_hour", "seven_day", "seven_day_opus", "seven_day_sonnet"]
    private static let limitLabels: [String: AppText] = [
        "five_hour": .hours(5), "seven_day": .days(7),
        "seven_day_opus": AppText("quota.sevenDaysOpus", "7 dias (Opus)"), "seven_day_sonnet": AppText("quota.sevenDaysSonnet", "7 dias (Sonnet)"),
    ]

    /// Resposta do `get_usage`: aqui `utilization` vem em porcentagem, e a data em ISO 8601.
    static func accountLimits(_ response: JSONValue) -> [UsageLimitWindow] {
        limitOrder.compactMap { key in
            guard let w = response["rate_limits"]?[key], let used = (w["utilization_precise"] ?? w["utilization"])?.number else { return nil }
            return UsageLimitWindow(id: "claude.\(key)", label: limitLabels[key] ?? .verbatim(key), usedFraction: used / 100,
                                    resetsAt: w["resets_at"]?.string.flatMap(ISO8601DateFormatter.date(flexible:)))
        }
    }

    static func limits(_ info: JSONValue) -> [UsageLimitWindow] {
        guard let windows = info["unifiedWindows"]?.objectValues else { return [] }
        return windows.keys.sorted { (limitOrder.firstIndex(of: $0) ?? 99, $0) < (limitOrder.firstIndex(of: $1) ?? 99, $1) }.compactMap { key in
            guard let w = windows[key], let used = w["utilization"]?.number else { return nil }
            return UsageLimitWindow(id: "claude.\(key)", label: limitLabels[key] ?? .verbatim(key), usedFraction: used,
                                    resetsAt: w["resetsAt"]?.number.map { Date(timeIntervalSince1970: $0) })
        }
    }
}

extension JSONValue {
    var objectValues: [String: JSONValue]? { if case .object(let o) = self { return o }; return nil }
}
