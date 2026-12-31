import Foundation

/// Conversa do Teams: chat (1:1, grupo, reunião) ou canal de uma equipe.
public struct Conversation: Identifiable, Hashable, Sendable, Codable {
    public enum Kind: String, Hashable, Sendable, Codable { case chat, channel }
    public var id: String
    public var kind: Kind
    public var title: String
    /// Participantes (chats) ou nome da equipe (canais), para mostrar o destino antes de enviar.
    public var detail: String?
    public var teamID: String?
    public var lastActivity: Date?
    public var url: URL?
    /// Nomes dados pelo app, quando o serviço não informa um. `title` e `detail` guardam o texto fonte.
    public private(set) var appTitle: AppText?
    public private(set) var appDetail: AppText?

    public init(id: String, kind: Kind, title: AppText, detail: AppText? = nil, teamID: String? = nil,
                lastActivity: Date? = nil, url: URL? = nil) {
        self.init(id: id, kind: kind, title: title.source, detail: detail?.source, teamID: teamID, lastActivity: lastActivity, url: url)
        appTitle = title.ownText
        appDetail = detail?.ownText
    }

    public init(id: String, kind: Kind, title: String, detail: String? = nil, teamID: String? = nil,
                lastActivity: Date? = nil, url: URL? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.detail = detail
        self.teamID = teamID
        self.lastActivity = lastActivity
        self.url = url
    }
}

/// Mensagem normalizada (texto simples, sem HTML).
public struct TeamsMessage: Identifiable, Hashable, Sendable, Codable {
    public var id: String
    public var conversationID: String
    public var author: String
    public var authorID: String?
    public var text: String
    public var date: Date?
    /// Mensagem raiz quando é uma resposta em thread de canal.
    public var replyToID: String?
    public var mentionsMe: Bool
    public var url: URL?
    /// Nome dado pelo app a um autor não informado. `author` guarda o texto fonte.
    public private(set) var appAuthor: AppText?

    public init(id: String, conversationID: String, author: AppText, authorID: String? = nil, text: String, date: Date? = nil,
                replyToID: String? = nil, mentionsMe: Bool = false, url: URL? = nil) {
        self.init(id: id, conversationID: conversationID, author: author.source, authorID: authorID, text: text, date: date,
                  replyToID: replyToID, mentionsMe: mentionsMe, url: url)
        appAuthor = author.ownText
    }

    public init(id: String, conversationID: String, author: String, authorID: String? = nil, text: String, date: Date? = nil,
                replyToID: String? = nil, mentionsMe: Bool = false, url: URL? = nil) {
        self.id = id
        self.conversationID = conversationID
        self.author = author
        self.authorID = authorID
        self.text = text
        self.date = date
        self.replyToID = replyToID
        self.mentionsMe = mentionsMe
        self.url = url
    }
}
