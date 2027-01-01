import Foundation

/// Texto escrito pelo app que nasce fora das telas. Leva a chave e os parâmetros, para a apresentação mostrar no
/// idioma da interface, e o texto fonte em português, que é o que fica salvo, entra na busca e vai aos agentes.
public struct AppText: Hashable, Sendable, Codable, CustomStringConvertible {
    public indirect enum Argument: Hashable, Sendable, Codable {
        case text(String)
        case count(Int)
        case nested(AppText)
        /// Total de tokens, mostrado abreviado ("35,5 mil").
        case tokens(Int)
        /// Momento mostrado como "há 2 minutos".
        case relative(Date)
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

    /// O próprio texto, ou `nil` quando ele é externo e não tem o que traduzir.
    public var ownText: AppText? { key.isEmpty ? nil : self }

    /// Frases independentes em sequência, como a mensagem e a recuperação de um erro.
    public static func joined(_ parts: [AppText?], separator: String = " ") -> AppText {
        let parts = parts.compactMap { $0 }.filter { !$0.source.isEmpty }
        if parts.count == 1 { return parts[0] }
        return AppText(key: joinedKey, source: parts.map(\.source).joined(separator: separator),
                       arguments: [.text(separator)] + parts.map { .nested($0) })
    }

    public static let joinedKey = "+"

    private init(key: String, source: String, arguments: [Argument]) {
        self.key = key
        self.source = source
        self.arguments = arguments
    }

    /// O mesmo texto com `transform` no texto fonte e em cada parâmetro, para ocultar dados.
    public func mapping(_ transform: (String) -> String) -> AppText {
        AppText(key: key, source: transform(source), arguments: arguments.enumerated().map { index, argument in
            switch argument {
            case .text(let text): key == Self.joinedKey && index == 0 ? argument : .text(transform(text))
            case .nested(let text): .nested(text.mapping(transform))
            case .count, .tokens, .relative: argument
            }
        })
    }

    /// Tem um valor que segue a região do Mac, então o texto fonte não serve para mostrar nem em português.
    public var isRegional: Bool {
        arguments.contains { argument in
            switch argument {
            case .tokens, .relative: true
            case .nested(let text): text.isRegional
            case .text, .count: false
            }
        }
    }

    /// Aparece igual em qualquer idioma. `==` compara só o texto fonte, que pode ter traduções diferentes.
    public func isShownLike(_ other: AppText) -> Bool {
        key == other.key && source == other.source && arguments.count == other.arguments.count
            && zip(arguments, other.arguments).allSatisfy { pair in
                if case (.nested(let a), .nested(let b)) = pair { a.isShownLike(b) } else { pair.0 == pair.1 }
            }
    }

    public var description: String { source }

    /// A identidade é o texto fonte; chave e parâmetros só servem para mostrar em outro idioma.
    public static func == (a: AppText, b: AppText) -> Bool { a.source == b.source }
    public func hash(into hasher: inout Hasher) { hasher.combine(source) }
}

extension AppText {
    /// Nome da ação quando o agente não informou um.
    public static let command = AppText("activity.command", "comando")
    public static let tool = AppText("activity.tool", "ferramenta")
    public static let webSearch = AppText("activity.webSearch", "Busca na web")

    /// Pedido de aprovação para executar um comando.
    public static func runCommand(_ command: String) -> AppText { AppText("approval.runCommand", "Executar `\(command)`", command) }

    /// "Tente de novo em 30 s.", com ou sem a espera informada pelo serviço.
    public static func retryIn(_ seconds: String?) -> AppText {
        seconds.map { AppText("error.retryIn", "Tente de novo em \($0) s.", $0) } ?? AppText("error.retrySoon", "Tente de novo em instantes.")
    }

    /// Duração de uma janela de cota.
    public static func hours(_ n: Int) -> AppText { AppText("quota.hours", n == 1 ? "1 hora" : "\(n) horas", n) }
    public static func days(_ n: Int) -> AppText { AppText("quota.days", n == 1 ? "1 dia" : "\(n) dias", n) }
}

public protocol AppTextArgument: Sendable { var appTextArgument: AppText.Argument { get } }
extension String: AppTextArgument { public var appTextArgument: AppText.Argument { .text(self) } }
extension Int: AppTextArgument { public var appTextArgument: AppText.Argument { .count(self) } }
extension AppText.Argument: AppTextArgument { public var appTextArgument: AppText.Argument { self } }
extension AppText: AppTextArgument { public var appTextArgument: AppText.Argument { .nested(self) } }
