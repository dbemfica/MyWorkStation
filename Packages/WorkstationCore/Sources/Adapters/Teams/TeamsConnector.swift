import Foundation
import Domain
import Application

/// Conector Microsoft Teams via Microsoft Graph v1.0 com login delegado (MSAL, cliente público,
/// sem segredo). Exige um registro de aplicativo do locatário; sem ele fica indisponível com explicação.
public final class TeamsConnector: WorkstationConnector, ConnectorConfigurable, MessagingPort, InboxSourcePort, @unchecked Sendable {
    public let descriptor = ConnectorDescriptors.teams

    /// Permissões delegadas pedidas no login (nenhuma exige consentimento do administrador).
    public static let baseScopes = ["User.Read", "Chat.ReadWrite", "Team.ReadBasic.All", "Channel.ReadBasic.All", "ChannelMessage.Send"]
    /// Ler mensagens de canais exige consentimento do administrador; pedido só ao abrir um canal.
    public static let channelReadScopes = ["ChannelMessage.Read.All"]

    let graph: GraphClient
    private let tokens: any AccessTokenProvider
    private let defaults: [String: String]
    private let lock = NSLock()
    private var clientID = ""
    private var tenant = "organizations"
    private var me: (id: String, username: String)?

    public init(http: any HTTPClient = URLSessionHTTPClient.isolated(), tokens: any AccessTokenProvider, defaults: [String: String] = [:]) {
        self.graph = GraphClient(http: http, tokens: tokens)
        self.tokens = tokens
        self.defaults = defaults
        clientID = defaults["clientID"] ?? ""
        tenant = defaults["tenant"]?.nonEmpty ?? "organizations"
    }

    // MARK: Configuração

    public var configurationFields: [ConnectorConfigurationField] {
        [ConnectorConfigurationField(key: "clientID", label: AppText("adapters.applicationClientId", "ID do aplicativo (cliente)"),
                                     help: AppText("adapters.yourTenantsPublicAppRegistrationIn", "Registro de aplicativo público do seu locatário no Microsoft Entra ID, com redirecionamento msauth.local.myworkstation.app://auth. Não é um segredo."),
                                     placeholder: .verbatim("00000000-0000-0000-0000-000000000000"), kind: .text),
         ConnectorConfigurationField(key: "tenant", label: AppText("adapters.tenant", "Locatário"),
                                     help: AppText("adapters.organizationsTheTenantIdOrThe", "organizations, o ID do locatário ou o domínio (ex.: contoso.onmicrosoft.com)."),
                                     placeholder: .verbatim("organizations"), kind: .text)]
    }

    public func apply(configuration: [String: String]) async {
        lock.withLock {
            let id = configuration["clientID"]?.trimmingCharacters(in: .whitespaces) ?? ""
            clientID = id.isEmpty ? (defaults["clientID"] ?? "") : id
            let t = configuration["tenant"]?.trimmingCharacters(in: .whitespaces) ?? ""
            tenant = t.isEmpty ? (defaults["tenant"]?.nonEmpty ?? "organizations") : t
            me = nil
        }
    }

