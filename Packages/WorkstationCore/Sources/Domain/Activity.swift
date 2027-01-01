import Foundation

/// Ação do agente durante um turno (comando, alteração de arquivo, busca, ferramenta…).
/// A saída é limitada no domínio para o estado local não crescer sem limite.
public struct ActivityItem: Hashable, Sendable, Codable, Identifiable {
    public enum Kind: String, Sendable, Codable, CaseIterable {
        case command, fileChange, search, toolCall, mcpToolCall, webSearch, imageGeneration, reasoning, plan
    }
    public enum State: String, Sendable, Codable { case running, completed, failed, declined }

    /// Limite de saída guardada por item (64 KiB).
    public static let outputLimit = 64 * 1024
    /// Fim guardado à parte quando a saída passa do limite (8 KiB).
    static let tailLimit = 8 * 1024

    public var id: String
    public var runID: RunID?
    public var kind: Kind
    public var title: String
    /// Entrada resumida (pasta, argumentos, consulta…).
    public var input: String?
    public var output: String
    public var outputTruncated: Bool
    /// Últimos bytes da saída que passou do limite; pode começar no meio de uma linha. `nil` também nos estados antigos.
    private(set) var outputTail: String?
    /// Prévia que o provedor incluiu no resultado da ferramenta.
    public var previewImage: Data?
    public var exitCode: Int?
    public var state: State
    public var startedAt: Date
    public var completedAt: Date?
    /// Mensagem após a qual a atividade aparece na linha do tempo.
    public var afterMessageID: UUID?
    /// Subagente que executou a ação, quando não é o agente principal.
    public var subagentID: String?
    /// Comando digitado pelo usuário com `!`, fora dos turnos do agente.
    /// Opcional, em vez de um `Kind` novo, para versões antigas do app continuarem lendo o estado salvo.
    public var startedByUser: Bool?

    /// Título escrito pelo app, quando o agente não deu um. `title` guarda o texto fonte.
    public private(set) var titleText: AppText?

    public var isUserCommand: Bool { startedByUser == true }

    public init(id: String, runID: RunID? = nil, kind: Kind, title: String, input: String? = nil, output: String = "",
                exitCode: Int? = nil, state: State = .running, startedAt: Date = Date(), completedAt: Date? = nil,
                afterMessageID: UUID? = nil) {
        self.id = id
        self.runID = runID
        self.kind = kind
        self.title = title
        self.input = input
        self.output = ""
        self.outputTruncated = false
        self.exitCode = exitCode
        self.state = state
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.afterMessageID = afterMessageID
        appendOutput(output)
    }

    /// Ação com título do próprio app.
    public init(id: String, runID: RunID? = nil, kind: Kind, title: AppText, input: String? = nil) {
        self.init(id: id, runID: runID, kind: kind, title: title.source, input: input)
        if !title.key.isEmpty { titleText = title }
    }

    /// Fim da saída, em linhas inteiras. `nil` quando a saída foi cortada e o fim não é conhecido.
    var finalOutput: String? {
        guard outputTruncated else { return output }
        guard let tail = outputTail, let end = tail.firstIndex(where: \.isNewline) else { return nil }
        let lines = tail[tail.index(after: end)...]
        return lines.isEmpty ? nil : String(lines)
    }

    /// Acrescenta saída respeitando o limite. O excedente marca a saída como truncada, e só o fim dele continua guardado.
    public mutating func appendOutput(_ delta: String) {
        guard !delta.isEmpty else { return }
        guard !outputTruncated else {
            outputTail = outputTail.map { Self.suffix($0 + delta, maxBytes: Self.tailLimit) }
            return
        }
        let room = Self.outputLimit - output.utf8.count
        if delta.utf8.count <= room {
            output += delta
        } else {
            outputTail = Self.suffix(Self.suffix(output, maxBytes: Self.tailLimit) + delta, maxBytes: Self.tailLimit)
            output += Self.prefix(delta, maxBytes: max(0, room))
            outputTruncated = true
        }
    }

