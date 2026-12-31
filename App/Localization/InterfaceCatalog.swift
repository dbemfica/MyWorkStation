import Foundation
import Synchronization
import Application

/// Lê o catálogo pela pasta de cada idioma, que o sistema mantém em memória. `String(localized:)` com um idioma
/// diferente do que o macOS escolheu para o app relê o arquivo inteiro a cada texto: cerca de 10 ms, contra 0,05 ms aqui.
enum InterfaceCatalog {
    private final class Token {}
    private static let tables: [EffectiveLanguage: Bundle] = {
        let bundle = Bundle(for: Token.self)
        return Dictionary(uniqueKeysWithValues: [(EffectiveLanguage.portuguese, "pt-BR"), (.english, "en")].compactMap { language, folder in
            bundle.url(forResource: folder, withExtension: "lproj").flatMap(Bundle.init(url:)).map { (language, $0) }
        })
    }()

    /// Consultas que precisaram do caminho lento. Os testes conferem que continua em zero.
    static let slowLookups = Mutex(0)

    /// O texto da chave no idioma pedido, ou `nil` se não houver.
    static func format(_ key: String, in locale: Locale) -> String? {
        let language: EffectiveLanguage = locale.language.languageCode == "pt" ? .portuguese : .english
        guard let text = tables[language]?.localizedString(forKey: key, value: nil, table: nil), text != key else { return nil }
        return text
    }

    /// Sem a tradução, vale o texto fonte, em português.
    static func text(_ resource: LocalizedStringResource, in locale: Locale) -> String {
        guard let format = format(resource.key, in: locale) else {
            let source = Locale(identifier: "pt_BR")
            return locale.language.languageCode == "pt" ? resource.key : text(resource, in: source)
        }
        guard format.contains("%") else { return format }
        guard let arguments = arguments(of: resource) else {
            slowLookups.withLock { $0 += 1 }
            var resource = resource
            resource.locale = locale
            return String(localized: resource)
        }
        return String(format: format, locale: locale, arguments: arguments)
    }

    /// Os parâmetros do recurso só saem pela codificação dele. Um tipo desconhecido devolve `nil`.
    private static func arguments(of resource: LocalizedStringResource) -> [any CVarArg]? {
        guard let data = try? JSONEncoder().encode(resource.defaultValue),
              let value = try? JSONDecoder().decode(Encoded.self, from: data) else { return nil }
        var result: [any CVarArg] = []
        for argument in value.arguments {
            if let text = argument.string?._0 { result.append(text) }
            else if let number = argument.int64?._0 { result.append(number) }
            else { return nil }
        }
        return result
    }

    private struct Encoded: Decodable {
        struct Value<T: Decodable>: Decodable { let _0: T }
        struct Argument: Decodable {
            let string: Value<String>?
            let int64: Value<Int64>?
        }
        let arguments: [Argument]
    }
}
