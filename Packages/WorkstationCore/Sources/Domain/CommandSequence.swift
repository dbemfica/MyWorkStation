import Foundation

/// Comando personalizado resolvido no envio. Editar ou apagar o cadastro depois não muda esta cópia.
public struct CommandSequence: Hashable, Sendable, Codable, Identifiable {
    /// Lugar na sequência do comando digitado; um comando aninhado herda o da etapa que o chamou.
    public enum Phase: String, Hashable, Sendable, Codable { case before, main, after }

    public enum Action: Hashable, Sendable, Codable {
        /// Prompt já com o complemento, entregue como mensagem comum.
        case prompt(String)
        case app(String)
        /// Agente, nome do comando e argumentos.
        case agent(ConnectorID, String, String)
    }

    public struct Step: Hashable, Sendable, Codable {
        public var name: String
        public var phase: Phase
        public var action: Action
        public init(name: String, phase: Phase, action: Action) {
            self.name = name
            self.phase = phase
            self.action = action
        }
    }

    public enum State: String, Hashable, Sendable, Codable {
        case running
        /// Parou antes do fim: a fila espera a pessoa.
        case interrupted
    }

    public var id: UUID
    /// O que a pessoa digitou.
    public var typed: String
    public var steps: [Step]
    public var index: Int
    public var state: State
    public var context: [ContextItem]
    public var attachments: [Attachment]
    /// Agente, conta, modelo e esforço de todas as etapas.
    public var selection: AgentSelection

    public init(id: UUID = UUID(), typed: String, steps: [Step], context: [ContextItem] = [], attachments: [Attachment] = [], selection: AgentSelection) {
        self.id = id
        self.typed = typed
        self.steps = steps
        index = 0
        state = .running
        self.context = context
        self.attachments = attachments
        self.selection = selection
    }

    /// Só o prompt principal: aparece como uma mensagem comum.
    public var isSingle: Bool { steps.count == 1 }
    public var current: Step? { steps.indices.contains(index) ? steps[index] : nil }
    public var mark: CommandStepMark? {
        current.map { CommandStepMark(sequenceID: id, name: $0.name, phase: $0.phase, position: index + 1, total: steps.count) }
    }

    /// Nomes e posição, sem o texto digitado, prompts nem anexos, para as telas.
    public var outline: CommandSequence {
        var copy = self
        copy.typed = ""
        copy.steps = steps.map { Step(name: $0.name, phase: $0.phase, action: .prompt("")) }
        copy.context = []
        copy.attachments = []
        return copy
    }
}

/// Identifica na conversa o que uma sequência fez sozinha.
public struct CommandStepMark: Hashable, Sendable, Codable {
    public var sequenceID: UUID
    public var name: String
    public var phase: CommandSequence.Phase
    public var position: Int
    public var total: Int

    public init(sequenceID: UUID, name: String, phase: CommandSequence.Phase, position: Int, total: Int) {
        self.sequenceID = sequenceID
        self.name = name
        self.phase = phase
        self.position = position
        self.total = total
    }
}

extension AgentSession {
    /// Uma sequência de comandos ainda tem etapas, mesmo que nenhum turno esteja rodando.
    public var isRunningSequence: Bool { commandSequence?.state == .running }
}

extension Message {
    /// Escrita pela pessoa, e não por uma etapa automática.
    public var isTyped: Bool { role == .user && step == nil }
    /// O que o agente recebeu, sem o contexto e os anexos.
    public var deliveredText: String { delivered ?? text }
}
