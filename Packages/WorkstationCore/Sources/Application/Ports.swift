import Foundation
import Domain

public struct AgentTurnRequest: Hashable, Sendable {
    public var sessionID: SessionID
    public var providerSessionRef: String?
    public var text: String
    public var selection: AgentSelection
    public var context: [ContextItem]
    public var workingDirectory: String?
    /// Modo de permissão já ajustado às capacidades do runtime.
    public var permissionMode: PermissionMode
    /// Só planejar, sem alterar o projeto. Fora do planejamento, o adaptador restaura o modo normal de forma explícita:
    /// algumas CLIs mantêm o planejamento ao retomar a sessão.
    public var isPlanning: Bool = false
    /// Recusar sozinho os pedidos de edição de arquivos, inclusive os de subagentes. Usado no refinamento de requisitos.
    public var refusesEdits: Bool = false
    /// Comando nativo do provedor (compactar, objetivo); `nil` é uma mensagem comum.
    public var command: AgentCommand?
    /// Sem sessão própria ainda: bifurcar esta sessão do provedor (`/fork`).
    public var forkFromRef: String?
    /// Último turno a levar na bifurcação, quando o provedor permite escolher.
    public var forkThroughRunID: RunID?
    /// Pedir ao provedor a sugestão do próximo prompt ao fim do turno.
    public var promptSuggestions: Bool = false
    /// Imagens e textos colados da mensagem.
    public var attachments: [Attachment] = []
    /// Histórico que já está em `text`, separado para o agente que sabe recebê-lo como mensagens da conversa.
    public var history: AgentHistory?
    /// Informar a entrega com `AgentEvent.delivery`.
    public var reportsDelivery = false

    public init(sessionID: SessionID, providerSessionRef: String?, text: String, selection: AgentSelection,
                context: [ContextItem], workingDirectory: String?, permissionMode: PermissionMode = .supervised,
                command: AgentCommand? = nil, forkFromRef: String? = nil, forkThroughRunID: RunID? = nil) {
        self.forkThroughRunID = forkThroughRunID
        self.command = command
        self.forkFromRef = forkFromRef
        self.permissionMode = permissionMode
        self.sessionID = sessionID
        self.providerSessionRef = providerSessionRef
        self.text = text
        self.selection = selection
        self.context = context
        self.workingDirectory = workingDirectory
    }
}

/// Mensagens que o agente ainda não viu, à parte da mensagem do turno.
public struct AgentHistory: Hashable, Sendable {
    public var entries: [HandoffPlan.Entry]
    /// Contexto das mensagens: de onde vêm e o que ficou de fora.
    public var note: String
    /// Texto do turno sem o histórico.
    public var message: String

    public init(entries: [HandoffPlan.Entry], note: String, message: String) {
        self.entries = entries
        self.note = note
        self.message = message
    }

    init(plan: HandoffPlan, mayRepeat: Bool, message: String) {
        self.init(entries: plan.entries, note: HandoffText.introduction(plan, mayRepeat: mayRepeat), message: message)
    }
}

/// Até onde a mensagem do turno chegou. Só para pedidos com `reportsDelivery`.
public enum AgentDelivery: Hashable, Sendable {
    /// O pedido vai sair agora: daqui em diante, sem resposta, não se sabe se chegou.
    case sending
    /// O histórico está na sessão do agente; a mensagem ainda não.
    case historyInjected
    /// O agente recebeu a mensagem.
    case received
    /// O agente recusou a mensagem: ela não está na conversa dele.
    case rejected
    /// A sessão pedida não existe mais, e nada foi enviado. O fluxo termina em seguida.
    /// Só para uma resposta explícita do agente: tempo esgotado e queda do processo não contam.
    case resumeRefused
}

/// Comandos que o runtime executa com o recurso nativo do provedor.
public enum AgentCommand: Hashable, Sendable {
    case compact
    case goal(GoalCommand)
}

