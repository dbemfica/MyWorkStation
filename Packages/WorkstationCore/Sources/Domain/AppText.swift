/// Texto escrito pelo app que nasce fora das telas. Leva a chave e os parâmetros, para a apresentação mostrar no
/// idioma da interface, e o texto fonte em português, que é o que fica salvo, entra na busca e vai aos agentes.
public struct AppText: Hashable, Sendable, Codable, CustomStringConvertible {
    public indirect enum Argument: Hashable, Sendable, Codable {
        case text(String)
        case count(Int)
        case nested(AppText)
    }

    /// Chave do catálogo do app; vazia quando o texto é externo e aparece como veio.
    public let key: String
    public let source: String
    public let arguments: [Argument]

    /// - Parameter arguments: na ordem dos parâmetros do catálogo.
    public init(_ key: String, _ source: String, _ arguments: any AppTextArgument...) {
        self.key = key
        self.source = source
        self.arguments = arguments.map(\.appTextArgument)
    }

    /// Detalhe de provedor, CLI ou sistema, já sem dados sensíveis.
    public static func verbatim(_ text: String) -> AppText { AppText("", text) }

    public var description: String { source }
}

public protocol AppTextArgument: Sendable { var appTextArgument: AppText.Argument { get } }
extension String: AppTextArgument { public var appTextArgument: AppText.Argument { .text(self) } }
extension Int: AppTextArgument { public var appTextArgument: AppText.Argument { .count(self) } }
extension AppText: AppTextArgument { public var appTextArgument: AppText.Argument { .nested(self) } }