    /// Substitui a saída (ex.: saída agregada ao concluir), respeitando o limite.
    public mutating func replaceOutput(_ text: String) {
        output = ""
        outputTruncated = false
        outputTail = nil
        appendOutput(text)
    }

    /// Substitui a saída guardando o fim, a partir de uma linha inteira: num comando do usuário, o resultado vem por último.
    public mutating func replaceOutput(keepingEndOf text: String) {
        let excess = text.utf8.count - Self.outputLimit
        guard excess > 0 else { return replaceOutput(text) }
        var tail = String(decoding: text.utf8.dropFirst(excess), as: UTF8.self).drop { $0 == "\u{FFFD}" }
        if let end = tail.firstIndex(of: "\n"), tail.index(after: end) < tail.endIndex { tail = tail[tail.index(after: end)...] }
        replaceOutput(String(tail))
        outputTruncated = true
    }

    public var duration: TimeInterval? { completedAt.map { $0.timeIntervalSince(startedAt) } }

    /// Mantém a saída de outra versão da mesma ação.
    mutating func keepOutput(of other: ActivityItem) {
        output = other.output
        outputTruncated = other.outputTruncated
        outputTail = other.outputTail
    }

    private static func suffix(_ text: String, maxBytes: Int) -> String {
        let excess = text.utf8.count - maxBytes
        guard excess > 0 else { return text }
        // Um caractere partido no corte não entra.
        return String(decoding: text.utf8.dropFirst(excess).drop { $0 & 0xC0 == 0x80 }, as: UTF8.self)
    }

    static func prefix(_ text: String, maxBytes: Int) -> String {
        var bytes = 0
        var end = text.startIndex
        for index in text.indices {
            let size = text[index].utf8.count
            if bytes + size > maxBytes { break }
            bytes += size
            end = text.index(after: index)
        }
        return String(text[..<end])
    }
}

/// Atualização de uma atividade em andamento ou concluída.
public struct ActivityUpdate: Hashable, Sendable {
    public var id: String
    public var outputDelta: String?
    /// Saída completa, quando o provedor a informa (substitui a acumulada).
    public var output: String?
    public var exitCode: Int?
    public var state: ActivityItem.State?
    public var title: String?
    public var input: String?
    public var previewImage: Data?

    public init(id: String, outputDelta: String? = nil, output: String? = nil, exitCode: Int? = nil,
                state: ActivityItem.State? = nil, title: String? = nil, input: String? = nil, previewImage: Data? = nil) {
        self.id = id
        self.outputDelta = outputDelta
        self.output = output
        self.exitCode = exitCode
        self.state = state
        self.title = title
        self.input = input
        self.previewImage = previewImage
    }
}

extension ActivityItem {
    public mutating func apply(_ update: ActivityUpdate, at date: Date = Date()) {
        if let title = update.title, !title.isEmpty { self.title = title }
        if let input = update.input { self.input = input }
        if let preview = update.previewImage { previewImage = preview }
        if let output = update.output { replaceOutput(output) }
        if let delta = update.outputDelta { appendOutput(delta) }
        if let exitCode = update.exitCode { self.exitCode = exitCode }
        if let state = update.state {
            self.state = state
            if state != .running, completedAt == nil { completedAt = date }
        }
    }
}

/// Uso de tokens de um turno (ou acumulado), como o provedor informa.
public struct TokenUsage: Hashable, Sendable, Codable {
    public var inputTokens: Int
    public var cachedInputTokens: Int
    public var cacheWriteTokens: Int
    public var outputTokens: Int
    public var reasoningTokens: Int
    /// Tokens ocupados na janela de contexto após a última chamada ao modelo.
    public var contextTokens: Int?
    /// Tamanho da janela de contexto do modelo.
    public var contextWindow: Int?
    /// Custo estimado em dólares, quando o provedor informa.
    public var costUSD: Double?

