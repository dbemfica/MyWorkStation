import Foundation
import Domain
import Application

/// Cliente mínimo do Microsoft Graph v1.0. O token vai só no cabeçalho Authorization e
/// não aparece em URLs, erros ou diagnósticos.
struct GraphClient: Sendable {
    static let base = "https://graph.microsoft.com/v1.0"
    let http: any HTTPClient
    let tokens: any AccessTokenProvider

    static func segment(_ id: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        return id.addingPercentEncoding(withAllowedCharacters: allowed) ?? id
    }

    func get(_ pathAndQuery: String, scopes: [String]) async throws -> JSONValue {
        try await request("GET", URL(string: Self.base + pathAndQuery)!, body: nil, scopes: scopes)
    }

    /// Lê todas as páginas (`@odata.nextLink`) até `maxPages`, só dentro do host do Graph.
    func list(_ pathAndQuery: String, scopes: [String], maxPages: Int = 5) async throws -> [JSONValue] {
        var items: [JSONValue] = []
        var next: URL? = URL(string: Self.base + pathAndQuery)
        var pages = 0
        while let url = next, pages < maxPages {
            let page = try await request("GET", url, body: nil, scopes: scopes)
            items += page["value"]?.array ?? []
            pages += 1
            next = page["@odata.nextLink"]?.string.flatMap(URL.init(string:))
            if let n = next, n.scheme != "https" || n.host != "graph.microsoft.com" { next = nil }
        }
        return items
    }

    func post(_ path: String, json: [String: Any], scopes: [String]) async throws -> JSONValue {
        let body = try JSONSerialization.data(withJSONObject: json)
        return try await request("POST", URL(string: Self.base + path)!, body: body, scopes: scopes)
    }

    private func request(_ method: String, _ url: URL, body: Data?, scopes: [String]) async throws -> JSONValue {
        let token: String
        do { token = try await tokens.token(scopes: scopes) } catch let e as TokenError { throw Self.workError(e) }
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await http.send(req)
        guard (200..<300).contains(response.statusCode) else {
            throw Self.httpError(status: response.statusCode, data: data, retryAfter: response.value(forHTTPHeaderField: "Retry-After"))
        }
        if data.isEmpty { return .null }
        do { return try JSONValue.parse(data) } catch {
            throw WorkError.failed(NormalizedError(code: "teams-parse", message: AppText("adapters.unexpectedResponseFromMicrosoftGraph", "Resposta inesperada do Microsoft Graph.")))
        }
    }

    static func workError(_ e: TokenError) -> WorkError {
        switch e {
        case .consentRequired(let scope):
            return .notPermitted(AppText("adapters.readingThisRequiresTheScopePermission", "Esta leitura requer a permissão \(scope), que precisa de consentimento do administrador do locatário.", TokenError.scopeText(scope)))
        case .policyBlocked(let m): return .notPermitted(m)
        case .noAccount, .interactionRequired, .cancelled:
            return .failed(NormalizedError(code: "teams-session", message: AppText("adapters.theMicrosoftSessionExpiredOrWas", "A sessão Microsoft expirou ou foi encerrada."),
                                           recovery: AppText("adapters.useReconnectInSettings", "Use Reconectar em Configurações.")))
        case .registrationMissing:
            return .failed(NormalizedError(code: "teams-registration", message: AppText("adapters.appRegistrationMissing", "Registro do aplicativo ausente.")))
        case .failed(let n): return .failed(n)
        }
    }

    static func httpError(status: Int, data: Data, retryAfter: String?) -> WorkError {
        let json = try? JSONValue.parse(data)
        let message = json?["error"]?["message"]?.string ?? ""
        let lower = message.lowercased()
        switch status {
        case 401:
            return workError(.interactionRequired)
        case 403:
            if lower.contains("conditional access") || lower.contains("policy") || lower.contains("blocked") {
                return .notPermitted(AppText("adapters.blockedByAnOrganizationPolicyConditional", "Bloqueado por uma política da organização (acesso condicional ou política do Teams)."))
            }
            if lower.contains("consent") || lower.contains("scope") || lower.contains("permission") {
                return .notPermitted(AppText("adapters.permissionIsMissingForThisAction", "Falta permissão para esta ação; ela pode exigir consentimento do administrador do locatário."))
            }
            return .notPermitted(AppText("adapters.youDontHavePermissionForThisConversation", "Sem permissão para esta conversa."))
        case 404:
            return .failed(NormalizedError(code: "teams-not-found", message: AppText("adapters.conversationOrMessageNotFound", "Conversa ou mensagem não encontrada.")))
        case 429, 503:
            return .failed(NormalizedError(code: "teams-throttled", message: .joined([AppText("teams.throttled", "O Microsoft Graph limitou as requisições."), .retryIn(retryAfter)])))
        default:
            let detail = message.isEmpty ? "HTTP \(status)" : DiagnosticRedactor.redact(message)
            return .failed(NormalizedError(code: "teams-error", message: AppText("adapters.microsoftGraphErrorDetail", "Falha no Microsoft Graph: \(detail)", detail)))
        }
    }

    /// Converte o corpo HTML do Teams em texto simples.
    static func plainText(_ body: JSONValue?) -> String {
        let content = body?["content"]?.string ?? ""
        guard body?["contentType"]?.string == "html" else { return content.trimmingCharacters(in: .whitespacesAndNewlines) }
        return HTMLText.plain(content)
    }
}