    static func isValidClientID(_ id: String) -> Bool {
        id.wholeMatch(of: /[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/) != nil
    }

    static func isValidTenant(_ t: String) -> Bool {
        t == "organizations" || isValidClientID(t) || t.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9\-]{0,62}(\.[A-Za-z0-9][A-Za-z0-9\-]{0,62})+/) != nil
    }

    private var registration: (clientID: String, tenant: String) { lock.withLock { (clientID, tenant) } }

    private func registrationError() -> ConnectionState? {
        let (id, t) = registration
        if id.isEmpty {
            return .error(NormalizedError(code: "teams-registration",
                                          message: AppText("adapters.appRegistrationMissingTeamsNeedsA", "Registro do aplicativo ausente: o Teams precisa de um aplicativo público registrado no seu locatário Microsoft Entra ID."),
                                          recovery: AppText("adapters.enterTheApplicationIdUnderAdvanced", "Informe o ID do aplicativo em Avançado. Nenhum segredo de cliente é usado.")))
        }
        if !Self.isValidClientID(id) {
            return .error(NormalizedError(code: "teams-registration", message: AppText("adapters.invalidApplicationIdUseTheRegistrations", "ID do aplicativo inválido: use o GUID do registro.")))
        }
        if !Self.isValidTenant(t) {
            return .error(NormalizedError(code: "teams-registration", message: AppText("adapters.invalidTenant", "Locatário inválido.")))
        }
        return nil
    }

    // MARK: Ciclo de vida

    public func checkPrerequisites() async -> ConnectionState {
        if let e = registrationError() { return e }
        let (id, t) = registration
        do { try await tokens.configure(clientID: id, tenant: t) } catch {
            return .error(NormalizedError(code: "teams-msal", message: AppText("adapters.couldntPrepareTheMicrosoftSignIn", "Não foi possível preparar o login Microsoft."),
                                          recovery: .verbatim(DiagnosticRedactor.redact(String(describing: error)))))
        }
        return .checking
    }

    public func currentState() async -> ConnectionState {
        if let e = registrationError() { return e }
        guard await tokens.currentAccount() != nil else { return .loginRequired }
        do {
            let user = try await loadMe()
            let (_, t) = registration
            return .ready(ConnectionDetails(account: user.username, host: "graph.microsoft.com", organization: t == "organizations" ? nil : t))
        } catch let e as TokenError {
            return Self.state(for: e)
        } catch WorkError.failed(let n) where n.code == "teams-session" {
            return .sessionExpired
        } catch WorkError.notPermitted(let m) {
            return .insufficientPermission(m)
        } catch WorkError.failed(let n) {
            return .error(n)
        } catch let e as URLError where [.notConnectedToInternet, .networkConnectionLost, .timedOut].contains(e.code) {
            return .offline(lastSync: nil)
        } catch {
            return .error(NormalizedError(code: "teams-error", message: DiagnosticRedactor.redact(String(describing: error))))
        }
    }

    static func state(for e: TokenError) -> ConnectionState {
        switch e {
        case .noAccount, .cancelled: .loginRequired
        case .interactionRequired: .sessionExpired
        case .consentRequired(let s): .insufficientPermission(AppText("adapters.theSPermissionNeedsAdministratorConsent", "A permissão \(s) precisa de consentimento do administrador.", TokenError.scopeText(s)))
        case .policyBlocked(let m): .insufficientPermission(m)
        case .registrationMissing: .error(NormalizedError(code: "teams-registration", message: AppText("adapters.appRegistrationMissing", "Registro do aplicativo ausente.")))
        case .failed(let n): .error(n)
        }
    }

    public func connect() async -> ConnectionState {
        let pre = await checkPrerequisites()
        guard pre == .checking else { return pre }
        do {
            _ = try await tokens.signIn(scopes: Self.baseScopes)
        } catch let e as TokenError {
            return Self.state(for: e)
        } catch {
            return .error(NormalizedError(code: "teams-msal", message: DiagnosticRedactor.redact(String(describing: error))))
        }
        return await currentState()
    }

    public func testConnection() async -> ConnectionState {
        let pre = await checkPrerequisites()
        return pre == .checking ? await currentState() : pre
    }

    public func reconnect() async -> ConnectionState { await connect() }

    /// Remove a conta do cache do próprio app (MSAL). Não altera outros apps nem o Teams.
    public func disconnect() async -> ConnectionState {
        await tokens.signOut()
        lock.withLock { me = nil }
        return .disconnected
    }

    public func capabilities() async -> [Capability: CapabilityStatus] {
        [.messaging: .available, .notifications: .available]
    }

    // MARK: Mensagens

    private func loadMe() async throws -> (id: String, username: String) {
        if let me = lock.withLock({ me }) { return me }
        let json = try await graph.get("/me?$select=id,displayName,userPrincipalName", scopes: Self.baseScopes)
        guard let id = json["id"]?.string else {
            throw WorkError.failed(NormalizedError(code: "teams-parse", message: AppText("adapters.unexpectedResponseFromMicrosoftGraph", "Resposta inesperada do Microsoft Graph.")))
        }
        let user = (id, json["userPrincipalName"]?.string ?? json["displayName"]?.string ?? id)
        lock.withLock { me = user }
        return user
    }

    public func listConversations() async throws -> [Conversation] {
        let myID = try? await loadMe().id
        var seen = Set<String>()
        var chats: [Conversation] = []
        for c in try await graph.list("/me/chats?$expand=members&$top=50", scopes: Self.baseScopes, maxPages: 3) {
            guard let id = c["id"]?.string, seen.insert(id).inserted else { continue }
            let others = (c["members"]?.array ?? []).filter { $0["userId"]?.string != myID }.compactMap { $0["displayName"]?.string }
            let topic = c["topic"]?.string?.nonEmpty
            let type = c["chatType"]?.string
            let title: AppText = if let topic { .verbatim(topic) }
                else if !others.isEmpty { .verbatim(others.joined(separator: ", ")) }
                else if type == "meeting" { AppText("teams.meeting", "Reunião") }
                else { .verbatim("Chat") }
            chats.append(Conversation(id: id, kind: .chat, title: title,
                                      detail: topic != nil && !others.isEmpty ? .verbatim(others.joined(separator: ", ")) : nil,
                                      lastActivity: GitHubConnector.date(c["lastUpdatedDateTime"]),
                                      url: c["webUrl"]?.string.flatMap(URL.init(string:))))
        }
        chats.sort { ($0.lastActivity ?? .distantPast) > ($1.lastActivity ?? .distantPast) }
        var channels: [Conversation] = []
        for team in try await graph.list("/me/joinedTeams", scopes: Self.baseScopes) {
            guard let teamID = team["id"]?.string else { continue }
            let teamName = team["displayName"]?.string.map { AppText.verbatim($0) } ?? AppText("teams.team", "Equipe")
            let list = (try? await graph.list("/teams/\(GraphClient.segment(teamID))/channels", scopes: Self.baseScopes)) ?? []
            for ch in list {
                guard let id = ch["id"]?.string, seen.insert(id).inserted else { continue }
                channels.append(Conversation(id: id, kind: .channel, title: ch["displayName"]?.string.map { .verbatim($0) } ?? AppText("teams.channel", "Canal"), detail: teamName,
                                             teamID: teamID, url: ch["webUrl"]?.string.flatMap(URL.init(string:))))
            }
        }
        return chats + channels
    }

    private func basePath(_ c: Conversation) throws -> String {
        switch c.kind {
        case .chat: return "/chats/\(GraphClient.segment(c.id))"
        case .channel:
            guard let team = c.teamID else {
                throw WorkError.failed(NormalizedError(code: "teams-not-found", message: AppText("adapters.theChannelsTeamWasntFound", "Equipe do canal não encontrada.")))
            }
            return "/teams/\(GraphClient.segment(team))/channels/\(GraphClient.segment(c.id))"
        }
    }

    private func readScopes(_ c: Conversation) -> [String] { c.kind == .channel ? Self.channelReadScopes : Self.baseScopes }

    func message(_ m: JSONValue, conversation: String, myID: String?) -> TeamsMessage? {
        guard let id = m["id"]?.string, (m["messageType"]?.string ?? "message") == "message" else { return nil }
        let user = m["from"]?["user"]
        let mentions = (m["mentions"]?.array ?? []).compactMap { $0["mentioned"]?["user"]?["id"]?.string }
        return TeamsMessage(id: id, conversationID: conversation,
                            author: user?["displayName"]?.string.map { .verbatim($0) } ?? AppText("teams.unknownAuthor", "Desconhecido"),
                            authorID: user?["id"]?.string, text: GraphClient.plainText(m["body"]),
                            date: GitHubConnector.date(m["createdDateTime"]), replyToID: m["replyToId"]?.string,
                            mentionsMe: myID.map(mentions.contains) ?? false, url: m["webUrl"]?.string.flatMap(URL.init(string:)))
    }

    private func sorted(_ list: [TeamsMessage]) -> [TeamsMessage] {
        list.sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
    }

    public func messages(in conversation: Conversation) async throws -> [TeamsMessage] {
        let path = try basePath(conversation) + "/messages?$top=50"
        let raw = try await graph.list(path, scopes: readScopes(conversation), maxPages: 1)
        let myID = try? await loadMe().id
        return sorted(raw.compactMap { message($0, conversation: conversation.id, myID: myID) })
    }

    public func replies(to root: TeamsMessage, in conversation: Conversation) async throws -> [TeamsMessage] {
        guard conversation.kind == .channel else { return [] }
        let path = try basePath(conversation) + "/messages/\(GraphClient.segment(root.id))/replies?$top=50"
        let raw = try await graph.list(path, scopes: readScopes(conversation), maxPages: 1)
        let myID = try? await loadMe().id
        return sorted(raw.compactMap { message($0, conversation: conversation.id, myID: myID) })
    }

    public func send(_ text: String, in conversation: Conversation, replyTo: TeamsMessage?) async throws -> TeamsMessage {
        let content = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { throw WorkError.notPermitted(AppText("adapters.theMessageIsEmpty", "A mensagem está vazia.")) }
        var path = try basePath(conversation) + "/messages"
        if let replyTo {
            guard conversation.kind == .channel else { throw WorkError.notPermitted(AppText("adapters.threadedRepliesExistOnlyInChannels", "Respostas em thread existem só em canais.")) }
            path += "/\(GraphClient.segment(replyTo.id))/replies"
        }
        // Texto do usuário vai como valor JSON (contentType text), sem interpolação em HTML.
        let json = try await graph.post(path, json: ["body": ["contentType": "text", "content": content]], scopes: Self.baseScopes)
        let myID = try? await loadMe().id
        guard let sent = message(json, conversation: conversation.id, myID: myID) else {
            throw WorkError.failed(NormalizedError(code: "teams-parse", message: AppText("adapters.unexpectedResponseFromMicrosoftGraph", "Resposta inesperada do Microsoft Graph.")))
        }
        return sent
    }

    public func findSent(_ text: String, in conversation: Conversation, replyTo: TeamsMessage?, since: Date) async throws -> TeamsMessage? {
        let myID = try await loadMe().id
        let content = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = if let replyTo { try await replies(to: replyTo, in: conversation) } else { try await messages(in: conversation) }
        return list.last { $0.authorID == myID && $0.text == content && ($0.date ?? .distantPast) >= since }
    }

    // MARK: Entrada

    /// Menções ao usuário nas conversas mais recentes. Canais sem consentimento são ignorados.
    public func inboxItems() async throws -> [InboxItem] {
        let conversations = try await listConversations()
        var items: [InboxItem] = []
        var seen = Set<String>()
        for conversation in conversations.filter({ $0.kind == .chat }).prefix(10) + conversations.filter({ $0.kind == .channel }).prefix(5) {
            guard let messages = try? await messages(in: conversation) else { continue }
            for m in messages where m.mentionsMe {
                let id = "teams:mention:\(conversation.id):\(m.id)"
                guard seen.insert(id).inserted else { continue }
                let place = conversation.kind == .channel ? "\(conversation.detail ?? "Equipe") › \(conversation.title)" : conversation.title
                items.append(InboxItem(id: id, source: descriptor.id, kind: .mention, title: String(m.text.prefix(140)),
                                       detail: AppText("adapters.mentionByAuthorPlace", "Menção de \(m.author) · \(place)", m.author, place), url: m.url ?? conversation.url, date: m.date))
            }
        }
        return items
    }
}
