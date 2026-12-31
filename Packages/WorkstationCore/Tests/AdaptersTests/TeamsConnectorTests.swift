import Foundation
import Testing
import Domain
import Application
@testable import Adapters

enum GraphFixture {
    static func data(_ name: String) -> Data {
        let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/graph")!
        return try! Data(contentsOf: url)
    }
}

/// Cliente HTTP simulado: responde por "MÉTODO URL" e registra as requisições.
final class FakeHTTPClient: HTTPClient, @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [String: (Int, Data, [String: String])] = [:]
    private var _requests: [URLRequest] = []
    var requests: [URLRequest] { lock.withLock { _requests } }

    func on(_ url: String, method: String = "GET", status: Int = 200, fixture: String? = nil, body: String = "{}",
            headers: [String: String] = [:]) {
        lock.withLock { responses["\(method) \(url)"] = (status, fixture.map(GraphFixture.data) ?? Data(body.utf8), headers) }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let key = "\(request.httpMethod ?? "GET") \(request.url!.absoluteString)"
        let r: (Int, Data, [String: String]) = try lock.withLock {
            _requests.append(request)
            guard let r = responses[key] else { throw URLError(.cannotFindHost) }
            return r
        }
        return (r.1, HTTPURLResponse(url: request.url!, statusCode: r.0, httpVersion: nil, headerFields: r.2)!)
    }
}

final class FakeTokenProvider: AccessTokenProvider, @unchecked Sendable {
    let lock = NSLock()
    var account: DelegatedAccount? = DelegatedAccount(username: "pessoa@exemplo.test")
    var tokenError: TokenError?
    var deniedScopes: Set<String> = []
    var signedOut = false
    var signInScopes: [String] = []
    var configured: (String, String)?

    func configure(clientID: String, tenant: String) async throws { lock.withLock { configured = (clientID, tenant) } }
    func currentAccount() async -> DelegatedAccount? { lock.withLock { account } }
    func signIn(scopes: [String]) async throws -> DelegatedAccount {
        lock.withLock { signInScopes = scopes; account = DelegatedAccount(username: "pessoa@exemplo.test") }
        return DelegatedAccount(username: "pessoa@exemplo.test")
    }
    func token(scopes: [String]) async throws -> String {
        try lock.withLock {
            if let tokenError { throw tokenError }
            if let denied = scopes.first(where: deniedScopes.contains) { throw TokenError.consentRequired(denied) }
            guard account != nil else { throw TokenError.noAccount }
            return "token-ficticio"
        }
    }
    func signOut() async { lock.withLock { signedOut = true; account = nil } }
}

@Suite("Conector Teams (Graph simulado)")
struct TeamsConnectorTests {
    static let g = "https://graph.microsoft.com/v1.0"

    func make(clientID: String = "00000000-0000-0000-0000-00000000c1d0") async -> (TeamsConnector, FakeHTTPClient, FakeTokenProvider) {
        let http = FakeHTTPClient()
        http.on("\(Self.g)/me?$select=id,displayName,userPrincipalName", fixture: "me")
        let tokens = FakeTokenProvider()
        let c = TeamsConnector(http: http, tokens: tokens)
        await c.apply(configuration: ["clientID": clientID, "tenant": "organizations"])
        return (c, http, tokens)
    }

