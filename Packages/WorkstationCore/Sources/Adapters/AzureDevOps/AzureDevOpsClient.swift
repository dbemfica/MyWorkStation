import Foundation
import Domain
import Application

/// Escopos do PAT citados nas mensagens quando falta permissão.
enum AzureScope: String, Sendable {
    case project = "Project and Team"
    case work = "Work Items"
    case code = "Code"
    case build = "Build"
}

/// Falha da API antes de virar estado de conexão ou `WorkError`.
enum AzureFailure: Error, Equatable {
    /// O serviço não reconheceu o PAT: 401, 203, redirecionamento ao login ou página HTML.
    case signIn
    case http(status: Int, message: String, retryAfter: String?)
    case offline
    case unreadable
}

/// Cliente mínimo da API REST do Azure DevOps (7.1). O PAT vai só no cabeçalho Authorization
/// e não aparece em URLs, erros ou diagnósticos.
struct AzureDevOpsClient: Sendable {
    static let timeout: Double = 30
    static let version = "7.1"

    let http: any HTTPClient
    let organization: String
    let pat: String

    static func encode(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? ""
    }

    /// `path` já vem codificado. `isWrite` marca pedidos cujo resultado fica desconhecido se a conexão cair.
    func data(_ method: String, _ path: String, query: [(String, String)] = [], body: JSONValue? = nil,
              contentType: String = "application/json", accept: String = "application/json", version: String = Self.version,
              isWrite: Bool = false) async throws -> Data {
        let items = query.map { "\($0.0)=\(Self.encode($0.1))" } + ["api-version=\(version)"]
        guard let url = URL(string: "\(organization)/\(path)?\(items.joined(separator: "&"))") else { throw AzureFailure.unreadable }
        var request = URLRequest(url: url, timeoutInterval: Self.timeout)
        request.httpMethod = method
        request.setValue("Basic \(Data(":\(pat)".utf8).base64EncodedString())", forHTTPHeaderField: "Authorization")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = try body.data()
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        let data: Data, response: HTTPURLResponse
        do {
            (data, response) = try await http.send(request)
        } catch let e as URLError {
            if e.code == .cancelled { throw CancellationError() }
            if isWrite, e.code == .timedOut || e.code == .networkConnectionLost { throw CommandError.timedOut(seconds: Self.timeout) }
            throw AzureFailure.offline
        }
        let isHTML = response.value(forHTTPHeaderField: "Content-Type")?.lowercased().hasPrefix("text/html") == true
        if response.statusCode == 401 || response.statusCode == 203 || (300..<400).contains(response.statusCode)
            || (isHTML && response.statusCode < 400) { throw AzureFailure.signIn }
        guard (200..<300).contains(response.statusCode) else {
            throw AzureFailure.http(status: response.statusCode, message: (try? JSONValue.parse(data))?["message"]?.string ?? "",
                                    retryAfter: response.value(forHTTPHeaderField: "Retry-After"))
        }
        return data
    }

    func json(_ method: String, _ path: String, query: [(String, String)] = [], body: JSONValue? = nil,
              contentType: String = "application/json", version: String = Self.version, isWrite: Bool = false) async throws -> JSONValue {
        let data = try await data(method, path, query: query, body: body, contentType: contentType, version: version, isWrite: isWrite)
        if data.isEmpty { return .null }
        guard let json = try? JSONValue.parse(data) else { throw AzureFailure.unreadable }
        return json
    }
}
