import SwiftUI

/// Texto da interface. Separa o que vem do catálogo do que é conteúdo e só vira `String` ao ser desenhado,
/// no idioma do ambiente: guardar um `UIText` nunca congela a tradução.
struct UIText: Sendable {
    private enum Kind: Sendable {
        case resource(LocalizedStringResource)
        case verbatim(String)
        case composed(@Sendable (UITextResolver) -> String)
    }

    private let kind: Kind

    /// Texto do catálogo.
    init(_ resource: LocalizedStringResource) { kind = .resource(resource) }

    /// Texto que depende de outros textos, datas ou números, resolvidos no mesmo idioma.
    init(_ compose: @escaping @Sendable (UITextResolver) -> LocalizedStringResource) {
        kind = .composed { UIText(compose($0)).resolved(in: $0.locale) }
    }

    private init(kind: Kind) { self.kind = kind }

    /// Conteúdo de pessoas, agentes e serviços: aparece como veio, sem consulta ao catálogo.
    static func verbatim(_ text: String) -> UIText { UIText(kind: .verbatim(text)) }

    /// Data, número ou outro valor formatado no idioma e na região da interface.
    static func formatted(_ format: @escaping @Sendable (Locale) -> String) -> UIText { UIText(kind: .composed { format($0.locale) }) }

    /// Lista de dados independentes, como "GitHub · #12". Frases usam uma chave própria, não esta junção.
    static func joined(_ parts: [UIText?], separator: String = " · ") -> UIText {
        let parts = parts.compactMap { $0 }
        return UIText(kind: .composed { resolver in parts.map { resolver($0) }.filter { !$0.isEmpty }.joined(separator: separator) })
    }

    func resolved(in locale: Locale) -> String {
        switch kind {
        case .verbatim(let text): return text
        case .composed(let compose): return compose(UITextResolver(locale: locale))
        case .resource(var resource):
            resource.locale = locale
            let text = String(localized: resource)
            // Sem a tradução, a própria chave volta: vale o texto fonte, em português.
            guard text == resource.key, locale.language.languageCode != "pt" else { return text }
            resource.locale = Self.source
            return String(localized: resource)
        }
    }

    fileprivate static let source = Locale(identifier: "pt_BR")
}

/// Resolve partes de um texto composto no mesmo idioma.
struct UITextResolver: Sendable {
    let locale: Locale
    func callAsFunction(_ text: UIText) -> String { text.resolved(in: locale) }
}

/// Dois textos são iguais quando o texto fonte é o mesmo.
extension UIText: Hashable {
    static func == (a: UIText, b: UIText) -> Bool { a.resolved(in: source) == b.resolved(in: source) }
    func hash(into hasher: inout Hasher) { hasher.combine(resolved(in: Self.source)) }
}

/// O SwiftUI entrega o idioma do ambiente ao formato, inclusive em dicas e rótulos de acessibilidade.
struct UITextFormat: FormatStyle {
    var locale = Locale(identifier: "pt_BR")
    func format(_ value: UIText) -> String { value.resolved(in: locale) }
    func locale(_ locale: Locale) -> UITextFormat { UITextFormat(locale: locale) }
}

extension Text {
    init(_ text: UIText) { self.init(text, format: UITextFormat()) }
}

extension View {
    func help(_ text: UIText) -> some View { help(Text(text)) }
    func accessibilityLabel(_ text: UIText) -> some View { accessibilityLabel(Text(text)) }
    func accessibilityValue(_ text: UIText) -> some View { accessibilityValue(Text(text)) }
    func accessibilityHint(_ text: UIText) -> some View { accessibilityHint(Text(text)) }
}

extension Button where Label == Text {
    init(_ title: UIText, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void) {
        self.init(role: role, action: action) { Text(title) }
    }
}

extension Button where Label == SwiftUI.Label<Text, Image> {
    init(_ title: UIText, systemImage: String, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void) {
        self.init(role: role, action: action) { SwiftUI.Label(title, systemImage: systemImage) }
    }
}

extension Label where Title == Text, Icon == Image {
    init(_ title: UIText, systemImage: String) { self.init { Text(title) } icon: { Image(systemName: systemImage) } }
}

extension Toggle where Label == Text {
    init(_ title: UIText, isOn: Binding<Bool>) { self.init(isOn: isOn) { Text(title) } }
}

extension Picker where Label == Text {
    init(_ title: UIText, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) {
        self.init(selection: selection, content: content) { Text(title) }
    }
}

extension Menu where Label == Text {
    init(_ title: UIText, @ViewBuilder content: () -> Content) { self.init(content: content) { Text(title) } }
}

extension TextField where Label == Text {
    init(_ placeholder: UIText, text: Binding<String>) {
        self.init(text: text, prompt: nil) { Text(placeholder) }
    }
    init(_ placeholder: UIText, text: Binding<String>, axis: Axis) {
        self.init(text: text, prompt: nil, axis: axis) { Text(placeholder) }
    }
}

extension SecureField where Label == Text {
    init(_ placeholder: UIText, text: Binding<String>) {
        self.init(text: text, prompt: nil) { Text(placeholder) }
    }
}
