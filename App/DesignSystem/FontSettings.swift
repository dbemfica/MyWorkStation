import SwiftUI
import AppKit
import Application

// Tradução das preferências de fonte (domínio puro em `Application`) para SwiftUI e AppKit.

extension FontFamilyChoice {
    var title: UIText {
        switch self {
        case .system: UIText(.commonSystemDefault)
        case .rounded: UIText(.commonRounded)
        case .serif: UIText(.commonSerif)
        case .monospaced: UIText(.commonMonospaced)
        }
    }

    var design: Font.Design {
        switch self {
        case .system: .default
        case .rounded: .rounded
        case .serif: .serif
        case .monospaced: .monospaced
        }
    }

    var systemDesign: NSFontDescriptor.SystemDesign {
        switch self {
        case .system: .default
        case .rounded: .rounded
        case .serif: .serif
        case .monospaced: .monospaced
        }
    }
}

extension LineSpacingChoice {
    var title: UIText {
        switch self {
        case .standard: UIText(.commonDefault)
        case .relaxed: UIText(.commonRelaxed)
        case .spacious: UIText(.commonSpacious)
        }
    }
}

extension FontPreferences {
    /// Fonte AppKit para o compositor, com o mesmo tamanho e família do restante do app.
    func composerNSFont(base: Double) -> NSFont {
        let size = pointSize(base: base)
        if family == .monospaced {
            return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        }
        let system = NSFont.systemFont(ofSize: size)
        guard let descriptor = system.fontDescriptor.withDesign(family.systemDesign) else { return system }
        return NSFont(descriptor: descriptor, size: size) ?? system
    }
}

private struct FontPreferencesKey: EnvironmentKey {
    static let defaultValue = FontPreferences()
}

extension EnvironmentValues {
    /// Preferências de fonte aplicadas pelos estilos tipográficos do design system.
    var fontPreferences: FontPreferences {
        get { self[FontPreferencesKey.self] }
        set { self[FontPreferencesKey.self] = newValue }
    }
}

extension WorkstationTokens.TypeStyle {
    /// Altura total da linha, na proporção do tamanho escolhido e com o espaçamento extra das Configurações.
    func lineHeight(for preferences: FontPreferences) -> CGFloat {
        lineHeight * preferences.pointSize(base: size) / size + preferences.lineSpacing.extraPoints
    }

    /// A altura exata deixa a folga embaixo das letras. Metade dela alinha uma linha única ao ícone ao lado.
    func centeringOffset(for preferences: FontPreferences) -> CGFloat {
        max(0, lineHeight(for: preferences) - preferences.pointSize(base: size) * 1.2) / 2
    }
}

/// Aplica um `TypeStyle` respeitando família, tamanho e espaçamento escolhidos pelo usuário.
struct TypeStyled: ViewModifier {
    let style: WorkstationTokens.TypeStyle
    var monospaced = false
    @Environment(\.fontPreferences) private var preferences

    func body(content: Content) -> some View {
        content
            .font(.system(size: preferences.pointSize(base: style.size), weight: style.weight,
                          design: monospaced ? .monospaced : preferences.family.design))
            .lineSpacing(style.isExact ? 0 : max(0, style.lineHeight - style.size * 1.2) + preferences.lineSpacing.extraPoints)
            .lineHeight(style.isExact ? .exact(points: style.lineHeight(for: preferences)) : nil)
    }
}

/// Linha única centralizada com o ícone ao lado, sem mudar a altura reservada.
struct CenteredLine: ViewModifier {
    let style: WorkstationTokens.TypeStyle
    @Environment(\.fontPreferences) private var preferences

    func body(content: Content) -> some View { content.offset(y: style.centeringOffset(for: preferences)) }
}
