import SwiftUI
import Domain
import Application

/// Texto da interface. Separa o que vem do catálogo do que é conteúdo e só vira `String` ao ser desenhado,
/// no idioma do ambiente: guardar um `UIText` nunca congela a tradução.
struct UIText: Sendable {
    private enum Kind: Sendable {
        case resource(LocalizedStringResource)
        case verbatim(String)
        case package(AppText)
        case composed(@Sendable (UITextResolver) -> String)
    }

    private let kind: Kind

    /// Texto do catálogo.
    init(_ resource: LocalizedStringResource) { kind = .resource(resource) }

    /// Texto que depende de outros textos, datas ou números, resolvidos no mesmo idioma.
    init(_ compose: @escaping @Sendable (UITextResolver) -> LocalizedStringResource) {
        kind = .composed { UIText(compose($0)).resolved(in: $0.locale) }
    }

    /// Texto do app que nasceu no pacote.
    init(_ text: AppText) { kind = text.key.isEmpty ? .verbatim(text.source) : .package(text) }

    private init(kind: Kind) { self.kind = kind }

    /// Conteúdo de pessoas, agentes e serviços: aparece como veio, sem consulta ao catálogo.
    static func verbatim(_ text: String) -> UIText { UIText(kind: .verbatim(text)) }

    /// Data, número ou outro valor formatado no idioma e na região da interface.
    static func formatted(_ format: @escaping @Sendable (Locale) -> String) -> UIText { UIText(kind: .composed { format($0.locale) }) }

    /// Total de tokens abreviado: "35,5 mil", "35.5K".
    static func tokens(_ value: Int) -> UIText { .formatted { TokenFormat.short(value, locale: $0) } }
    static func cost(_ usd: Double) -> UIText { .formatted { TokenFormat.cost(usd, locale: $0) } }
    static func date(_ date: Date, _ style: Date.FormatStyle) -> UIText { .formatted { date.formatted(style.locale($0)) } }

    static func dateTime(_ date: Date) -> UIText { .date(date, Date.FormatStyle(date: .abbreviated, time: .shortened)) }
    static func day(_ date: Date) -> UIText { .date(date, Date.FormatStyle(date: .abbreviated, time: .omitted)) }
    static func time(_ date: Date) -> UIText { .date(date, Date.FormatStyle(date: .omitted, time: .shortened)) }
    /// "há 2 minutos", "2 minutes ago", contado na hora de desenhar.
    static func relative(_ date: Date) -> UIText { .formatted { date.formatted(.relative(presentation: .named).locale($0)) } }

    static func number(_ value: Int) -> UIText { .formatted { value.formatted(.number.locale($0)) } }
    static func bytes(_ count: Int) -> UIText { .formatted { Int64(count).formatted(.byteCount(style: .file).locale($0)) } }

    /// Lista de dados independentes, como "GitHub · #12". Frases usam uma chave própria, não esta junção.
    static func joined(_ parts: [UIText?], separator: String = " · ") -> UIText {
        let parts = parts.compactMap { $0 }
        return UIText(kind: .composed { resolver in parts.map { resolver($0) }.filter { !$0.isEmpty }.joined(separator: separator) })
    }

    func resolved(in locale: Locale) -> String {
        switch kind {
        case .verbatim(let text): return text
        case .package(let text): return Self.resolve(text, in: locale)
        case .composed(let compose): return compose(UITextResolver(locale: locale))
        case .resource(let resource): return InterfaceCatalog.text(resource, in: locale)
        }
    }

    /// Os textos do pacote têm a chave só em execução. Sem a tradução, vale o texto fonte que veio junto.
    private static func resolve(_ text: AppText, in locale: Locale) -> String {
        guard !text.key.isEmpty, locale.language.languageCode != "pt" || text.isRegional else { return text.source }
        if text.key == AppText.joinedKey, case .text(let separator)? = text.arguments.first {
            return text.arguments.dropFirst().map { argument in
                if case .nested(let part) = argument { resolve(part, in: locale) } else { "" }
            }.joined(separator: separator)
        }
        guard let format = InterfaceCatalog.format(text.key, in: locale) else { return text.source }
        guard accepts(format, text.arguments) else { return text.source }
        guard !text.arguments.isEmpty else { return format }
        let arguments: [any CVarArg] = text.arguments.map { argument in
            switch argument {
            case .text(let value): value
            case .count(let value): value
            case .nested(let value): resolve(value, in: locale)
            case .tokens(let value): TokenFormat.short(value, locale: locale)
            case .relative(let value): value.formatted(.relative(presentation: .named).locale(locale))
            }
        }
        return String(format: format, locale: locale, arguments: arguments)
    }

