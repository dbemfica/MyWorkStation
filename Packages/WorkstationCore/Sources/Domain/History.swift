import Foundation

/// Resumo do histórico para levar a conversa a outro agente (ou a uma sessão nova do mesmo),
/// com orçamento de tamanho: as mensagens mais recentes entram primeiro.
public enum HandoffSummary {
    /// Máximo por mensagem, para que uma resposta longa não ocupe o orçamento inteiro.
    public static let perMessageLimit = 1_500

    public static func make(from messages: [Message], budget: Int) -> String {
        let relevant = messages.filter { $0.role != .system && $0.startsSequence != true && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !relevant.isEmpty else { return "" }
        var lines: [String] = []
        var used = 0
        for message in relevant.reversed() {
            let author = message.role == .user ? "Usuário" : "Agente"
            var text = message.deliveredText.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.count > perMessageLimit { text = String(text.prefix(perMessageLimit)) + "…" }
            let line = "\(author): \(text)"
            guard used + line.count <= budget else { break }
            lines.append(line)
            used += line.count
        }
        let omitted = relevant.count - lines.count
        var header = "Resumo da conversa anterior (continue a partir daqui):"
        if omitted > 0 { header += "\n(\(omitted) mensagens anteriores omitidas)" }
        return ([header] + lines.reversed()).joined(separator: "\n\n")
    }
}

/// Rascunho guardado com `⌘S`, com os itens de contexto.
public struct StashedDraft: Hashable, Sendable, Codable, Identifiable {
    public var id: UUID
    public var text: String
    public var context: [ContextItem]
    public var sessionTitle: String
    /// Como em `AgentSession.titleOrigin`: o título padrão acompanha o idioma.
    public var sessionTitleOrigin: SessionTitleOrigin?
    public var sessionTitleText: AppText { SessionTitleOrigin.text(sessionTitle, sessionTitleOrigin) }
    public var createdAt: Date

    public init(id: UUID = UUID(), text: String, context: [ContextItem], sessionTitle: String, createdAt: Date = Date(),
                sessionTitleOrigin: SessionTitleOrigin? = nil) {
        self.sessionTitleOrigin = sessionTitleOrigin
        self.id = id
        self.text = text
        self.context = context
        self.sessionTitle = sessionTitle
        self.createdAt = createdAt
    }
}

/// Rascunhos guardados, do mais novo para o mais antigo, até `limit`.
public struct DraftStash: Hashable, Sendable, Codable {
    public static let limit = 100
    public private(set) var entries: [StashedDraft] = []

    public init(entries: [StashedDraft] = []) {
        self.entries = Array(entries.prefix(Self.limit))
    }

    public mutating func add(_ draft: StashedDraft) {
        guard !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !draft.context.isEmpty else { return }
        entries.insert(draft, at: 0)
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
    }

    /// Tira o rascunho da lista e o devolve.
    public mutating func take(_ id: UUID) -> StashedDraft? {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return nil }
        return entries.remove(at: index)
    }

    public mutating func remove(_ id: UUID) { entries.removeAll { $0.id == id } }
}
