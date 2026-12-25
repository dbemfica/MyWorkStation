import Foundation
import Domain
import Application
import Adapters

/// Microsoft Graph simulado, usado somente com `-uiTesting`: dados fictícios em memória,
/// sem rede, para validar a tela do Teams, a confirmação e a Entrada.
final class SimulatedGraphHTTP: HTTPClient, @unchecked Sendable {
    private let lock = NSLock()
    private var chatMessages: [String: [[String: Any]]] = [
        "19:sim-portal@thread.v2": [
            ["id": "s1", "messageType": "message", "createdDateTime": "2026-12-02T10:00:00Z",
             "from": ["user": ["id": "u-colega", "displayName": "Colega simulado"]],
             "body": ["contentType": "html", "content": "<p>Bom dia, <at id=\"0\">Pessoa simulada</at>! Pode revisar o PR?</p>"],
             "mentions": [["id": 0, "mentionText": "Pessoa simulada", "mentioned": ["user": ["id": "u-sim", "displayName": "Pessoa simulada"]]]]],
        ],
        "19:sim-geral@thread.tacv2": [
            ["id": "c1", "messageType": "message", "createdDateTime": "2026-12-02T09:00:00Z",
             "from": ["user": ["id": "u-colega", "displayName": "Colega simulado"]],
             "body": ["contentType": "text", "content": "Deploy simulado agendado para hoje"], "mentions": []],
        ],
    ]
    private var replies: [String: [[String: Any]]] = [:]
    private var counter = 100

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        let path = url.path.replacingOccurrences(of: "/v1.0", with: "")
        let body: Any = lock.withLock { () -> Any in
            if request.httpMethod == "POST" {
                let json = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any]
                let content = ((json?["body"] as? [String: Any])?["content"] as? String) ?? ""
                counter += 1
                let message: [String: Any] = ["id": "n\(counter)", "messageType": "message",
                                              "createdDateTime": ISO8601DateFormatter().string(from: Date()),
                                              "from": ["user": ["id": "u-sim", "displayName": "Pessoa simulada"]],
                                              "body": ["contentType": "text", "content": content], "mentions": []]
                if path.hasSuffix("/replies") {
                    let root = path.split(separator: "/").dropLast().last.map(String.init) ?? ""
                    replies[root, default: []].append(message)
                } else if let id = Self.conversationID(path) {
                    chatMessages[id, default: []].append(message)
                }
                return message
            }
            if path == "/me" { return ["id": "u-sim", "displayName": "Pessoa simulada", "userPrincipalName": "pessoa@exemplo.test"] }
            if path == "/me/chats" {
                return ["value": [["id": "19:sim-portal@thread.v2", "topic": "Projeto simulado", "chatType": "group",
                                   "lastUpdatedDateTime": "2026-12-02T10:00:00Z",
                                   "members": [["displayName": "Pessoa simulada", "userId": "u-sim"], ["displayName": "Colega simulado", "userId": "u-colega"]]]]]
            }
            if path == "/me/joinedTeams" { return ["value": [["id": "team-sim", "displayName": "Equipe simulada"]]] }
            if path == "/teams/team-sim/channels" { return ["value": [["id": "19:sim-geral@thread.tacv2", "displayName": "Geral"]]] }
            if path.hasSuffix("/replies") {
                let root = path.split(separator: "/").dropLast().last.map(String.init) ?? ""
                return ["value": replies[root] ?? []]
            }
            if let id = Self.conversationID(path) { return ["value": Array((chatMessages[id] ?? []).reversed())] }
            return ["value": []]
        }
        let data = try JSONSerialization.data(withJSONObject: body)
        return (data, HTTPURLResponse(url: url, statusCode: request.httpMethod == "POST" ? 201 : 200, httpVersion: nil, headerFields: nil)!)
    }

    static func conversationID(_ path: String) -> String? {
        let parts = path.split(separator: "/").map { $0.removingPercentEncoding ?? String($0) }
        if parts.first == "chats", parts.count >= 2 { return parts[1] }
        if parts.first == "teams", parts.count >= 4 { return parts[3] }
        return nil
    }
}

/// Provedor de token simulado (somente `-uiTesting`). Não fala com a Microsoft.
final class SimulatedTokenProvider: AccessTokenProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var signedIn = false
    func configure(clientID: String, tenant: String) async throws {}
    func currentAccount() async -> DelegatedAccount? { lock.withLock { signedIn ? DelegatedAccount(username: "pessoa@exemplo.test") : nil } }
    func signIn(scopes: [String]) async throws -> DelegatedAccount {
        lock.withLock { signedIn = true }
        return DelegatedAccount(username: "pessoa@exemplo.test")
    }
    func token(scopes: [String]) async throws -> String {
        try lock.withLock { guard signedIn else { throw TokenError.noAccount }; return "simulado" }
    }
    func signOut() async { lock.withLock { signedIn = false } }
}