    /// O formato pede exatamente estes parâmetros. Um aviso salvo por outra versão do app pode não combinar com o
    /// catálogo atual, e `String(format:)` leria memória inválida.
    private static func accepts(_ format: String, _ arguments: [AppText.Argument]) -> Bool {
        var expected: [Int: Bool] = [:], next = 0
        for match in format.matches(of: /%(?:(\d+)\$)?(%|@|lld|#@\w+@)/) where match.2 != "%" {
            next += 1
            // `%#@…@` é a forma do plural, sempre com a contagem no primeiro parâmetro.
            let isPlural = match.2.hasPrefix("#")
            expected[isPlural ? 1 : match.1.flatMap { Int($0) } ?? next] = match.2 != "@"
        }
        return expected.count == arguments.count && arguments.enumerated().allSatisfy { index, argument in
            if case .count = argument { expected[index + 1] == true } else { expected[index + 1] == false }
        }
    }

    fileprivate static let source = Locale(identifier: "pt_BR")
}

/// Resolve partes de um texto composto no mesmo idioma.
struct UITextResolver: Sendable {
    let locale: Locale
    func callAsFunction(_ text: UIText) -> String { text.resolved(in: locale) }
    func callAsFunction(_ text: AppText) -> String { UIText(text).resolved(in: locale) }
}

extension UIText {
    /// Aparece igual nos dois idiomas, e não só em português como em `==`.
    func isShownLike(_ other: UIText) -> Bool {
        switch (kind, other.kind) {
        case (.verbatim(let a), .verbatim(let b)): a == b
        case (.package(let a), .package(let b)): a.isShownLike(b)
        case (.resource(let a), .resource(let b)): a == b
        default: self == other && resolved(in: Self.translation) == other.resolved(in: Self.translation)
        }
    }

    private static let translation = Locale(identifier: "en_US")
}

/// O que o SwiftUI guarda e compara para decidir se redesenha. Com a igualdade de `UIText`, trocar um texto por outro
/// de mesmo português e tradução diferente deixaria o antigo na tela.
struct ShownText: Hashable {
    let text: UIText
    static func == (a: ShownText, b: ShownText) -> Bool { a.text.isShownLike(b.text) }
    func hash(into hasher: inout Hasher) { hasher.combine(text) }
}

/// Dois textos são iguais quando o texto fonte é o mesmo.
extension UIText: Hashable {
    static func == (a: UIText, b: UIText) -> Bool { a.resolved(in: source) == b.resolved(in: source) }
    func hash(into hasher: inout Hasher) { hasher.combine(resolved(in: Self.source)) }
}

/// O SwiftUI entrega o idioma do ambiente ao formato, inclusive em dicas e rótulos de acessibilidade.
struct UITextFormat: FormatStyle {
    var locale = Locale(identifier: "pt_BR")
    func format(_ value: ShownText) -> String { value.text.resolved(in: locale) }
    func locale(_ locale: Locale) -> UITextFormat { UITextFormat(locale: locale) }
}

extension Text {
    @_disfavoredOverload init(_ text: UIText) { self.init(ShownText(text: text), format: UITextFormat()) }
    @_disfavoredOverload init(_ text: AppText) { self.init(UIText(text)) }
}

extension View {
    func help(_ text: UIText) -> some View { help(Text(text)) }
    func accessibilityLabel(_ text: UIText) -> some View { accessibilityLabel(Text(text)) }
    @_disfavoredOverload func accessibilityLabel(_ text: AppText) -> some View { accessibilityLabel(Text(text)) }
    func accessibilityValue(_ text: UIText) -> some View { accessibilityValue(Text(text)) }
    func accessibilityHint(_ text: UIText) -> some View { accessibilityHint(Text(text)) }
    func accessibilityAction(named name: UIText, _ handler: @escaping () -> Void) -> some View { accessibilityAction(named: Text(name), handler) }
    func navigationTitle(_ title: UIText) -> some View { navigationTitle(Text(title)) }

