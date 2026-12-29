import Foundation

/// Quanto o agente pode fazer sem pedir aprovação, por sessão.
public enum PermissionMode: String, Sendable, Codable, CaseIterable, Hashable {
    /// Pede aprovação para comandos e alterações.
    case supervised
    /// Aplica alterações de arquivos sem pedir; comandos ainda pedem aprovação.
    case acceptEdits
    /// O runtime decide o que é seguro e só pede aprovação no restante.
    case auto
    /// Nenhuma aprovação, sem sandbox. Use só em pastas descartáveis.
    case fullAccess

    public var label: String {
        switch self {
        case .supervised: "Supervisionado"
        case .acceptEdits: "Aceitar edições"
        case .auto: "Automático"
        case .fullAccess: "Acesso total"
        }
    }

    public var detail: String {
        switch self {
        case .supervised: "Pede aprovação para comandos e alterações de arquivos."
        case .acceptEdits: "Aplica alterações de arquivos sem pedir; comandos pedem aprovação."
        case .auto: "O agente decide o que é seguro e pede aprovação no restante."
        case .fullAccess: "Sem aprovações e sem sandbox. Use só em pastas descartáveis."
        }
    }

    /// Ajusta o modo pedido ao que o runtime aceita: sem suporte, cai para Supervisionado.
    public func resolved(supported: [PermissionMode]) -> (mode: PermissionMode, fellBack: Bool) {
        if self == .supervised || supported.contains(self) { return (self, false) }
        return (.supervised, true)
    }
}

/// O que acontece ao enviar com o agente trabalhando.
public enum SendWhileRunning: String, Sendable, Codable, CaseIterable, Hashable {
    /// A mensagem espera o fim do turno e sai na ordem.
    case queue
    /// A mensagem entra no turno em andamento como orientação.
    case steer

    public var opposite: SendWhileRunning { self == .queue ? .steer : .queue }
    public var label: String { self == .queue ? "Colocar na fila" : "Orientar o turno em andamento" }
}

/// Mensagem que espera o fim do turno para ser enviada.
public struct QueuedMessage: Hashable, Sendable, Codable, Identifiable {
    public var id: UUID
    public var text: String
    public var context: [ContextItem]
    public var createdAt: Date
    /// Anexos da mensagem na fila (`attachmentList`).
    public var attachments: [Attachment]?

    /// Agente e conta escolhidos ao enfileirar: trocar a seleção depois não leva a mensagem a outro. `nil` nas filas antigas.
    public var selection: AgentSelection?

    public var attachmentList: [Attachment] { attachments ?? [] }

    public init(id: UUID = UUID(), text: String, context: [ContextItem] = [], createdAt: Date = Date(),
                attachments: [Attachment] = [], selection: AgentSelection? = nil) {
        self.selection = selection
        self.attachments = attachments.isEmpty ? nil : attachments
        self.id = id
        self.text = text
        self.context = context
        self.createdAt = createdAt
    }
}
