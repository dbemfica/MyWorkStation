import Foundation
import Domain
import Application

/// Agente simulado para desenvolvimento e prévias. Sempre identificado como "Simulado";
/// respostas determinísticas, nunca confundidas com respostas reais.
public final class SimulatedAgentConnector: WorkstationConnector, AgentRuntimePort, @unchecked Sendable {
    public let descriptor = ConnectorDescriptor(
        id: ConnectorID("simulated-agent"), displayName: "Agente simulado", kind: .agent,
        summary: .verbatim("Runtime fictício para testar sessões, streaming e cancelamento sem contas."),
        navigation: .none, declaredCapabilities: [.agentRuntime], isSimulated: true)
    public var providerID: ConnectorID { descriptor.id }
    public var runtimeCapabilities: AgentRuntimeCapabilities {
        AgentRuntimeCapabilities(activity: true, tokenUsage: true, plan: true, steer: true, queue: true, commands: true,
                                 rewind: true, compact: true, goal: true, imageAttachments: true, promptSuggestion: true,
                                 permissionModes: [.acceptEdits, .auto, .fullAccess], fork: true,
                                 goalPause: true, skillMention: .dollar, textGeneration: true, planMode: true)
    }

    /// Textos auxiliares determinísticos, sem serviço nenhum.
    public func generateText(_ request: TextGenerationRequest) async throws -> String {
        let prompt = request.prompt
        if prompt.contains("mensagem de commit") { return "Ajusta o exemplo simulado\n\nMudança gerada pelo agente simulado." }
        if prompt.contains("pull request") { return "Título: Mudanças simuladas\n\nDescrição gerada pelo agente simulado." }
        if prompt.contains("nome curto de branch") { return "mudanca-simulada" }
        return "Sessão simulada"
    }
    private let lock = NSLock()
    private var connected = true
    private var steers: [RunID: [String]] = [:]
    private var goals: [String: SessionGoal] = [:]
    private var suggestions: [SessionID: String] = [:]

    public func promptSuggestion(sessionID: SessionID) async -> String? {
        lock.withLock { suggestions.removeValue(forKey: sessionID) }
    }
    private var tasks: [RunID: Task<Void, Never>] = [:]
    private var approvals: [String: CheckedContinuation<ApprovalDecision, Never>] = [:]
    private var questions: [RunID: CheckedContinuation<QuestionResponse, Never>] = [:]

    public init() {}

    public func checkPrerequisites() async -> ConnectionState { await currentState() }
    public func currentState() async -> ConnectionState {
        lock.withLock { connected } ? .ready(ConnectionDetails(account: "Simulado", toolVersion: "1.0")) : .disconnected
    }
    public func connect() async -> ConnectionState { lock.withLock { connected = true }; return await currentState() }
    public func testConnection() async -> ConnectionState { await currentState() }
    public func disconnect() async -> ConnectionState { lock.withLock { connected = false }; return .disconnected }
    public func capabilities() async -> [Capability: CapabilityStatus] { [.agentRuntime: .available] }

    public func availableModels() async throws -> [ModelDescriptor] {
        [
            ModelDescriptor(id: "sim-rapido", providerID: providerID, displayName: "Simulado rápido", vendor: "Simulado",
                            detail: "Respostas curtas", efforts: [], defaultEffort: nil, speeds: [], isDefault: true),
            ModelDescriptor(id: "sim-raciocinio", providerID: providerID, displayName: "Simulado com raciocínio", vendor: "Simulado",
                            detail: "Pede aprovação ao mencionar \"aprovar\"", efforts: ["low", "medium", "high"],
                            defaultEffort: "medium", speeds: ["standard", "fast"]),
        ]
    }

    /// Especificação fictícia com as seções pedidas no refinamento; “incompleta” no pedido deixa uma pendência.
    static func specification(for text: String) -> String {
        let typed = text.components(separatedBy: "\n\n")[0]
        return SpecificationSection.allCases.enumerated().map { index, section in
            let content = switch section {
            case .goal: "Atender ao pedido simulado: \(typed.prefix(80))"
            case .functional: "- RF-001: alterar o projeto fictício (origem: card)"
            case .acceptance: "- CA-01: o resultado fictício aparece (RF-001)"
            case .blocking: typed.localizedCaseInsensitiveContains("incompleta") ? "- Qual resultado simulado usar?" : "Nenhuma"
            default: "Conteúdo simulado."
            }
            return "## \(index + 1). \(section.title)\n\n\(content)"
        }.joined(separator: "\n\n")
    }

