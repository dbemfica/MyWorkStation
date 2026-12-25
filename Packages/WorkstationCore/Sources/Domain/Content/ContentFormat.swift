/// Identificador estável de um formato de conteúdo (texto puro, markdown, ...).
public struct ContentFormatID: Hashable, Sendable, ExpressibleByStringLiteral {
    public let rawValue: String

    public init(_ rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }

    /// Texto sem marcação: mostrado exatamente como chegou.
    public static let plain: ContentFormatID = "plain"
    public static let markdown: ContentFormatID = "markdown"
}

/// Um formato que sabe reconhecer o próprio texto. Para suportar um formato novo,
/// implemente esta porta, registre-a em `ContentFormatRegistry` e associe um
/// renderizador ao mesmo `id` na camada de apresentação.
public protocol ContentFormat: Sendable {
    var id: ContentFormatID { get }
    /// `true` quando o texto usa marcação deste formato de forma reconhecível.
    func matches(_ text: String) -> Bool
}

/// Detecta o formato de um texto. A ordem importa: o primeiro formato que
/// reconhece o texto vence; sem correspondência o texto é `.plain`.
public struct ContentFormatRegistry: Sendable {
    public let formats: [any ContentFormat]

    public init(formats: [any ContentFormat]) { self.formats = formats }

    /// Formatos que o app reconhece de fábrica.
    public static let standard = ContentFormatRegistry(formats: [MarkdownFormat()])

    /// Cópia com `format` consultado depois dos formatos já registrados.
    public func registering(_ format: any ContentFormat) -> ContentFormatRegistry {
        ContentFormatRegistry(formats: formats + [format])
    }

    public func detect(_ text: String) -> ContentFormatID {
        formats.first { $0.matches(text) }?.id ?? .plain
    }
}
