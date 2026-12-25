import Foundation

/// Plano que o agente propôs no modo de planejamento e espera a decisão do usuário. O texto é a mensagem do
/// agente na conversa. Não confundir com `AgentPlan`, a lista de tarefas de um turno em execução.
public struct PlanProposal: Hashable, Sendable, Codable {
    /// Mensagem do agente com o texto do plano.
    public var messageID: UUID
    /// Mensagem do usuário que mandou implementar; `nil` enquanto o plano espera a decisão.
    public var implementationMessageID: UUID?

    public init(messageID: UUID, implementationMessageID: UUID? = nil) {
        self.messageID = messageID
        self.implementationMessageID = implementationMessageID
    }

    public var isPending: Bool { implementationMessageID == nil }

    /// O plano numa conversa que ficou só com estas mensagens: some sem o texto e volta a esperar a decisão
    /// se o pedido de implementação saiu.
    public func keeping(_ messages: Set<UUID>) -> PlanProposal? {
        guard messages.contains(messageID) else { return nil }
        return PlanProposal(messageID: messageID, implementationMessageID: implementationMessageID.flatMap { messages.contains($0) ? $0 : nil })
    }
}

extension AgentSession {
    /// O plano espera a decisão do usuário: já dá para mandar implementar ou pedir ajustes.
    public var awaitsPlanDecision: Bool {
        planProposal?.isPending == true && !status.isActive && status != .paused
    }

    /// Texto do plano proposto.
    public var planText: String? {
        planProposal.flatMap { proposal in messages.last { $0.id == proposal.messageID }?.text }
    }

    /// Guarda o plano do agente como mensagem à espera de decisão. Se a resposta do turno já é o plano, usa essa mensagem.
    public mutating func proposePlan(_ text: String, selection: AgentSelection) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let last = messages.last, last.role == .agent, last.runID == activeRunID,
           last.text.trimmingCharacters(in: .whitespacesAndNewlines) == text {
            planProposal = PlanProposal(messageID: last.id)
            return
        }
        let message = Message(role: .agent, text: text, state: .completed, selection: selection, runID: activeRunID)
        messages.append(message)
        planProposal = PlanProposal(messageID: message.id)
    }
}
