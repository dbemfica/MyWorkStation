import Foundation
import Domain
import Application

/// Como a CLI representa os modos de permissão do app.
struct ACPPermissions: Sendable {
    /// Categoria da opção de sessão que guarda o modo.
    let category: String
    let values: [PermissionMode: String]
    /// Argumentos extras ao abrir a CLI, para o que ela só aceita na partida.
    var arguments: [PermissionMode: [String]] = [:]

    /// Modos além do Supervisionado, na ordem do app.
    var modes: [PermissionMode] { PermissionMode.allCases.filter { $0 != .supervised && values[$0] != nil } }
}

/// Como a CLI planeja sem editar o projeto.
struct ACPPlanning: Sendable {
    /// Categoria da opção de sessão que guarda o modo.
    var category = "mode"
    var value = "plan"
    /// Modo para onde voltar, já que a sessão retomada pode continuar planejando; `nil` quando o modo de permissão usa a mesma opção.
    var normal: String?
    /// Nome do arquivo em que a CLI guarda o plano, fora do projeto; `nil` quando o plano é a resposta final.
    var document: String?
}

/// O que tira todas as ferramentas do modelo no processo de um texto auxiliar.
struct ACPTextOnly: Sendable {
    var arguments: [String] = []
    var environment: [String: String] = [:]
}

/// O que muda entre as CLIs que falam o Agent Client Protocol (ACP).
struct ACPProvider: Sendable {
    /// Prefixo dos códigos de erro (`copilot-login`).
    let code: String
    /// Nome curto do agente nas mensagens.
    let name: String
    /// Nome da CLI nas mensagens de instalação e login.
    let cliName: String
    /// Argumentos que abrem o servidor ACP sobre stdin/stdout.
    let arguments: [String]
    var clientCapabilities: JSONValue = [:]
    /// Prefixo dos IDs de modelo no app; o restante é o ID da CLI.
    let modelPrefix: String
    /// Fornecedor dos modelos que não informam um no próprio nome.
    let vendor: String
    /// Nome da opção única quando a CLI não lista modelos.
    var defaultModelName = "Padrão da CLI"
    var permissions: ACPPermissions?
    let planning: ACPPlanning
    /// O objetivo do `/goal` dura só o turno, sem estado na sessão da CLI.
    var goalEndsWithTurn = false
    /// Comandos anunciados pela CLI que o app não oferece: os que mudam o que se escolhe no app e os
    /// agendamentos, que não sobrevivem ao fim do processo do turno.
    var hiddenCommands: Set<String> = []
    /// Variáveis extras do processo de um turno, para a CLI que recebe as permissões assim.
    var environment: (@Sendable (_ executable: String, _ workingDirectory: String, _ mode: PermissionMode, _ planning: Bool) async -> [String: String])?

    /// Como abrir a CLI sem nenhuma ferramenta, para os textos auxiliares; `nil` se ela não garante isso.
    var textOnly: ACPTextOnly?

    var providerID: ConnectorID { ConnectorID(String(modelPrefix.dropLast())) }
    /// Seleção que mantém o modelo configurado na própria CLI.
    var defaultModel: String { modelPrefix + "default" }
}