/// Eventos normalizados de uma execução de agente.
public enum AgentEvent: Hashable, Sendable {
    /// O runtime aceitou o turno. Até aqui o rascunho é preservado.
    case accepted(runID: RunID, providerSessionRef: String?)
    case delivery(AgentDelivery)
    case textDelta(String)
    case messageCompleted(String)
    case question(String)
    case approvalRequested(ApprovalRequest)
    /// Pergunta com opções; o turno espera `respond(to:response:)`.
    case questionRequested(QuestionRequest)
    case subagent(SubagentInfo)
    /// Evento de um subagente (atividade ou aprovação), mostrado na sessão pai com o nome dele.
    indirect case subagentEvent(subagentID: String, event: AgentEvent)
    /// Início de uma ação do agente (comando, arquivo, ferramenta…).
    case activityStarted(ActivityItem)
    /// Saída parcial ou mudança de estado de uma ação.
    case activityUpdated(ActivityUpdate)
    /// Fim de uma ação, com a saída final e o estado.
    case activityCompleted(ActivityUpdate)
    /// Uso de tokens do turno até aqui (substitui o valor anterior do mesmo turno).
    case usageUpdated(TokenUsage)
    case planUpdated(AgentPlan)
    /// Plano completo do modo de planejamento, em Markdown, para o usuário aprovar.
    case planProposed(String)
    /// Modelo, pasta, permissões e versão que o runtime de fato usa.
    case sessionInfo(RuntimeSessionInfo)
    /// Limites da assinatura informados pelo provedor durante o turno.
    case usageLimitsUpdated([UsageLimitWindow])
    case providerNotice(ProviderNotice)
    /// Ponto da sessão do provedor ao fim da resposta (para rebobinar ou bifurcar daqui).
    case checkpoint(String)
    /// Objetivo da sessão (`/goal`) como o provedor o informa; `nil` quando foi removido.
    case goalUpdated(SessionGoal?)
    case completed
    case failed(NormalizedError)
    case cancelled
}

/// Recursos de sessão que um runtime de agente oferece. A interface lê só isto,
/// sem perguntar qual é o provedor.
public struct AgentRuntimeCapabilities: Hashable, Sendable {
    public var activity: Bool
    public var tokenUsage: Bool
    public var plan: Bool
    public var steer: Bool
    public var queue: Bool
    public var commands: Bool
    public var rewind: Bool
    public var compact: Bool
    public var goal: Bool
    public var imageAttachments: Bool
    public var promptSuggestion: Bool
    public var usageLimits: Bool
    /// Informa o total de tokens da conta, também fora deste app.
    public var accountTokens: Bool
    /// Esse total vem do histórico local da CLI, e não do serviço.
    public var accountTokensAreLocal = false
    /// Modos de permissão aceitos (vazio = só o modo padrão do provedor).
    public var permissionModes: [PermissionMode]
    /// Bifurcar a sessão do provedor (`/fork` leva o histórico ao agente).
    public var fork: Bool
    /// `/goal pause` e `/goal resume`.
    public var goalPause: Bool
    /// Como citar skills no texto; `nil` se o agente não tem skills.
    public var skillMention: SkillMentionStyle?
    /// O id do turno (`RunID`) já é o ponto de retorno do provedor (Codex: `lastTurnId` do `thread/fork`).
    public var turnIsCheckpoint: Bool
    /// Gera texto curto sem ferramentas (título, branch, commit, PR) com a CLI já autenticada.
    public var textGeneration: Bool
    /// Modo de planejamento nativo (`/plan`).
    public var planMode: Bool
    /// Aceita mais de uma conta, cada uma com a própria pasta. A tela oferece **Adicionar conta** por esta capacidade.
    public var multipleAccounts: Bool

