/// Erro normalizado e sem credenciais, exibível ao usuário.
public struct NormalizedError: Hashable, Sendable, Codable, Error {
    public var code: String
    public var message: String
    public var recovery: String?
    /// Textos estruturados, quando o app escreveu a mensagem. Erros externos e antigos não têm.
    public private(set) var messageText: AppText?
    public private(set) var recoveryText: AppText?
    public init(code: String, message: String, recovery: String? = nil) {
        self.code = code
        self.message = message
        self.recovery = recovery
    }

    /// Mensagem do próprio app: `message` e `recovery` guardam o texto fonte.
    public init(code: String, message: AppText, recovery: AppText? = nil) {
        self.init(code: code, message: message.source, recovery: recovery?.source)
        messageText = message
        recoveryText = recovery
    }

    /// A identidade é o código e o texto fonte; a estrutura só serve para mostrar em outro idioma.
    public static func == (a: NormalizedError, b: NormalizedError) -> Bool {
        a.code == b.code && a.message == b.message && a.recovery == b.recovery
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(code)
        hasher.combine(message)
        hasher.combine(recovery)
    }
}
