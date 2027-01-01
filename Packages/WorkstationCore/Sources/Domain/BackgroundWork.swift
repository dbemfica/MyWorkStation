import Foundation

/// Tarefa que o agente deixou rodando depois de responder, como um download ou um servidor.
public struct BackgroundTask: Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var startedAt: Date
    /// Nome dado pelo app, quando o agente não informou um. `title` guarda o texto fonte.
    public private(set) var appTitle: AppText?

    public init(id: String, title: String, startedAt: Date) {
        self.id = id
        self.title = title
        self.startedAt = startedAt
    }

    public init(id: String, title: AppText, startedAt: Date) {
        self.init(id: id, title: title.source, startedAt: startedAt)
        appTitle = title.ownText
    }
}

/// Trabalho em segundo plano de uma sessão. Sem tarefas, espera por pouco tempo o agente retomar.
public struct BackgroundWork: Hashable, Sendable {
    public var tasks: [BackgroundTask]
    /// Início da espera, para o cronômetro do card.
    public var since: Date
    public init(tasks: [BackgroundTask], since: Date) {
        self.tasks = tasks
        self.since = since
    }
}

extension AgentSession {
    /// O turno terminou, mas a sessão continua trabalhando. O que espera uma decisão do usuário tem prioridade.
    public var isAwaitingBackground: Bool {
        backgroundWork != nil && status == .completed && pendingApprovals.isEmpty && pendingQuestions.isEmpty
            && !awaitsPlanDecision && refinement?.phase != .awaitingReply
    }

    /// Há um turno ou uma tarefa em segundo plano para interromper. No compositor, o botão de enviar vira Interromper.
    public var canInterrupt: Bool { status.isActive || isAwaitingBackground || isRunningSequence }
}