    public init(activity: Bool = false, tokenUsage: Bool = false, plan: Bool = false, steer: Bool = false, queue: Bool = false,
                commands: Bool = false, rewind: Bool = false, compact: Bool = false, goal: Bool = false,
                imageAttachments: Bool = false, promptSuggestion: Bool = false, usageLimits: Bool = false,
                accountTokens: Bool = false,
                permissionModes: [PermissionMode] = [], fork: Bool = false, goalPause: Bool = false,
                skillMention: SkillMentionStyle? = nil, turnIsCheckpoint: Bool = false, textGeneration: Bool = false,
                planMode: Bool = false, multipleAccounts: Bool = false) {
        self.multipleAccounts = multipleAccounts
        self.planMode = planMode
        self.accountTokens = accountTokens
        self.textGeneration = textGeneration
        self.turnIsCheckpoint = turnIsCheckpoint
        self.fork = fork
        self.goalPause = goalPause
        self.skillMention = skillMention
        self.activity = activity
        self.tokenUsage = tokenUsage
        self.plan = plan
        self.steer = steer
        self.queue = queue
        self.commands = commands
        self.rewind = rewind
        self.compact = compact
        self.goal = goal
        self.imageAttachments = imageAttachments
        self.promptSuggestion = promptSuggestion
        self.usageLimits = usageLimits
        self.permissionModes = permissionModes
    }

    public static let none = AgentRuntimeCapabilities()
}

/// O que o agente faz numa sessão sem um pedido do usuário.
public enum AgentSessionSignal: Sendable {
    /// O agente voltou a trabalhar sozinho. Os eventos são os de `startTurn`; um fluxo que fecha vazio é ignorado.
    case turnStarted(SessionID, events: AsyncThrowingStream<AgentEvent, Error>)
    /// Lista completa das tarefas em segundo plano, a cada mudança.
    case backgroundTasksChanged(SessionID, [BackgroundTask])
    /// O objetivo mudou entre dois turnos; dentro de um turno, chega como `AgentEvent.goalUpdated`.
    case goalChanged(SessionID, SessionGoal?)
}

/// Porta do runtime de agentes (Codex, Claude Code…).
public protocol AgentRuntimePort: Sendable {
    var providerID: ConnectorID { get }
    /// Recursos de sessão declarados pelo runtime.
    var runtimeCapabilities: AgentRuntimeCapabilities { get }
    /// Limites da assinatura da conta, quando o provedor permite ler sem chamar o modelo.
    func usageLimits() async -> [UsageLimitWindow]?
    /// Tokens consumidos pela conta, quando o provedor informa sem chamar o modelo.
    func accountTokens() async -> [AccountTokenTotal]?
    func availableModels() async throws -> [ModelDescriptor]
    func startTurn(_ request: AgentTurnRequest) -> AsyncThrowingStream<AgentEvent, Error>
    /// Turnos que o agente inicia sozinho e tarefas em segundo plano, num só fluxo para manter a ordem. Tem um único leitor.
    /// Um `startTurn` que chega durante um turno do agente recebe o restante dele antes do próprio turno.
    func sessionSignals() -> AsyncStream<AgentSessionSignal>
    /// Encerra o que o agente deixou em segundo plano na sessão.
    func stopBackgroundTasks(sessionID: SessionID) async
    func cancelTurn(runID: RunID) async
    func respond(to approval: ApprovalRequest, decision: ApprovalDecision) async
    /// Entrega a resposta de um `questionRequested` que segura o turno. As outras chegam por `steer` ou `startTurn`.
    func respond(to question: QuestionRequest, response: QuestionResponse) async
    /// Injeta uma mensagem do usuário no turno em andamento (`runtimeCapabilities.steer`).
    func steer(runID: RunID, request: AgentTurnRequest) async throws
    /// Retomar uma sessão do provedor após reabrir o app, quando suportado.
    var supportsResume: Bool { get }
    /// Reabre a sessão do provedor no próximo turno (carrega skills, plugins e MCP novos).
    func restartSession(sessionID: SessionID, providerSessionRef: String?) async
    /// A sessão foi apagada no app: encerra o que o provedor mantém aberto para ela, mesmo com turno em andamento.
    func closeSession(sessionID: SessionID) async
    /// Sugestão do próximo prompt que o provedor enviou ao fim do turno, se houver (espera um pouco).
    func promptSuggestion(sessionID: SessionID) async -> String?
    /// Turno curto, sem ferramentas e sem sessão persistida (`runtimeCapabilities.textGeneration`).
    func generateText(_ request: TextGenerationRequest) async throws -> String
}