    @Test("só o nome que falta no serviço é marcado como texto do app")
    func generatedNames() async throws {
        let (c, http, _) = await make()
        http.on("\(Self.g)/me/chats?$expand=members&$top=50", body: #"{"value":[{"id":"a","chatType":"meeting","members":[]},{"id":"b","topic":"Reunião","chatType":"meeting","members":[]}]}"#)
        http.on("\(Self.g)/me/joinedTeams", body: #"{"value":[{"id":"t1"},{"id":"t2","displayName":"Equipe"}]}"#)
        http.on("\(Self.g)/teams/t1/channels", body: #"{"value":[{"id":"c"}]}"#)
        http.on("\(Self.g)/teams/t2/channels", body: #"{"value":[{"id":"d","displayName":"Canal"}]}"#)
        let found = Dictionary(uniqueKeysWithValues: try await c.listConversations().map { ($0.id, $0) })
        #expect(found["a"]?.title == "Reunião" && found["a"]?.appTitle?.key == "teams.meeting")
        #expect(found["b"]?.title == "Reunião" && found["b"]?.appTitle == nil)
        #expect(found["c"]?.appTitle?.key == "teams.channel" && found["c"]?.appDetail?.key == "teams.team")
        #expect(found["d"]?.title == "Canal" && found["d"]?.appTitle == nil && found["d"]?.appDetail == nil)
        let known = c.message(["id": "1", "from": ["user": ["displayName": "Desconhecido"]]], conversation: "a", myID: nil)
        #expect(known?.author == "Desconhecido" && known?.appAuthor == nil)
        #expect(c.message(["id": "2"], conversation: "a", myID: nil)?.appAuthor?.key == "teams.unknownAuthor")
    }

    func chatB() -> Conversation { Conversation(id: "19:chat-b@thread.v2", kind: .chat, title: "Projeto Portal") }
    func channel() -> Conversation { Conversation(id: "19:canal-geral@thread.tacv2", kind: .channel, title: "Geral", detail: "Equipe Exemplo", teamID: "team-1") }

    // MARK: Sessão

    @Test func missingRegistrationExplainsAndMakesNoRequest() async {
        let (c, http, tokens) = await make(clientID: "")
        guard case .error(let e) = await c.testConnection() else { Issue.record("esperava erro"); return }
        #expect(e.code == "teams-registration")
        #expect(e.message.contains("Registro do aplicativo ausente"))
        #expect(http.requests.isEmpty)
        #expect(tokens.configured == nil)
    }

    @Test func invalidClientIDIsRejected() async {
        let (c, http, _) = await make(clientID: "não-é-um-guid")
        guard case .error = await c.testConnection() else { Issue.record("esperava erro"); return }
        #expect(http.requests.isEmpty)
    }

    @Test func readyUsesBearerOnlyInHeader() async {
        let (c, http, tokens) = await make()
        guard case .ready(let d) = await c.testConnection() else { Issue.record("esperava pronto"); return }
        #expect(d.account == "pessoa@exemplo.test")
        #expect(tokens.configured?.1 == "organizations")
        #expect(http.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer token-ficticio")
        #expect(http.requests.allSatisfy { !($0.url?.absoluteString.contains("token") ?? true) })
    }

    @Test func sessionStates() async {
        let (c, _, tokens) = await make()
        tokens.account = nil
        #expect(await c.testConnection() == .loginRequired)
        tokens.account = DelegatedAccount(username: "x")
        tokens.tokenError = .interactionRequired
        #expect(await c.testConnection() == .sessionExpired)
        tokens.tokenError = .policyBlocked("Bloqueado por política de acesso condicional.")
        guard case .insufficientPermission = await c.testConnection() else { Issue.record("esperava permissão insuficiente"); return }
    }

    @Test func connectSignsInWithoutAdminOnlyScopes() async {
        let (c, _, tokens) = await make()
        tokens.account = nil
        guard case .ready = await c.connect() else { Issue.record("esperava pronto"); return }
        #expect(tokens.signInScopes.contains("Chat.ReadWrite"))
        #expect(!tokens.signInScopes.contains("ChannelMessage.Read.All"))
    }

    @Test func disconnectRemovesTheAppAccount() async {
        let (c, _, tokens) = await make()
        #expect(await c.disconnect() == .disconnected)
        #expect(tokens.signedOut)
    }

    // MARK: Conversas e mensagens

    func conversationsResponses(_ http: FakeHTTPClient) {
        http.on("\(Self.g)/me/chats?$expand=members&$top=50", fixture: "chats-1")
        http.on("\(Self.g)/me/chats?$expand=members&$top=50&$skiptoken=PAGE2", fixture: "chats-2")
        http.on("\(Self.g)/me/joinedTeams", fixture: "teams")
        http.on("\(Self.g)/teams/team-1/channels", fixture: "channels")
    }

    @Test func conversationsFollowPagingAndDeduplicate() async throws {
        let (c, http, _) = await make()
        conversationsResponses(http)
        _ = await c.testConnection()
        let list = try await c.listConversations()
        #expect(list.filter { $0.kind == .chat }.map(\.id) == ["19:chat-b@thread.v2", "19:chat-a@unq.gbl.spaces", "19:chat-c@thread.v2"])
        #expect(list.first { $0.id == "19:chat-a@unq.gbl.spaces" }?.title == "Colega Um")
        #expect(list.first { $0.id == "19:chat-b@thread.v2" }?.detail == "Colega Um, Colega Dois")
        let ch = try #require(list.first { $0.kind == .channel })
        #expect(ch.title == "Geral")
        #expect(ch.detail == "Equipe Exemplo")
        #expect(ch.teamID == "team-1")
    }

    @Test func nextLinkOutsideGraphIsNotFollowed() async throws {
        let (c, http, _) = await make()
        http.on("\(Self.g)/me/chats?$expand=members&$top=50",
                body: #"{"@odata.nextLink":"https://evil.example.com/steal","value":[]}"#)
        http.on("\(Self.g)/me/joinedTeams", body: #"{"value":[]}"#)
        _ = try await c.listConversations()
        #expect(!http.requests.contains { $0.url?.host == "evil.example.com" })
    }

    @Test func messagesAreNormalizedToPlainTextWithMentions() async throws {
        let (c, http, _) = await make()
        http.on("\(Self.g)/chats/19:chat-b@thread.v2/messages?$top=50", fixture: "chat-b-messages")
        _ = await c.testConnection()
        let messages = try await c.messages(in: chatB())
        #expect(messages.map(\.id) == ["1000", "1001"])
        #expect(messages[1].text == "Oi Pessoa Teste, pode revisar o PR & a issue?")
        #expect(messages[1].mentionsMe)
        #expect(!messages[0].mentionsMe)
        #expect(messages[1].author == "Colega Um")
    }

    @Test func channelMessagesWithoutAdminConsentAreExplained() async throws {
        let (c, http, tokens) = await make()
        tokens.deniedScopes = ["ChannelMessage.Read.All"]
        await #expect {
            try await c.messages(in: channel())
        } throws: { error in
            guard case WorkError.notPermitted(let m) = error else { return false }
            return m.contains("administrador")
        }
        #expect(http.requests.isEmpty)
        tokens.deniedScopes = []
        http.on("\(Self.g)/teams/team-1/channels/19:canal-geral@thread.tacv2/messages?$top=50", status: 403, fixture: "error-consent")
        await #expect(throws: WorkError.self) { try await c.messages(in: channel()) }
    }

    @Test func policyAndThrottlingAreNormalized() async throws {
        let (c, http, _) = await make()
        http.on("\(Self.g)/chats/19:chat-b@thread.v2/messages?$top=50", status: 403, fixture: "error-policy")
        await #expect(throws: WorkError.self) { try await c.messages(in: chatB()) }
        http.on("\(Self.g)/chats/19:chat-b@thread.v2/messages?$top=50", status: 429, headers: ["Retry-After": "12"])
        await #expect {
            try await c.messages(in: chatB())
        } throws: { error in
            guard case WorkError.failed(let e) = error else { return false }
            return e.code == "teams-throttled" && e.message.contains("12")
        }
    }

    @Test func sendInChatPostsTextBodyAsJSON() async throws {
        let (c, http, _) = await make()
        let text = "Revisando \"agora\" <b>já</b>"
        http.on("\(Self.g)/chats/19:chat-b@thread.v2/messages", method: "POST", status: 201, fixture: "sent")
        let sent = try await c.send(text, in: chatB(), replyTo: nil)
        #expect(sent.id == "1002")
        let request = try #require(http.requests.first { $0.httpMethod == "POST" })
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let json = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        let body = json["body"] as! [String: String]
        #expect(body["contentType"] == "text")
        #expect(body["content"] == text)
    }

    @Test func replyInChannelThreadUsesRepliesEndpoint() async throws {
        let (c, http, _) = await make()
        let root = TeamsMessage(id: "2001", conversationID: channel().id, author: "Colega Dois", text: "Deploy")
        http.on("\(Self.g)/teams/team-1/channels/19:canal-geral@thread.tacv2/messages/2001/replies", method: "POST", status: 201, fixture: "sent")
        http.on("\(Self.g)/teams/team-1/channels/19:canal-geral@thread.tacv2/messages/2001/replies?$top=50", fixture: "replies")
        _ = try await c.send("Combinado", in: channel(), replyTo: root)
        let replies = try await c.replies(to: root, in: channel())
        #expect(replies.first?.replyToID == "2001")
    }

    @Test func findSentReconcilesByAuthorTextAndTime() async throws {
        let (c, http, _) = await make()
        _ = await c.testConnection()
        let root = TeamsMessage(id: "2001", conversationID: channel().id, author: "Colega Dois", text: "Deploy")
        http.on("\(Self.g)/teams/team-1/channels/19:canal-geral@thread.tacv2/messages/2001/replies?$top=50", fixture: "replies")
        let since = try Date("2026-12-02T12:00:00Z", strategy: .iso8601)
        #expect(try await c.findSent("Combinado", in: channel(), replyTo: root, since: since)?.id == "2002")
        #expect(try await c.findSent("Outra coisa", in: channel(), replyTo: root, since: since) == nil)
        #expect(try await c.findSent("Combinado", in: channel(), replyTo: root, since: since.addingTimeInterval(3600)) == nil)
    }

    @Test func inboxListsMentionsOfMeOnce() async throws {
        let (c, http, _) = await make()
        conversationsResponses(http)
        http.on("\(Self.g)/chats/19:chat-b@thread.v2/messages?$top=50", fixture: "chat-b-messages")
        http.on("\(Self.g)/chats/19:chat-a@unq.gbl.spaces/messages?$top=50", body: #"{"value":[]}"#)
        http.on("\(Self.g)/chats/19:chat-c@thread.v2/messages?$top=50", fixture: "chat-b-messages")
        _ = await c.testConnection()
        let items = try await c.inboxItems()
        #expect(items.count == 2)
        #expect(items.allSatisfy { $0.kind == .mention })
        #expect(Set(items.map(\.id)).count == 2)
        #expect(items.first?.detail.contains("Colega Um") == true)
    }
}
