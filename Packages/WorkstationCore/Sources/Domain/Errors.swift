import Foundation

/// Erro normalizado e sem credenciais, exibível ao usuário.
public struct NormalizedError: Hashable, Sendable, Codable, Error {
    public var code: String
    public private(set) var message: String
    public private(set) var recovery: String?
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

    /// O que mostrar: o texto do app ou, em erro externo e antigo, a mensagem como veio.
    public var shownMessage: AppText { messageText ?? .verbatim(message) }
    public var shownRecovery: AppText? { recoveryText ?? recovery.map { .verbatim($0) } }
    public var shownText: AppText { .joined([shownMessage, shownRecovery]) }

    /// O mesmo erro com `transform` em cada trecho, inclusive nos parâmetros dos textos estruturados.
    /// É o único jeito de mudar a mensagem: assim nada sensível sobra na versão estruturada.
    public func mapping(_ transform: (String) -> String) -> NormalizedError {
        var copy = self
        copy.message = transform(message)
        copy.recovery = recovery.map(transform)
        copy.messageText = messageText?.mapping(transform)
        copy.recoveryText = recoveryText?.mapping(transform)
        return copy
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

/// Erro cujo texto é do app.
public protocol AppTextError: LocalizedError {
    var text: AppText { get }
}

extension AppTextError {
    public var errorDescription: String? { text.source }
}