/// Pedido de texto auxiliar ao agente.
public struct TextGenerationRequest: Hashable, Sendable {
    public var prompt: String
    public var selection: AgentSelection
    public var workingDirectory: String?
    public init(prompt: String, selection: AgentSelection, workingDirectory: String?) {
        self.prompt = prompt
        self.selection = selection
        self.workingDirectory = workingDirectory
    }
}

extension AgentRuntimePort {
    public var supportsResume: Bool { false }
    public func sessionSignals() -> AsyncStream<AgentSessionSignal> { AsyncStream { $0.finish() } }
    public func stopBackgroundTasks(sessionID: SessionID) async {}
    public func respond(to question: QuestionRequest, response: QuestionResponse) async {}
    public var runtimeCapabilities: AgentRuntimeCapabilities { .none }
    public func usageLimits() async -> [UsageLimitWindow]? { nil }
    public func accountTokens() async -> [AccountTokenTotal]? { nil }
    public func restartSession(sessionID: SessionID, providerSessionRef: String?) async {}
    public func closeSession(sessionID: SessionID) async {}
    public func promptSuggestion(sessionID: SessionID) async -> String? { nil }
    public func generateText(_ request: TextGenerationRequest) async throws -> String {
        throw NormalizedError(code: "generation-unsupported", message: AppText("core.thisAgentDoesntGenerateAuxiliaryText", "Este agente não gera textos auxiliares."))
    }
    public func steer(runID: RunID, request: AgentTurnRequest) async throws {
        throw NormalizedError(code: "steer-unsupported", message: AppText("core.thisAgentDoesntAcceptMessagesDuring", "Este agente não aceita mensagens durante o turno."))
    }
}

/// Porta de persistência local com esquema versionado.
public protocol PersistencePort: Sendable {
    func load() -> PersistenceLoadResult
    func save(_ state: PersistedState) throws
}

public enum PersistenceLoadResult: Equatable, Sendable {
    case empty
    case loaded(PersistedState)
    /// Dados inválidos ou de versão futura: cópia preservada em `backup`, estado inicial usado.
    case recovered(warning: AppText, backup: URL)
}

/// Como o app mostra e grava as ferramentas de um agente.
public struct LocalToolsSupport: Hashable, Sendable {
    /// Pasta dos skills novos, relativa à pasta do usuário ou, numa conta adicional, completa.
    public var skillsFolder: String
    /// Comando da CLI que edita os servidores MCP.
    public var mcpCommand: String
    public init(skillsFolder: String, mcpCommand: String) {
        self.skillsFolder = skillsFolder
        self.mcpCommand = mcpCommand
    }
}

/// Skills e servidores MCP das CLIs na máquina. Escrever é sempre uma ação deliberada do usuário.
public protocol LocalToolsPort: Sendable {
    /// As mesmas operações na pasta de uma conta adicional do agente.
    func scoped(to folder: String, provider: ConnectorID) -> any LocalToolsPort
    /// Onde o agente guarda skills e servidores MCP; `nil` se o app não os lê.
    func support(provider: ConnectorID) -> LocalToolsSupport?
    func skills(provider: ConnectorID, workingDirectory: String?) async -> [SkillInfo]
    /// Corpo do `SKILL.md` sem o cabeçalho YAML.
    func content(of skill: SkillInfo) async -> String?
    func install(provider: ConnectorID, name: String, description: String, body: String) async throws -> SkillInfo
    func remove(_ skill: SkillInfo) async throws
    func mcpServers(provider: ConnectorID, workingDirectory: String?) async -> [MCPServerInfo]
}

extension LocalToolsPort {
    public func support(provider: ConnectorID) -> LocalToolsSupport? { nil }
    public func scoped(to folder: String, provider: ConnectorID) -> any LocalToolsPort { self }
}
