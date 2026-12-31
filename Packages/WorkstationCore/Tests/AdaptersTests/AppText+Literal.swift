import Domain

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
