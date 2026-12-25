/// Erro normalizado e sem credenciais, exibível ao usuário.
public struct NormalizedError: Hashable, Sendable, Codable, Error {
    public var code: String
    public var message: String
    public var recovery: String?
    public init(code: String, message: String, recovery: String? = nil) {
        self.code = code
        self.message = message
        self.recovery = recovery
    }
}