    public func startTurn(_ request: AgentTurnRequest) -> AsyncThrowingStream<AgentEvent, Error> {
        let runID = RunID(UUID().uuidString)
        let (stream, continuation) = AsyncThrowingStream<AgentEvent, Error>.makeStream()
        let task = Task { [weak self] in
            let forkSource = request.providerSessionRef == nil ? request.forkFromRef : nil
            let ref = request.providerSessionRef ?? (forkSource != nil ? "sim-fork-\(UUID().uuidString)" : "sim-\(request.sessionID)")
            continuation.yield(.accepted(runID: runID, providerSessionRef: ref))
            continuation.yield(.sessionInfo(RuntimeSessionInfo(model: request.selection.modelID, workingDirectory: request.workingDirectory,
                                                               permissionDescription: request.permissionMode == .supervised ? "Simulado" : "Simulado · \(request.permissionMode.label)",
                                                               cliVersion: "1.0")))
            continuation.yield(.sessionInfo(RuntimeSessionInfo(commands: ["revisar-simulado"], skills: ["revisar-simulado"])))
            if let command = request.command {
                self?.runCommand(command, ref: ref, continuation: continuation)
                return
            }
            if let forkSource { continuation.yield(.textDelta("(continuação de \(forkSource)) ")) }
            // Planejar não executa nada.
            let runs = !request.isPlanning
            if runs, ["comando", "rodar"].contains(where: request.text.localizedCaseInsensitiveContains) {
                let commandID = "sim-cmd-\(runID.rawValue)"
                continuation.yield(.planUpdated(AgentPlan(steps: [.init(text: "Rodar o comando simulado", status: .inProgress),
                                                                  .init(text: "Responder", status: .pending)])))
                continuation.yield(.activityStarted(ActivityItem(id: commandID, runID: runID, kind: .command, title: "echo ok",
                                                                 input: request.workingDirectory ?? "Pasta simulada")))
                try? await Task.sleep(for: .milliseconds(120))
                continuation.yield(.activityUpdated(ActivityUpdate(id: commandID, outputDelta: "ok\n")))
                continuation.yield(.activityCompleted(ActivityUpdate(id: commandID, output: "ok\n", exitCode: 0, state: .completed)))
                continuation.yield(.planUpdated(AgentPlan(steps: [.init(text: "Rodar o comando simulado", status: .completed),
                                                                  .init(text: "Responder", status: .completed)])))
            }
            if runs, request.text.localizedCaseInsensitiveContains("aprovar"), let self {
                let approval = ApprovalRequest(id: UUID().uuidString, runID: runID,
                                               summary: "Executar comando simulado `echo ok`", detail: "Nada é executado de verdade.")
                continuation.yield(.approvalRequested(approval))
                let decision = await withCheckedContinuation { c in self.lock.withLock { self.approvals[approval.id] = c } }
                if decision == .decline {
                    continuation.yield(.messageCompleted("Resposta simulada: comando recusado."))
                    continuation.yield(.completed)
                    continuation.finish()
                    return
                }
            }
            // As instruções do refinamento falam em perguntar: só vale o que o usuário escreveu.
            let typed = request.refusesEdits ? request.text.components(separatedBy: "\n\n")[0] : request.text
            if typed.localizedCaseInsensitiveContains("perguntar"), let self {
                let question = QuestionRequest(id: UUID().uuidString, runID: runID, questions: [
                    UserQuestion(id: "banco", header: "Banco", text: "Qual banco simulado usar?", options: [
                        .init(id: "sqlite", label: "SQLite", detail: "Arquivo local, sem servidor."),
                        .init(id: "postgres", label: "Postgres", detail: "Servidor próprio."),
                    ], textFormat: .text),
                ], acceptsReply: true)
                let response = await withCheckedContinuation { c in
                    self.lock.withLock { self.questions[runID] = c }
                    continuation.yield(.questionRequested(question))
                }
                if !Task.isCancelled { continuation.yield(.messageCompleted("Resposta simulada: \(question.record(of: response)).")) }
            }
            if request.refusesEdits, !Task.isCancelled {
                continuation.yield(.planProposed(Self.specification(for: request.text)))
                continuation.yield(.completed)
                continuation.finish()
                return
            }
            if request.isPlanning, !Task.isCancelled {
                continuation.yield(.planProposed("## Plano simulado\n\n1. Analisar: \(request.text.prefix(80))\n2. Alterar o projeto fictício\n3. Conferir o resultado"))
                continuation.yield(.completed)
                continuation.finish()
                return
            }
            let words = "Resposta simulada para \"\(request.text.prefix(80))\". Nenhum serviço real foi consultado.".split(separator: " ")
            for word in words {
                try? await Task.sleep(for: .milliseconds(request.text.localizedCaseInsensitiveContains("devagar") ? 800 : 60))
                if Task.isCancelled {
                    continuation.yield(.cancelled)
                    continuation.finish()
                    return
                }
                continuation.yield(.textDelta(String(word) + " "))
                if let self, let steered = self.lock.withLock({ self.steers.removeValue(forKey: runID) }) {
                    for text in steered { continuation.yield(.textDelta("(orientação recebida: \(text)) ")) }
                }
            }
            let input = 1200 + request.text.count * 4
            continuation.yield(.usageUpdated(TokenUsage(inputTokens: input, cachedInputTokens: 800, outputTokens: words.count * 2,
                                                        contextTokens: input + 800 + words.count * 2, contextWindow: 200_000)))
            continuation.yield(.checkpoint("sim-ponto-\(runID.rawValue)"))
            if request.promptSuggestions, let self { self.lock.withLock { self.suggestions[request.sessionID] = "Explique o que mudou" } }
            continuation.yield(.completed)
            continuation.finish()
        }
        lock.withLock { tasks[runID] = task }
        return stream
    }