    public init(inputTokens: Int = 0, cachedInputTokens: Int = 0, cacheWriteTokens: Int = 0, outputTokens: Int = 0,
                reasoningTokens: Int = 0, contextTokens: Int? = nil, contextWindow: Int? = nil, costUSD: Double? = nil) {
        self.inputTokens = inputTokens
        self.cachedInputTokens = cachedInputTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.outputTokens = outputTokens
        self.reasoningTokens = reasoningTokens
        self.contextTokens = contextTokens
        self.contextWindow = contextWindow
        self.costUSD = costUSD
    }

    /// Entrada total, incluindo leitura e escrita de cache.
    public var totalInputTokens: Int { inputTokens + cachedInputTokens + cacheWriteTokens }
    public var totalTokens: Int { totalInputTokens + outputTokens }

    /// Fração da entrada servida pelo cache (0…1), ou `nil` sem entrada.
    public var cacheHitRate: Double? {
        totalInputTokens > 0 ? Double(cachedInputTokens) / Double(totalInputTokens) : nil
    }

    /// Fração da janela de contexto em uso (0…1).
    public var contextFraction: Double? {
        guard let used = contextTokens, let window = contextWindow, window > 0 else { return nil }
        return min(1, Double(used) / Double(window))
    }

    public static func + (a: TokenUsage, b: TokenUsage) -> TokenUsage {
        TokenUsage(inputTokens: a.inputTokens + b.inputTokens,
                   cachedInputTokens: a.cachedInputTokens + b.cachedInputTokens,
                   cacheWriteTokens: a.cacheWriteTokens + b.cacheWriteTokens,
                   outputTokens: a.outputTokens + b.outputTokens,
                   reasoningTokens: a.reasoningTokens + b.reasoningTokens,
                   contextTokens: b.contextTokens ?? a.contextTokens,
                   contextWindow: b.contextWindow ?? a.contextWindow,
                   costUSD: (a.costUSD == nil && b.costUSD == nil) ? nil : (a.costUSD ?? 0) + (b.costUSD ?? 0))
    }

    /// Diferença entre dois acumulados (para provedores que informam o total da conversa).
    public func subtracting(_ base: TokenUsage) -> TokenUsage {
        TokenUsage(inputTokens: max(0, inputTokens - base.inputTokens),
                   cachedInputTokens: max(0, cachedInputTokens - base.cachedInputTokens),
                   cacheWriteTokens: max(0, cacheWriteTokens - base.cacheWriteTokens),
                   outputTokens: max(0, outputTokens - base.outputTokens),
                   reasoningTokens: max(0, reasoningTokens - base.reasoningTokens),
                   contextTokens: contextTokens, contextWindow: contextWindow,
                   costUSD: costUSD.map { max(0, $0 - (base.costUSD ?? 0)) })
    }
}

/// Uso registrado de um turno, para agregação por sessão, modelo e dia.
public struct UsageRecord: Hashable, Sendable, Codable {
    public var runID: RunID
    public var providerID: ConnectorID
    /// Conta que executou o turno; `nil` nos registros anteriores às contas ("Sem conta identificada").
    public var accountID: AccountID?
    public var modelID: String
    public var date: Date
    public var usage: TokenUsage

    public init(runID: RunID, providerID: ConnectorID, accountID: AccountID? = nil, modelID: String, date: Date, usage: TokenUsage) {
        self.runID = runID
        self.providerID = providerID
        self.accountID = accountID
        self.modelID = modelID
        self.date = date
        self.usage = usage
    }
}

/// Plano ou lista de tarefas publicado pelo agente.
public struct AgentPlan: Hashable, Sendable, Codable {
    public struct Step: Hashable, Sendable, Codable {
        public enum Status: String, Sendable, Codable { case pending, inProgress, completed }
        public var text: String
        public var status: Status
        public init(text: String, status: Status) {
            self.text = text
            self.status = status
        }
    }
    public var explanation: String?
    public var steps: [Step]
    public var runID: RunID?
    public var updatedAt: Date

    public init(explanation: String? = nil, steps: [Step], runID: RunID? = nil, updatedAt: Date = Date()) {
        self.explanation = explanation
        self.steps = steps
        self.runID = runID
        self.updatedAt = updatedAt
    }

