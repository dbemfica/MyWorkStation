import Foundation

/// Identidade do card que está sendo refinado.
public struct RefinementCardReference: Hashable, Sendable, Codable, Identifiable {
    public enum Kind: String, Hashable, Sendable, Codable { case issue, workItem }

    public var source: ConnectorID
    public var kind: Kind
    public var number: Int
    /// Repositório ou, num card do Azure, o projeto.
    public var scope: String?
    public var title: String
    public var link: URL?

    public init(source: ConnectorID, kind: Kind, number: Int, scope: String?, title: String, link: URL?) {
        self.source = source
        self.kind = kind
        self.number = number
        self.scope = scope
        self.title = title
        self.link = link
    }

    public var label: String { kind == .workItem ? "AB#\(number)" : "#\(number)" }
    public var originName: String { kind == .workItem ? "Azure Boards" : "GitHub" }
    /// No Azure, o número é único na organização; no GitHub, no repositório.
    public var id: String {
        kind == .workItem ? "\(source.rawValue):\(number)" : "\(source.rawValue):\(scope?.lowercased() ?? "")#\(number)"
    }
}

/// Card lido em detalhe para o refinamento. Só existe em memória: comentários e anexos não são salvos.
public struct RefinementCard: Hashable, Sendable {
    public struct Comment: Hashable, Sendable {
        public var author: String
        public var date: Date?
        public var text: String
        public init(author: String, date: Date?, text: String) {
            self.author = author
            self.date = date
            self.text = text
        }
    }

    public struct Attachment: Hashable, Sendable {
        public var name: String
        public var type: String?
        public var size: Int?
        public init(name: String, type: String?, size: Int?) {
            self.name = name
            self.type = type
            self.size = size
        }
    }

    /// O que ficou de fora da leitura.
    public struct Limits: Hashable, Sendable, Codable {
        public var omittedComments = 0
        public var omittedAttachments = 0
        public var textWasCut = false
        public var commentsUnavailable = false
        public init() {}

        public var notices: [AppText] {
            var notices: [AppText] = []
            if textWasCut { notices.append(AppText("domain.theCardTextExceededTextLimitKb", "O texto do card passou de \(RefinementCard.textLimit / 1024) KB e foi cortado.", RefinementCard.textLimit / 1024)) }
            if commentsUnavailable { notices.append(AppText("domain.theCommentsCouldntBeRead", "Os comentários não puderam ser lidos.")) }
            if omittedComments > 0 { notices.append(AppText("domain.omittedCommentsCommentsWereLeftOut", "\(omittedComments) comentário(s) ficaram de fora.", omittedComments)) }
            if omittedAttachments > 0 { notices.append(AppText("domain.omittedAttachmentsAttachmentsWereLeftOffThe", "\(omittedAttachments) anexo(s) ficaram fora da lista.", omittedAttachments)) }
            return notices
        }
    }

    public static let commentLimit = 50
    public static let textLimit = 100 * 1024
    public static let attachmentLimit = 20

    public var reference: RefinementCardReference
    public var title: String
    public var text: String
    /// Critérios em campo próprio; `nil` quando o serviço os guarda na descrição.
    public var criteria: String?
    public var state: String
    public var type: String
    /// Revisão ou data de atualização informada pelo serviço.
    public var version: String
    public var comments: [Comment]
    /// Total no serviço, quando a leitura trouxe só parte.
    public var totalComments: Int
    public var attachments: [Attachment]
    public var limits = Limits()
    /// O repositório é público: o que for gravado no card também fica.
    public var isPublic: Bool?
    /// Resumo do texto inteiro, para perceber mudanças depois do corte.
    public internal(set) var digest: String

    public init(reference: RefinementCardReference, title: String, text: String, criteria: String?, state: String, type: String,
                version: String, comments: [Comment], attachments: [Attachment], totalComments: Int? = nil, isPublic: Bool? = nil) {
        self.reference = reference
        self.title = title
        self.text = text
        self.criteria = criteria
        self.state = state
        self.type = type
        self.version = version
        self.comments = comments
        self.totalComments = totalComments ?? comments.count
        self.attachments = attachments
        self.isPublic = isPublic
        digest = Self.digest(text)
    }