/// Turnos, aprovações e cancelamento via ACP sobre stdin/stdout, com um processo por turno.
actor ACPRuntime {
    typealias TransportFactory = @Sendable (_ executable: String, _ arguments: [String], _ workingDirectory: String,
                                                _ environment: [String: String]) throws -> any LineTransport
    typealias Events = AsyncThrowingStream<AgentEvent, Error>.Continuation

    private struct Turn {
        let client: JSONRPCClient
        var sessionRef: String?
        var cancelled = false
        /// Mensagem do agente em andamento, para separar as mensagens de um mesmo turno.
        var messageID: String?
        var hasText = false
        /// Em planejamento: pasta do projeto, que o agente não pode editar.
        var planningDirectory: String?
        /// Texto do agente depois da última ação.
        var reply = ""
        /// Última versão do arquivo de plano.
        var planDocument: String?
        var activity: ACPActivityTracker
        var usage = ACPUsage()
        /// Comandos anunciados antes de o turno ser aceito, por sessão.
        var announced: [String: [String]] = [:]
        var commands: [String]?
    }

    private struct Permission {
        let requestID: JSONValue
        /// Ação que pediu a permissão.
        let toolID: String?
        let options: [JSONValue]
    }

    private let provider: ACPProvider
    /// Custo acumulado de cada sessão da CLI no último turno, para obter o do turno seguinte.
    private var sessionCosts: [String: Double] = [:]
    private let transportFactory: TransportFactory
    private var revision = 0
    private var turns: [RunID: Turn] = [:]
    private var permissions: [RunID: [String: Permission]] = [:]
    private var forms: [RunID: [String: (requestID: JSONValue, form: ACPForm)]] = [:]
    /// Processos dos textos auxiliares em andamento.
    private var textClients: [UUID: JSONRPCClient] = [:]

    init(_ provider: ACPProvider, transportFactory: @escaping TransportFactory) {
        self.provider = provider
        self.transportFactory = transportFactory
    }

    // MARK: Turno

    nonisolated func startTurn(_ request: AgentTurnRequest,
                               locate: @escaping @Sendable () async -> String?) -> AsyncThrowingStream<AgentEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream<AgentEvent, Error>.makeStream()
        let runID = RunID(UUID().uuidString)
        let task = Task { await run(request, id: runID, locate: locate, events: continuation) }
        continuation.onTermination = { @Sendable [weak self] reason in
            guard case .cancelled = reason else { return }
            task.cancel()
            Task { await self?.cancelTurn(runID: runID) }
        }
        return stream
    }

    func cancelTurn(runID: RunID) async {
        guard var turn = turns[runID], !turn.cancelled else { return }
        turn.cancelled = true
        turns[runID] = turn
        // O protocolo exige resposta aos pedidos pendentes antes de o agente encerrar o turno.
        for pending in (permissions.removeValue(forKey: runID) ?? [:]).values {
            try? await turn.client.respond(to: pending.requestID, result: Self.cancelledOutcome)
        }
        for pending in (forms.removeValue(forKey: runID) ?? [:]).values {
            try? await turn.client.respond(to: pending.requestID, result: ACPForm.cancelled)
        }
        guard let sessionRef = turn.sessionRef else {
            await turn.client.close()
            return
        }
        try? await turn.client.notify("session/cancel", ["sessionId": .string(sessionRef)])
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            await self?.closeCancelledTurn(runID)
        }
    }

    func respond(to approval: ApprovalRequest, decision: ApprovalDecision) async {
        guard let turn = turns[approval.runID], !turn.cancelled,
              let pending = permissions[approval.runID]?.removeValue(forKey: approval.id) else { return }
        if decision == .decline, let tool = pending.toolID { turns[approval.runID]?.activity.decline(tool) }
        let kind = decision == .approve ? "allow_once" : "reject_once"
        let option = pending.options.first { $0["kind"]?.string == kind }?["optionId"]?.string
        let result: JSONValue = if let option {
            ["outcome": ["outcome": "selected", "optionId": .string(option)]]
        } else {
            Self.cancelledOutcome
        }
        try? await turn.client.respond(to: pending.requestID, result: result)
    }

    func respond(to question: QuestionRequest, response: QuestionResponse) async {
        guard let turn = turns[question.runID], !turn.cancelled,
              let pending = forms[question.runID]?.removeValue(forKey: question.id) else { return }
        try? await turn.client.respond(to: pending.requestID, result: pending.form.result(response))
    }

    /// Encerra os processos em andamento (desconexão ou troca de executável).
    func stopAll() async {
        revision += 1
        let activeTurns = turns
        turns = [:]
        permissions = [:]
        forms = [:]
        let activeTexts = textClients
        textClients = [:]
        for client in activeTurns.values.map(\.client) + activeTexts.values { await client.close() }
    }

    private func closeCancelledTurn(_ id: RunID) async {
        if let turn = turns[id], turn.cancelled { await turn.client.close() }
    }

    // MARK: Conexão

    /// Abre uma sessão vazia e devolve a versão e os modelos da CLI, sem chamar o modelo.
    func probe(_ path: String) async throws -> (version: String?, models: [ModelDescriptor]) {
        let expectedRevision = revision
        let cwd = FileManager.default.temporaryDirectory.path
        let client = try makeClient(path: path, cwd: cwd)
        do {
            let info = try await initialize(client)
            let session = try await client.request("session/new", ["cwd": .string(cwd), "mcpServers": []])
            guard let ref = session["sessionId"]?.string else { throw invalidSession }
            let models = try await catalog(session, ref: ref, client: client)
            await client.close()
            guard revision == expectedRevision else { throw CancellationError() }
            return (info["agentInfo"]?["version"]?.string, models)
        } catch {
            await client.close()
            throw error
        }
    }

    private func makeClient(path: String, cwd: String, mode: PermissionMode = .supervised,
                            environment: [String: String] = [:]) throws -> JSONRPCClient {
        JSONRPCClient(transport: try transportFactory(path, provider.arguments + (provider.permissions?.arguments[mode] ?? []),
                                                      cwd, environment))
    }

    private func initialize(_ client: JSONRPCClient) async throws -> JSONValue {
        await client.start()
        var capabilities: [String: JSONValue] = [:]
        if case .object(let own) = provider.clientCapabilities { capabilities = own }
        // Sem isto, as CLIs não oferecem ao modelo a ferramenta de perguntas.
        capabilities["elicitation"] = ["form": [:]]
        let response = try await client.request("initialize", [
            "protocolVersion": 1, "clientCapabilities": .object(capabilities),
        ])
        guard response["protocolVersion"]?.number == 1 else {
            throw NormalizedError(code: "\(provider.code)-acp-version",
                                  message: "A versão do protocolo ACP do \(provider.name) é incompatível.",
                                  recovery: "Atualize o \(provider.cliName).")
        }
        return response
    }

    // MARK: Modelo, esforço e permissão

    private static func option(_ category: String, in session: JSONValue) -> JSONValue? {
        session["configOptions"]?.array?.first { $0["category"]?.string == category }
    }

    /// Valores da opção; a CLI pode entregá-los em grupos.
    private static func choices(_ option: JSONValue?) -> [JSONValue] {
        (option?["options"]?.array ?? []).flatMap { $0["options"]?.array ?? [$0] }
    }

    private static func values(_ option: JSONValue?) -> [String] { choices(option).compactMap { $0["value"]?.string } }

    private static func set(_ option: JSONValue, to value: String, ref: String, client: JSONRPCClient) async throws -> JSONValue {
        try await client.request("session/set_config_option", [
            "sessionId": .string(ref), "configId": option["id"] ?? .null, "value": .string(value),
        ])
    }

    /// Modelos da conta. Os esforços mudam conforme o modelo, então cada um é selecionado na sessão vazia.
    private func catalog(_ session: JSONValue, ref: String, client: JSONRPCClient) async throws -> [ModelDescriptor] {
        let config = Self.option("model", in: session)
        let legacy = session["models"]
        let current = config?["currentValue"]?.string ?? legacy?["currentModelId"]?.string
        let choices = config == nil ? legacy?["availableModels"]?.array ?? [] : Self.choices(config)
        var seen: Set<String> = []
        var models: [ModelDescriptor] = []
        for choice in choices {
            guard let id = choice["value"]?.string ?? choice["modelId"]?.string, seen.insert(id).inserted else { continue }
            var state: JSONValue = id == current ? session : [:]
            if id != current, let config {
                do {
                    state = try await Self.set(config, to: id, ref: ref, client: client)
                } catch let error as JSONRPCError where error != .closed && error != .timeout {
                    // A conta pode listar um modelo que ainda não liberou: ele fica sem opções de esforço.
                }
            }
            let effort = Self.option("thought_level", in: state)
            // O OpenCode junta o fornecedor ao nome: "OpenRouter / Modelo".
            let name = choice["name"]?.string ?? id
            let split = name.range(of: " / ")
            let house = split.map { String(name[..<$0.lowerBound]) }
            models.append(ModelDescriptor(
                id: provider.modelPrefix + id, providerID: provider.providerID,
                displayName: split.map { String(name[$0.upperBound...]) } ?? name, vendor: house ?? provider.vendor,
                detail: choice["description"]?.string ?? house, efforts: Self.values(effort),
                defaultEffort: effort?["currentValue"]?.string, speeds: [], isDefault: id == current))
        }
        return models.isEmpty ? [ModelDescriptor(id: provider.defaultModel, providerID: provider.providerID,
                                                 displayName: provider.defaultModelName, vendor: provider.vendor, efforts: [],
                                                 defaultEffort: nil, speeds: [], isDefault: true)] : models
    }

    /// Leva o modelo e o esforço à sessão, só no que difere. O modelo vem antes: ele define os esforços aceitos.
    private func select(_ selection: AgentSelection, session: JSONValue, ref: String, client: JSONRPCClient) async throws -> JSONValue {
        var state = session
        let id = selection.modelID
        if !id.isEmpty, id != provider.defaultModel {
            let model = id.hasPrefix(provider.modelPrefix) ? String(id.dropFirst(provider.modelPrefix.count)) : id
            if let option = Self.option("model", in: state) {
                if option["currentValue"]?.string != model { state = try await Self.set(option, to: model, ref: ref, client: client) }
            } else if state["models"]?["currentModelId"]?.string != model {
                _ = try await client.request("session/set_model", ["sessionId": .string(ref), "modelId": .string(model)])
            }
        }

        if let effort = selection.effort, let option = Self.option("thought_level", in: state),
           option["currentValue"]?.string != effort, Self.values(option).contains(effort) {
            state = try await Self.set(option, to: effort, ref: ref, client: client)
        }
        return state
    }

    /// Leva a seleção e o modo de permissão do app à sessão.
    private func configure(_ request: AgentTurnRequest, session: JSONValue, ref: String, client: JSONRPCClient) async throws {
        var state = try await select(request.selection, session: session, ref: ref, client: client)
        if request.isPlanning {
            // Quando a permissão tem opção própria, ela volta a pedir aprovação antes de planejar.
            if provider.permissions?.category != provider.planning.category {
                state = try await setPermission(.supervised, state: state, ref: ref, client: client)
            }
            try await setMode(provider.planning.value, state: state, ref: ref, client: client)
            return
        }
        if let normal = provider.planning.normal,
           Self.option(provider.planning.category, in: state)?["currentValue"]?.string == provider.planning.value {
            state = try await setMode(normal, state: state, ref: ref, client: client)
        }
        _ = try await setPermission(request.permissionMode, state: state, ref: ref, client: client)
    }

    /// Entra no planejamento ou sai dele. Sem a confirmação da CLI, o turno não segue.
    @discardableResult
    private func setMode(_ value: String, state: JSONValue, ref: String, client: JSONRPCClient) async throws -> JSONValue {
        guard let option = Self.option(provider.planning.category, in: state) else { throw unavailablePlanning }
        guard option["currentValue"]?.string != value else { return state }
        guard Self.values(option).contains(value) else { throw unavailablePlanning }
        let state = try await Self.set(option, to: value, ref: ref, client: client)
        guard Self.option(provider.planning.category, in: state)?["currentValue"]?.string == value else { throw unavailablePlanning }
        return state
    }

    private func setPermission(_ mode: PermissionMode, state: JSONValue, ref: String, client: JSONRPCClient) async throws -> JSONValue {
        guard let permissions = provider.permissions else { return state }
        guard let option = Self.option(permissions.category, in: state) else {
            // Sem a opção, a CLI fica no padrão dela, que pede aprovação.
            guard mode == .supervised else { throw unavailablePermission(mode) }
            return state
        }
        guard let value = permissions.values[mode] else { throw unavailablePermission(mode) }
        guard option["currentValue"]?.string != value else { return state }
        guard Self.values(option).contains(value) else { throw unavailablePermission(mode) }
        let state = try await Self.set(option, to: value, ref: ref, client: client)
        // A CLI pode aceitar o pedido e manter outro modo: não seguir com uma permissão diferente da exibida.
        guard Self.option(permissions.category, in: state)?["currentValue"]?.string == value else { throw unavailablePermission(mode) }
        return state
    }

    private var unavailablePlanning: NormalizedError {
        NormalizedError(code: "\(provider.code)-plan",
                        message: "O \(provider.name) não aceitou a troca do modo de planejamento.",
                        recovery: "Atualize o \(provider.cliName) e tente de novo.")
    }

    private func unavailablePermission(_ mode: PermissionMode) -> NormalizedError {
        NormalizedError(code: "\(provider.code)-permission",
                        message: "O \(provider.name) não aceitou o modo de permissão \(mode.label).",
                        recovery: "Escolha outro modo ou confira as políticas da sua organização.")
    }

    // MARK: Textos auxiliares

    /// Pedido único, sem ferramentas, numa pasta vazia: nada do projeto entra além do próprio texto.
    func generateText(_ request: TextGenerationRequest, path: String?, timeout: TimeInterval = 120) async throws -> String {
        guard let mode = provider.textOnly else {
            throw NormalizedError(code: "generation-unsupported", message: "O \(provider.name) não gera textos auxiliares.")
        }
        guard let path else { throw missingTool }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("workstation-texto-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let id = UUID()
        do {
            let client = JSONRPCClient(transport: try transportFactory(path, provider.arguments + mode.arguments, folder.path, mode.environment))
            textClients[id] = client
            defer { textClients[id] = nil }
            return try await withTaskCancellationHandler {
                do {
                    let text = try await text(request, cwd: folder.path, client: client, timeout: timeout)
                    await client.close()
                    return text
                } catch {
                    await client.close()
                    throw error
                }
            } onCancel: {
                Task { await client.close() }
            }
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw normalize(error)
        }
    }

    private func text(_ request: TextGenerationRequest, cwd: String, client: JSONRPCClient, timeout: TimeInterval) async throws -> String {
        let info = try await initialize(client)
        let session = try await client.request("session/new", ["cwd": .string(cwd), "mcpServers": []])
        guard let ref = session["sessionId"]?.string else { throw invalidSession }
        _ = try await select(request.selection, session: session, ref: ref, client: client)
        let messages = await client.messages()
        let reader = Task { await Self.collectText(messages, client: client) }
        let response: JSONValue
        do {
            response = try await client.request("session/prompt", [
                "sessionId": .string(ref), "prompt": [["type": "text", "text": .string(request.prompt)]],
            ], timeout: timeout)
        } catch {
            reader.cancel()
            throw error
        }
        // O texto chega antes da resposta, no mesmo fluxo; fechar a CLI encerra a leitura.
        if info["agentCapabilities"]?["sessionCapabilities"]?["delete"] != nil {
            _ = try? await client.request("session/delete", ["sessionId": .string(ref)], timeout: 5)
        }
        await client.close()
        let text = await reader.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard response["stopReason"]?.string == "end_turn", !text.isEmpty else {
            throw NormalizedError(code: "\(provider.code)-generation", message: "O \(provider.name) não devolveu texto.")
        }
        return text
    }

    /// Só o texto da resposta. Qualquer pedido da CLI, como o de permissão, é recusado.
    private static func collectText(_ messages: AsyncStream<ServerMessage>, client: JSONRPCClient) async -> String {
        var text = ""
        for await message in messages {
            switch message {
            case let .notification("session/update", params) where params["update"]?["sessionUpdate"]?.string == "agent_message_chunk":
                text += params["update"]?["content"]?["text"]?.string ?? ""
            case let .request(id, "session/request_permission", _):
                try? await client.respond(to: id, result: cancelledOutcome)
            case let .request(id, _, _):
                try? await client.respond(to: id, error: JSONRPCError(code: -32601, message: "Método não suportado."))
            default: break
            }
        }
        return text
    }

    // MARK: Execução

    private func run(_ request: AgentTurnRequest, id: RunID, locate: @Sendable () async -> String?, events: Events) async {
        defer {
            turns[id] = nil
            permissions[id] = nil
            forms[id] = nil
            events.finish()
        }
        if provider.goalEndsWithTurn, request.command == .goal(.clear) {
            events.yield(.accepted(runID: id, providerSessionRef: request.providerSessionRef))
            events.yield(.goalUpdated(nil))
            events.yield(.completed)
            return
        }
        let expectedRevision = revision
        do {
            guard let path = await locate() else { throw missingTool }
            try Task.checkCancellation()
            guard revision == expectedRevision else { throw CancellationError() }
            let cwd = request.workingDirectory ?? FileManager.default.homeDirectoryForCurrentUser.path
            // Planejar não herda um modo que edita ou dispensa aprovação.
            let mode = request.isPlanning ? .supervised : request.permissionMode
            let environment = await provider.environment?(path, cwd, mode, request.isPlanning) ?? [:]
            try Task.checkCancellation()
            guard revision == expectedRevision else { throw CancellationError() }
            let client = try makeClient(path: path, cwd: cwd, mode: mode, environment: environment)
            turns[id] = Turn(client: client, planningDirectory: request.isPlanning ? cwd : nil, activity: ACPActivityTracker(runID: id, workingDirectory: cwd))
            do {
                // Os comandos podem chegar antes de o turno ser aceito, enquanto a sessão é configurada.
                let announcements = await client.messages()
                let commandReader = Task { for await message in announcements { noteCommands(message, runID: id, events: events) } }
                defer { commandReader.cancel() }
                let info = try await initialize(client)
                var params: [String: JSONValue] = ["cwd": .string(cwd), "mcpServers": []]
                let session: JSONValue
                let ref: String
                if let savedRef = request.providerSessionRef {
                    guard info["agentCapabilities"]?["loadSession"]?.bool == true else { throw invalidSession }
                    ref = savedRef
                    params["sessionId"] = .string(ref)
                    session = try await client.request("session/load", .object(params))
                } else if let source = request.forkFromRef {
                    guard info["agentCapabilities"]?["sessionCapabilities"]?["fork"] != nil else { throw unsupportedFork }
                    params["sessionId"] = .string(source)
                    session = try await client.request("session/fork", .object(params))
                    guard let newRef = session["sessionId"]?.string else { throw invalidSession }
                    ref = newRef
                } else {
                    session = try await client.request("session/new", .object(params))
                    guard let newRef = session["sessionId"]?.string else { throw invalidSession }
                    ref = newRef
                    sessionCosts[ref] = 0
                }
                try await configure(request, session: session, ref: ref, client: client)
                // A inscrição vem depois do `session/load`, que repete o histórico antes de responder.
                let messages = await client.messages()
                try Task.checkCancellation()
                guard var turn = turns[id], !turn.cancelled else { throw CancellationError() }
                turn.sessionRef = ref
                turns[id] = turn
                events.yield(.accepted(runID: id, providerSessionRef: ref))
                if let names = turn.announced[ref] { publishCommands(names, runID: id, events: events) }

                let reader = Task {
                    for await message in messages { await handle(message, runID: id, events: events) }
                }
                let prompt = Self.prompt(request)
                let result: Result<JSONValue, any Error>
                do {
                    result = .success(try await client.request("session/prompt", ["sessionId": .string(ref), "prompt": prompt], timeout: 3600))
                } catch {
                    result = .failure(error)
                }
                await client.close()
                await reader.value
                await commandReader.value
                for event in turns[id]?.activity.closeThought() ?? [] { events.yield(event) }
                if case .success(let response) = result {
                    if let usage = turns[id]?.usage.finish(response, previousCost: sessionCosts[ref]) { events.yield(.usageUpdated(usage)) }
                    if let cost = turns[id]?.usage.sessionCost { sessionCosts[ref] = cost }
                }
                if provider.goalEndsWithTurn, case .goal? = request.command { events.yield(.goalUpdated(nil)) }
                if turns[id]?.cancelled == true || Task.isCancelled || revision != expectedRevision {
                    events.yield(.cancelled)
                } else {
                    switch try result.get()["stopReason"]?.string {
                    case "end_turn":
                        if request.isPlanning, request.command == nil, let plan = proposal(id) { events.yield(.planProposed(plan)) }
                        events.yield(.completed)
                    case "cancelled": events.yield(.cancelled)
                    case let reason:
                        events.yield(.failed(NormalizedError(code: "\(provider.code)-stop",
                            message: "O \(provider.name) encerrou a resposta (\(reason ?? "motivo desconhecido")).")))
                    }
                }
            } catch {
                await client.close()
                throw error
            }
        } catch {
            let cancelled = Task.isCancelled || turns[id]?.cancelled == true || revision != expectedRevision || error is CancellationError
            events.yield(cancelled ? .cancelled : .failed(normalize(error)))
        }
    }

    // MARK: Mensagens da CLI

    private func handle(_ message: ServerMessage, runID: RunID, events: Events) async {
        guard let turn = turns[runID], !turn.cancelled else { return }
        switch message {
        case let .notification("session/update", params):
            guard params["sessionId"]?.string == turn.sessionRef, let update = params["update"] else { return }
            handleUpdate(update, runID: runID, events: events)
        case let .request(id, "session/request_permission", params):
            let options = params["options"]?.array ?? []
            guard params["sessionId"]?.string == turn.sessionRef,
                  options.contains(where: { $0["kind"]?.string == "allow_once" }) else {
                try? await turn.client.respond(to: id, result: Self.cancelledOutcome)
                return
            }
            let tool = params["toolCall"]
            if let directory = turn.planningDirectory, editsProject(tool, activity: turn.activity, directory: directory) {
                if let toolID = tool?["toolCallId"]?.string { turns[runID]?.activity.decline(toolID) }
                let reject = options.first { $0["kind"]?.string == "reject_once" }?["optionId"]
                try? await turn.client.respond(to: id, result: reject.map { ["outcome": ["outcome": "selected", "optionId": $0]] } ?? Self.cancelledOutcome)
                return
            }
            let approval = ApprovalRequest(id: UUID().uuidString, runID: runID,
                                           summary: tool?["title"]?.string ?? "Permitir ferramenta do \(provider.name)?",
                                           detail: Self.approvalDetail(tool).map(DiagnosticRedactor.redact),
                                           allowsSessionApproval: false)
            permissions[runID, default: [:]][approval.id] = Permission(requestID: id, toolID: tool?["toolCallId"]?.string, options: options)
            events.yield(.approvalRequested(approval))
        case let .request(id, "elicitation/create", params):
            guard params["mode"]?.string ?? "form" == "form" else {
                try? await turn.client.respond(to: id, error: JSONRPCError(code: -32602, message: "Só formulários são aceitos."))
                return
            }
            let key = UUID().uuidString
            guard params["sessionId"]?.string == turn.sessionRef, let form = ACPForm(params, id: key, runID: runID) else {
                try? await turn.client.respond(to: id, result: ACPForm.cancelled)
                return
            }
            forms[runID, default: [:]][key] = (id, form)
            events.yield(.questionRequested(form.request))
        case let .request(id, _, _):
            try? await turn.client.respond(to: id, error: JSONRPCError(code: -32601, message: "Método não suportado."))
        default: break
        }
    }

    /// Edição pedida durante o planejamento; só o arquivo de plano da própria CLI fica de fora.
    private func editsProject(_ tool: JSONValue?, activity: ACPActivityTracker, directory: String) -> Bool {
        // O pedido pode trazer só o que mudou desde o último aviso da ação.
        let known = tool.map { activity.known($0) }
        guard ["edit", "delete", "move"].contains(known?["kind"]?.string ?? "") else { return false }
        let paths = Self.paths(known)
        return paths.isEmpty || !paths.allSatisfy { isPlanDocument($0, directory: directory) }
    }

    private static func paths(_ tool: JSONValue?) -> [String] {
        ((tool?["content"]?.array ?? []) + (tool?["locations"]?.array ?? [])).compactMap { $0["path"]?.string }
    }

    private func isPlanDocument(_ path: String, directory: String) -> Bool {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        return path.hasPrefix("/") && url.lastPathComponent == provider.planning.document
            && !url.path.hasPrefix(URL(fileURLWithPath: directory).standardizedFileURL.path + "/")
    }

    /// Plano do turno; `nil` quando o agente só respondeu, sem propor um.
    private func proposal(_ id: RunID) -> String? {
        let text = provider.planning.document == nil ? turns[id]?.reply : turns[id]?.planDocument
        return text.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    private func noteCommands(_ message: ServerMessage, runID: RunID, events: Events) {
        guard case let .notification("session/update", params) = message, let session = params["sessionId"]?.string,
              params["update"]?["sessionUpdate"]?.string == "available_commands_update",
              let list = params["update"]?["availableCommands"]?.array else { return }
        let names = list.compactMap { $0["name"]?.string }.filter { !provider.hiddenCommands.contains($0) }
        guard let ref = turns[runID]?.sessionRef else {
            turns[runID]?.announced[session] = names
            return
        }
        if session == ref { publishCommands(names, runID: runID, events: events) }
    }

    private func publishCommands(_ names: [String], runID: RunID, events: Events) {
        guard turns[runID] != nil, turns[runID]?.commands != names else { return }
        turns[runID]?.commands = names
        events.yield(.sessionInfo(RuntimeSessionInfo(commands: names)))
    }

    private func handleUpdate(_ update: JSONValue, runID: RunID, events: Events) {
        guard var turn = turns[runID] else { return }
        var output: [AgentEvent]
        switch update["sessionUpdate"]?.string {
        case "agent_message_chunk":
            guard update["content"]?["type"]?.string == "text", let text = update["content"]?["text"]?.string else { return }
            output = turn.activity.closeThought()
            // Uma ação ou raciocínio no meio já separa as mensagens na conversa.
            if !output.isEmpty { turn.hasText = false }
            let messageID = update["messageId"]?.string
            if turn.hasText, messageID != turn.messageID { output.append(.textDelta("\n\n")) }
            turn.messageID = messageID
            turn.hasText = true
            output.append(.textDelta(text))
        case "agent_thought_chunk":
            guard let text = update["content"]?["text"]?.string, !text.isEmpty else { return }
            output = turn.activity.thought(text)
        case "tool_call", "tool_call_update":
            output = turn.activity.closeThought() + turn.activity.tool(update)
            if let directory = turn.planningDirectory, update["status"]?.string == "completed",
               let diff = update["content"]?.array?.last(where: { isPlanDocument($0["path"]?.string ?? "", directory: directory) }),
               let text = diff["newText"]?.string {
                turn.planDocument = text
            }
        case "usage_update":
            output = turn.usage.update(update).map { [.usageUpdated($0)] } ?? []
        case "plan":
            output = turn.activity.closeThought() + [turn.activity.plan(update)]
        default:
            return
        }
        if output.contains(where: { if case .activityStarted = $0 { true } else { false } }) { turn.hasText = false }
        for event in output {
            if turn.planningDirectory != nil {
                if case .textDelta(let text) = event { turn.reply += text }
                if case .activityStarted = event { turn.reply = "" }
            }
            events.yield(event)
        }
        turns[runID] = turn
    }

    /// Comando ou arquivo do pedido; cada CLI nomeia os argumentos do seu jeito.
    private static func approvalDetail(_ tool: JSONValue?) -> String? {
        let input = tool?["rawInput"]
        return ["command", "CommandLine", "path", "Path", "filePath"].lazy.compactMap { input?[$0]?.string }.first
            ?? tool?["locations"]?.array?.first?["path"]?.string
    }

    /// Um comando nativo vai sozinho; a mensagem comum leva o texto e as imagens.
    private static func prompt(_ request: AgentTurnRequest) -> JSONValue {
        if let command = request.command { return [["type": "text", "text": .string(command.slashText)]] }
        var text = promptText(request)
        var images: [JSONValue] = []
        for image in request.attachments where image.kind == .image {
            guard let path = image.path, let type = image.mediaType, let data = FileManager.default.contents(atPath: path) else {
                text += "\n\n(Aviso do app: não foi possível ler a imagem \(image.name); ela não foi enviada.)"
                continue
            }
            images.append(["type": "image", "mimeType": .string(type), "data": .string(data.base64EncodedString())])
        }
        return .array([["type": "text", "text": .string(text)]] + images)
    }

    private static func promptText(_ request: AgentTurnRequest) -> String {
        let context = request.context.filter(\.isAvailable)
        var text = AttachmentPolicy.render(request.attachments, into: ContextRendering.append(context, to: request.text))
        let files = context.filter { $0.kind == .file }.compactMap(\.externalID)
        if !files.isEmpty {
            text += "\n\nArquivos anexados pelo usuário:\n" + files.map { "- \($0)" }.joined(separator: "\n")
        }
        return text
    }

    private static let cancelledOutcome: JSONValue = ["outcome": ["outcome": "cancelled"]]

    // MARK: Erros

    static func requiresLogin(_ error: JSONRPCError) -> Bool {
        error.code == -32000 && error.message.localizedCaseInsensitiveContains("authentication required")
    }

    nonisolated func normalize(_ error: any Error) -> NormalizedError {
        if let normalized = error as? NormalizedError { return normalized }
        if let rpc = error as? JSONRPCError {
            if Self.requiresLogin(rpc) {
                return NormalizedError(code: "\(provider.code)-login", message: "O \(provider.cliName) precisa de login.",
                                       recovery: "Use Conectar em Configurações.")
            }
            return NormalizedError(code: "\(provider.code)-\(rpc.code)", message: DiagnosticRedactor.redact(rpc.message),
                                   recovery: "Teste a conexão em Configurações.")
        }
        return NormalizedError(code: "\(provider.code)-error", message: DiagnosticRedactor.redact(error.localizedDescription),
                               recovery: "Confira a instalação do \(provider.cliName).")
    }

    nonisolated var missingTool: NormalizedError {
        NormalizedError(code: "\(provider.code)-missing", message: "\(provider.cliName) não encontrado.",
                        recovery: "Confira o caminho do executável em Configurações.")
    }

    private nonisolated var unsupportedFork: NormalizedError {
        NormalizedError(code: "\(provider.code)-fork", message: "O \(provider.cliName) instalado não copia sessões.",
                        recovery: "Atualize a CLI ou comece uma sessão nova com /clear.")
    }

    private nonisolated var invalidSession: NormalizedError {
        NormalizedError(code: "\(provider.code)-session", message: "O \(provider.name) não conseguiu abrir a sessão.")
    }
}