    /// Compactar e `/goal` simulados: nada é executado de verdade.
    private func runCommand(_ command: AgentCommand, ref: String, continuation: AsyncThrowingStream<AgentEvent, Error>.Continuation) {
        switch command {
        case .compact:
            continuation.yield(.providerNotice(ProviderNotice(level: .info, text: .verbatim("Contexto compactado."))))
            continuation.yield(.usageUpdated(TokenUsage(contextTokens: 2_000, contextWindow: 200_000)))
        case .goal(let goal):
            let current = lock.withLock { goals[ref] }
            var next: SessionGoal?
            switch goal {
            case .set(let objective):
                continuation.yield(.goalUpdated(SessionGoal(objective: objective, status: .active)))
                continuation.yield(.messageCompleted("Objetivo simulado cumprido: \(objective)."))
                next = SessionGoal(objective: objective, status: .complete)
            case .pause: next = current.map { SessionGoal(objective: $0.objective, status: .paused) }
            case .resume: next = current.map { SessionGoal(objective: $0.objective, status: .active) }
            case .clear: next = nil
            case .show: next = current
            }
            lock.withLock { goals[ref] = next }
            continuation.yield(.goalUpdated(next))
        }
        continuation.yield(.completed)
        continuation.finish()
    }

    public func steer(runID: RunID, request: AgentTurnRequest) async throws {
        guard lock.withLock({ tasks[runID] != nil }) else {
            throw NormalizedError(code: "sim-steer", message: "O turno simulado já terminou.")
        }
        lock.withLock { steers[runID, default: []].append(request.text) }
    }

    public func cancelTurn(runID: RunID) async {
        let task = lock.withLock { tasks.removeValue(forKey: runID) }
        task?.cancel()
        lock.withLock { questions.removeValue(forKey: runID) }?.resume(returning: .dismissed)
    }

    public func respond(to question: QuestionRequest, response: QuestionResponse) async {
        lock.withLock { questions.removeValue(forKey: question.runID) }?.resume(returning: response)
    }

    public func respond(to approval: ApprovalRequest, decision: ApprovalDecision) async {
        let c = lock.withLock { approvals.removeValue(forKey: approval.id) }
        c?.resume(returning: decision)
    }
}

/// Serviço simulado com várias contribuições no trilho, para validar o contrato sem contas.
public final class SimulatedServiceConnector: WorkstationConnector, @unchecked Sendable {
    public let descriptor = ConnectorDescriptor(
        id: ConnectorID("simulated-service"), displayName: "Serviço simulado",
        summary: .verbatim("Contribui com duas entradas fictícias no trilho para validar navegação, desconexão e estados."),
        navigation: .contributions([
            RailContribution(id: "simulated.board", title: .verbatim("Quadro simulado"), symbol: "square.grid.2x2", requiredCapability: .workItems),
            RailContribution(id: "simulated.runs", title: .verbatim("Execuções simuladas"), symbol: "bolt", requiredCapability: .automations),
        ]),
        declaredCapabilities: [.workItems, .automations], isSimulated: true)
    private let lock = NSLock()
    let work = SimulatedWorkData()
    private var state: ConnectionState = .ready(ConnectionDetails(account: "Simulado", organization: "Organização fictícia", project: "Projeto fictício"))

    public init() {}
    public func checkPrerequisites() async -> ConnectionState { lock.withLock { state } }
    public func currentState() async -> ConnectionState { lock.withLock { state } }
    public func connect() async -> ConnectionState {
        lock.withLock { state = .ready(ConnectionDetails(account: "Simulado", organization: "Organização fictícia", project: "Projeto fictício")); return state }
    }
    public func testConnection() async -> ConnectionState { lock.withLock { state } }
    /// Alterna para offline para demonstrar a preservação da entrada com indicação de estado.
    public func simulateOffline() { lock.withLock { state = .offline(lastSync: Date().addingTimeInterval(-600)) } }
    public func disconnect() async -> ConnectionState { lock.withLock { state = .disconnected; return state } }
    public func capabilities() async -> [Capability: CapabilityStatus] { [.workItems: .available, .automations: .available] }
}