    /// Aplica os limites da leitura: descrição e critérios primeiro, depois os comentários mais recentes que couberem.
    public func limited() -> RefinementCard {
        var card = self
        card.digest = Self.digest(text)
        var room = Self.textLimit
        func take(_ value: String) -> String {
            let cut = value.prefix(utf8: room)
            room -= cut.utf8.count
            if cut.utf8.count < value.utf8.count { card.limits.textWasCut = true }
            return cut
        }
        card.text = take(text)
        card.criteria = criteria.map(take)
        let ordered = comments.sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
        var kept: [Comment] = []
        for comment in ordered.reversed().prefix(Self.commentLimit) {
            let size = comment.text.utf8.count
            guard size <= room else { break }
            room -= size
            kept.append(comment)
        }
        card.comments = kept.reversed()
        if !limits.commentsUnavailable { card.limits.omittedComments = max(totalComments, comments.count) - kept.count }
        card.attachments = Array(attachments.prefix(Self.attachmentLimit))
        card.limits.omittedAttachments = attachments.count - card.attachments.count
        return card
    }

    /// FNV-1a de 64 bits: estável entre execuções, ao contrário de `Hasher`.
    /// Espaços nas pontas não contam: tirar o bloco do app pode mudar só eles.
    static func digest(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return String(hash, radix: 16) + ":\(text.utf8.count)"
    }
}

extension String {
    /// Começo do texto com no máximo `count` bytes, sem partir um caractere.
    func prefix(utf8 count: Int) -> String {
        guard utf8.count > count else { return self }
        var end = utf8.index(utf8.startIndex, offsetBy: max(0, count))
        while end > startIndex, end.samePosition(in: self) == nil { end = utf8.index(before: end) }
        return String(self[..<end])
    }
}

/// O que fica salvo do card: o necessário para mostrar a diferença antes de aprovar.
public struct RefinementCardSnapshot: Hashable, Sendable, Codable {
    public enum Field: String, Hashable, Sendable, Codable, CaseIterable {
        case title, text, criteria, state
        public var label: AppText {
            switch self {
            case .title: AppText("domain.title", "Título")
            case .text: AppText("domain.description", "Descrição")
            case .criteria: AppText("domain.acceptanceCriteria", "Critérios de aceite")
            case .state: AppText("domain.state", "Estado")
            }
        }
    }
    public enum Change: Hashable, Sendable {
        case none
        /// Só há comentários novos.
        case newComments
        case material([Field])
    }

    public var title: String
    public var text: String
    public var criteria: String?
    public var state: String
    public var type: String
    public var version: String
    public var digest: String
    /// `nil` quando os comentários não puderam ser lidos.
    public var commentCount: Int?
    public var lastCommentAt: Date?

    public init(_ card: RefinementCard) {
        title = card.title
        text = card.text
        criteria = card.criteria
        state = card.state
        type = card.type
        version = card.version
        digest = card.digest
        commentCount = card.limits.commentsUnavailable ? nil : card.totalComments
        lastCommentAt = card.comments.last?.date
    }

    public func change(to other: RefinementCardSnapshot) -> Change {
        var fields: [Field] = []
        if title != other.title { fields.append(.title) }
        if digest != other.digest { fields.append(.text) }
        if criteria ?? "" != other.criteria ?? "" { fields.append(.criteria) }
        if state != other.state { fields.append(.state) }
        if !fields.isEmpty { return .material(fields) }
        guard let commentCount, let new = other.commentCount else { return .none }
        return new > commentCount || (new == commentCount && lastCommentAt != other.lastCommentAt) ? .newComments : .none
    }

    public func value(of field: Field) -> String {
        switch field {
        case .title: title
        case .text: text
        case .criteria: criteria ?? ""
        case .state: state
        }
    }
}
