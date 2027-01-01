import Foundation
import Domain

/// Mensagens do Teams (chats e canais).
public protocol MessagingPort: Sendable {
    func listConversations() async throws -> [Conversation]
    func messages(in conversation: Conversation) async throws -> [TeamsMessage]
    func replies(to message: TeamsMessage, in conversation: Conversation) async throws -> [TeamsMessage]
    /// Envia no chat/canal (`replyTo == nil`) ou responde na thread de um canal.
    func send(_ text: String, in conversation: Conversation, replyTo: TeamsMessage?) async throws -> TeamsMessage
    /// Reconciliação após resultado desconhecido: procura a mensagem enviada pelo usuário.
    func findSent(_ text: String, in conversation: Conversation, replyTo: TeamsMessage?, since: Date) async throws -> TeamsMessage?
}

/// Conta delegada do provedor de identidade (sem tokens).
public struct DelegatedAccount: Hashable, Sendable {
    public var username: String
    public var tenantID: String?
    public init(username: String, tenantID: String? = nil) {
        self.username = username
        self.tenantID = tenantID
    }
}

public enum TokenError: Error, Sendable, Equatable {
    case registrationMissing
    case noAccount
    case interactionRequired
    case consentRequired(String)
    case policyBlocked(AppText)
    case cancelled
    case failed(NormalizedError)

    /// Permissão que falta: um escopo do Graph, ou a descrição quando o provedor não diz qual.
    public static func scopeText(_ scope: String) -> AppText {
        switch scope {
        case "delegada": AppText("adapters.delegatedScope", "delegada")
        case "solicitada": AppText("adapters.requestedScope", "solicitada")
        default: .verbatim(scope)
        }
    }
}

/// Obtém tokens de acesso delegados por um SDK oficial (MSAL). O token só é usado
/// no cabeçalho da requisição; nunca é exibido, registrado ou persistido pelo app.
public protocol AccessTokenProvider: Sendable {
    func configure(clientID: String, tenant: String) async throws
    func currentAccount() async -> DelegatedAccount?
    func signIn(scopes: [String]) async throws -> DelegatedAccount
    func token(scopes: [String]) async throws -> String
    func signOut() async
}