    public var isComplete: Bool { !steps.isEmpty && steps.allSatisfy { $0.status == .completed } }
    public var completedCount: Int { steps.filter { $0.status == .completed }.count }

    /// Plano depois de um turno concluído. O agente pode responder sem marcar o último passo: se só ele falta e está
    /// em andamento, conta como concluído. Com qualquer outro passo em aberto, o plano fica como está.
    public var closingLastStep: AgentPlan {
        let open = steps.indices.filter { steps[$0].status != .completed }
        guard open.count == 1, steps[open[0]].status == .inProgress else { return self }
        var copy = self
        copy.steps[open[0]].status = .completed
        return copy
    }
}

/// O que o runtime de fato usa nesta sessão (pode diferir do que foi pedido).
public struct RuntimeSessionInfo: Hashable, Sendable, Codable {
    public var model: String?
    public var effort: String?
    public var speed: String?
    public var workingDirectory: String?
    /// Modo de permissão como o provedor o descreve (ex.: "default", "on-request · workspace-write").
    public var permissionDescription: String?
    public var cliVersion: String?
    /// Comandos de barra que o provedor anuncia (sem a barra).
    public var commands: [String]?
    /// Skills que o provedor anuncia, inclusive os de plugins.
    public var skills: [String]?

    public init(model: String? = nil, effort: String? = nil, speed: String? = nil, workingDirectory: String? = nil,
                permissionDescription: String? = nil, cliVersion: String? = nil, commands: [String]? = nil,
                skills: [String]? = nil) {
        self.commands = commands
        self.skills = skills
        self.model = model
        self.effort = effort
        self.speed = speed
        self.workingDirectory = workingDirectory
        self.permissionDescription = permissionDescription
        self.cliVersion = cliVersion
    }

    /// Combina uma atualização parcial, mantendo os campos não informados.
    public func merged(with other: RuntimeSessionInfo) -> RuntimeSessionInfo {
        RuntimeSessionInfo(model: other.model ?? model, effort: other.effort ?? effort, speed: other.speed ?? speed,
                           workingDirectory: other.workingDirectory ?? workingDirectory,
                           permissionDescription: other.permissionDescription ?? permissionDescription,
                           cliVersion: other.cliVersion ?? cliVersion, commands: other.commands ?? commands,
                           skills: other.skills ?? skills)
    }
}

/// Total de tokens da conta num período, informado pelo próprio provedor.
public struct AccountTokenTotal: Hashable, Sendable, Identifiable {
    public var label: AppText
    public var tokens: Int
    public var id: String { label.source }

    public init(label: AppText, tokens: Int) {
        self.label = label
        self.tokens = tokens
    }
}

/// Janela de limite de uso da assinatura (ex.: 5 horas, 7 dias).
public struct UsageLimitWindow: Hashable, Sendable, Codable, Identifiable {
    public var id: String
    public var label: AppText
    /// Fração usada (0…1).
    public var usedFraction: Double
    public var resetsAt: Date?
    /// Contagem informada pelo provedor, como "79 de 1500".
    public var detail: AppText?

    public init(id: String, label: AppText, usedFraction: Double, resetsAt: Date?, detail: AppText? = nil) {
        self.detail = detail
        self.id = id
        self.label = label
        self.usedFraction = max(0, min(1, usedFraction))
        self.resetsAt = resetsAt
    }
}

/// Aviso do provedor sobre a sessão (modelo redirecionado, configuração, depreciação…).
public struct ProviderNotice: Hashable, Sendable, Codable {
    public enum Level: String, Sendable, Codable { case info, warning }
    public var level: Level
    public var text: AppText
    public init(level: Level, text: AppText) {
        self.level = level
        self.text = text
    }
}

/// Entrada da linha do tempo de uma sessão: mensagens intercaladas com atividade.
public enum TimelineEntry: Hashable, Sendable, Identifiable {
    case message(Message)
    case activity(ActivityItem)

    public var id: String {
        switch self {
        case .message(let m): "m-\(m.id.uuidString)"
        case .activity(let a): "a-\(a.id)"
        }
    }
}
