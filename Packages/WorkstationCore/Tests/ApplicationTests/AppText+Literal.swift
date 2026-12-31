import Domain
@testable import Application

/// Só nos testes: compara e cria textos pelo português. O código do app não aceita texto solto.
extension AppText: ExpressibleByStringInterpolation, ExpressibleByStringLiteral, ExpressibleByUnicodeScalarLiteral, ExpressibleByExtendedGraphemeClusterLiteral {
    public init(stringLiteral value: String) { self = .verbatim(value) }
}

extension AppText {
    func contains(_ text: String) -> Bool { source.contains(text) }
    func hasPrefix(_ text: String) -> Bool { source.hasPrefix(text) }
    func hasSuffix(_ text: String) -> Bool { source.hasSuffix(text) }
    var isEmpty: Bool { source.isEmpty }
}

extension ComposerPlaceholder {
    static func text(suggestion: String?, hasFolder: Bool, hasGitHub: Bool, hasAzure: Bool) -> String {
        let text: AppText = text(suggestion: suggestion, hasFolder: hasFolder, hasGitHub: hasGitHub, hasAzure: hasAzure)
        return text.source
    }
}

extension RailContribution {
    init(id: String, title: String, symbol: String, requiredCapability: Capability? = nil, brandMark: String? = nil) {
        self.init(id: id, title: .verbatim(title), symbol: symbol, requiredCapability: requiredCapability, brandMark: brandMark)
    }
}