    func alert(_ title: UIText, isPresented: Binding<Bool>, @ViewBuilder actions: () -> some View,
               @ViewBuilder message: () -> some View) -> some View {
        alert(Text(title), isPresented: isPresented, actions: actions, message: message)
    }
    func alert(_ title: UIText, isPresented: Binding<Bool>, @ViewBuilder actions: () -> some View) -> some View {
        alert(Text(title), isPresented: isPresented, actions: actions)
    }
    func alert<T>(_ title: UIText, isPresented: Binding<Bool>, presenting data: T?, @ViewBuilder actions: (T) -> some View) -> some View {
        alert(Text(title), isPresented: isPresented, presenting: data, actions: actions)
    }
    func alert<T>(_ title: UIText, isPresented: Binding<Bool>, presenting data: T?, @ViewBuilder actions: (T) -> some View,
                  @ViewBuilder message: (T) -> some View) -> some View {
        alert(Text(title), isPresented: isPresented, presenting: data, actions: actions, message: message)
    }

    func confirmationDialog(_ title: UIText, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic,
                            @ViewBuilder actions: () -> some View, @ViewBuilder message: () -> some View) -> some View {
        confirmationDialog(Text(title), isPresented: isPresented, titleVisibility: titleVisibility, actions: actions, message: message)
    }
    func confirmationDialog(_ title: UIText, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic,
                            @ViewBuilder actions: () -> some View) -> some View {
        confirmationDialog(Text(title), isPresented: isPresented, titleVisibility: titleVisibility, actions: actions)
    }
    func confirmationDialog<T>(_ title: UIText, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, presenting data: T?,
                               @ViewBuilder actions: (T) -> some View, @ViewBuilder message: (T) -> some View) -> some View {
        confirmationDialog(Text(title), isPresented: isPresented, titleVisibility: titleVisibility, presenting: data, actions: actions, message: message)
    }
}

extension Button where Label == Text {
    @preconcurrency init(_ title: UIText, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void) {
        self.init(role: role, action: action) { Text(title) }
    }
}

extension Button where Label == SwiftUI.Label<Text, Image> {
    @preconcurrency init(_ title: UIText, systemImage: String, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void) {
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
    init(_ placeholder: UIText, text: Binding<String>, prompt: Text?) {
        self.init(text: text, prompt: prompt) { Text(placeholder) }
    }
    init(_ placeholder: UIText, text: Binding<String>, prompt: Text?, axis: Axis) {
        self.init(text: text, prompt: prompt, axis: axis) { Text(placeholder) }
    }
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

extension Section where Parent == Text, Content: View, Footer == EmptyView {
    init(_ title: UIText, @ViewBuilder content: () -> Content) { self.init(content: content) { Text(title) } }
}

extension DisclosureGroup where Label == Text {
    init(_ title: UIText, isExpanded: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) {
        self.init(isExpanded: isExpanded, content: content) { Text(title) }
    }
    init(_ title: UIText, @ViewBuilder content: @escaping () -> Content) { self.init(content: content) { Text(title) } }
}

extension ProgressView where Label == Text, CurrentValueLabel == EmptyView {
    init(_ title: UIText) { self.init { Text(title) } }
}

// Um texto da interface dentro de "\(...)" ficaria preso ao português ou viraria a descrição do tipo. O aviso do
// compilador aponta o lugar; `unavailable` não serve, porque o compilador escolheria em silêncio a versão genérica.
extension String.StringInterpolation {
    @available(*, deprecated, message: "Componha com UIText { text in … } ou UIText.joined")
    mutating func appendInterpolation(_ value: UIText) { appendLiteral(value.resolved(in: Locale(identifier: "pt_BR"))) }
    @available(*, deprecated, message: "Componha com UIText { text in … } ou UIText.joined")
    mutating func appendInterpolation(_ value: UIText?) { if let value { appendInterpolation(value) } }
}
